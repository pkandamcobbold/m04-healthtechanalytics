-- ============================================================================
-- load_and_refresh.sql — populate the reporting layer from `clinical`, build
-- the analyst views + materialized marts, and define the refresh routine.
-- ----------------------------------------------------------------------------
-- Reads ONLY from clinical (never writes to it). Writes ONLY to reporting.
-- Idempotent: safe to re-run — it truncates and rebuilds every reporting table,
-- then rebuilds the views/marts.
--
-- Three sections:
--   A. LOAD    — dimensions, facts, bridge (with the fixes the findings implied)
--   B. LAYER   — analyst-facing views + materialized marts (the "answers")
--   C. REFRESH — one routine that refreshes all marts, on a documented schedule
--
-- Run:
--   docker compose exec -w /work db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 \
--     -f 02_reporting_layer/load_and_refresh.sql
-- ============================================================================

SET search_path TO reporting, public;


-- ============================================================================
-- A. LOAD
-- ============================================================================

-- Wipe (child facts first is unnecessary — TRUNCATE ... CASCADE handles order).
TRUNCATE dim_date, dim_patient, dim_specialty, dim_department,
         dim_provider_history, dim_icd, dim_cpt,
         fact_encounter, fact_billing, fact_diagnosis, fact_procedure,
         bridge_dx_proc
    RESTART IDENTITY CASCADE;

-- ---- dim_date ---------------------------------------------------------------
-- Unknown member first (key -1; a sentinel date so NOT NULL/UNIQUE hold).
INSERT INTO dim_date (date_key, full_date, year, month, month_name, quarter)
VALUES (-1, DATE '0001-01-01', 1, 1, 'n/a', 1);

-- One row per calendar day spanning every date used anywhere in clinical.
WITH bounds AS (
    SELECT min(d) AS lo, max(d) AS hi
    FROM (
        SELECT admission_date d FROM clinical.encounters
        UNION ALL SELECT discharge_date FROM clinical.encounters
        UNION ALL SELECT billed_at       FROM clinical.billing
        UNION ALL SELECT diagnosed_at    FROM clinical.diagnoses
        UNION ALL SELECT performed_at    FROM clinical.procedures
    ) t
    WHERE d IS NOT NULL
)
INSERT INTO dim_date (date_key, full_date, year, month, month_name, quarter)
SELECT to_char(d, 'YYYYMMDD')::int,
       d::date,
       extract(year  FROM d)::int,
       extract(month FROM d)::int,
       to_char(d, 'Mon'),
       extract(quarter FROM d)::int
FROM bounds, generate_series(bounds.lo, bounds.hi, INTERVAL '1 day') g(d);

-- ---- dim_specialty / dim_department ----------------------------------------
INSERT INTO dim_specialty (specialty_key, specialty_id, specialty_name)
VALUES (-1, -1, 'Unknown');
INSERT INTO dim_specialty (specialty_key, specialty_id, specialty_name)
SELECT specialty_id, specialty_id, specialty_name FROM clinical.specialties;

INSERT INTO dim_department (department_key, department_id, department_name, hospital_id, hospital_name)
VALUES (-1, -1, 'Unknown', NULL, NULL);
INSERT INTO dim_department (department_key, department_id, department_name, hospital_id, hospital_name)
SELECT department_id, department_id, department_name, hospital_id, hospital_name
FROM clinical.departments;

-- ---- dim_patient (dedup: F-05) ---------------------------------------------
-- patient_key = patient_id (one row per source patient). master_patient_key =
-- the smallest patient_id among records that share (first,last,dob,sex) — so a
-- person entered twice collapses to one identity for distinct counts and
-- readmission matching. sex standardised to M/F/U (cosmetic; no question uses it).
INSERT INTO dim_patient (patient_key, patient_id, master_patient_key,
                         first_name, last_name, date_of_birth, sex, city, region)
VALUES (-1, -1, -1, NULL, NULL, NULL, 'U', NULL, NULL);

INSERT INTO dim_patient (patient_key, patient_id, master_patient_key,
                         first_name, last_name, date_of_birth, sex, city, region)
SELECT p.patient_id,
       p.patient_id,
       min(p.patient_id) OVER (
           PARTITION BY lower(p.first_name), lower(p.last_name), p.date_of_birth
       ) AS master_patient_key,
       p.first_name, p.last_name, p.date_of_birth,
       CASE
           WHEN lower(p.sex) IN ('m','male','1')   THEN 'M'
           WHEN lower(p.sex) IN ('f','female','2') THEN 'F'
           ELSE 'U'
       END,
       p.city, p.region
FROM clinical.patients p;

-- ---- dim_provider_history (SCD Type 2) -------------------------------------
-- HONEST: the source stores only each provider's CURRENT department/specialty,
-- so we can build exactly ONE version per provider today (effective from their
-- hire date, open-ended). The TABLE supports history; the DATA has none yet.
-- Going forward, each department/specialty change inserts a new version. See
-- the recoverability note in the ADR. provider_key = provider_id for this single
-- version.
INSERT INTO dim_provider_history (provider_key, provider_id, full_name, npi,
                                  specialty_key, department_key,
                                  effective_from, effective_to, is_current)
VALUES (-1, -1, 'Unknown', NULL, -1, -1, DATE '0001-01-01', DATE '9999-12-31', false);

INSERT INTO dim_provider_history (provider_key, provider_id, full_name, npi,
                                  specialty_key, department_key,
                                  effective_from, effective_to, is_current)
SELECT pr.provider_id,
       pr.provider_id,
       pr.full_name,
       pr.npi,
       COALESCE(pr.specialty_id, -1),              -- provider specialty (all resolve; F-78 = 0)
       COALESCE(pr.department_id, -1),
       COALESCE(pr.hired_at, DATE '0001-01-01'),   -- floor if hire date missing
       DATE '9999-12-31',
       true
FROM clinical.providers pr;

-- ---- dim_icd / dim_cpt (canonical descriptions) ----------------------------
-- One row per code; pick a single canonical description (the most common spelling)
-- so the source's hand-entered variants collapse to one.
INSERT INTO dim_icd (icd_key, icd10_code, icd10_description) VALUES (-1, 'UNKNOWN', 'Unknown');
INSERT INTO dim_icd (icd_key, icd10_code, icd10_description)
SELECT row_number() OVER (ORDER BY icd10_code),
       icd10_code,
       (array_agg(icd10_description ORDER BY cnt DESC))[1]
FROM (
    SELECT icd10_code, icd10_description, count(*) cnt
    FROM clinical.diagnoses
    WHERE icd10_code IS NOT NULL
    GROUP BY icd10_code, icd10_description
) d
GROUP BY icd10_code;

INSERT INTO dim_cpt (cpt_key, cpt_code, cpt_description) VALUES (-1, 'UNKNOWN', 'Unknown');
INSERT INTO dim_cpt (cpt_key, cpt_code, cpt_description)
SELECT row_number() OVER (ORDER BY cpt_code),
       cpt_code,
       (array_agg(cpt_description ORDER BY cnt DESC))[1]
FROM (
    SELECT cpt_code, cpt_description, count(*) cnt
    FROM clinical.procedures
    WHERE cpt_code IS NOT NULL
    GROUP BY cpt_code, cpt_description
) c
GROUP BY cpt_code;

-- ---- fact_encounter (central; derives specialty + precomputes readmission) --
-- specialty_key = the provider's specialty (fixes F-01, the hand-copied field).
-- readmitted_30d / days_to_next_admission: one window pass over encounters
-- ordered per MASTER patient (so duplicate ids, F-05, don't hide a readmission).
WITH enc AS (
    SELECT
        e.encounter_id,
        e.admission_date,
        e.discharge_date,
        e.visit_type,
        e.department_id,
        -- map patient to its deduped master identity
        COALESCE(dp.master_patient_key, -1) AS master_patient_key,
        COALESCE(dp.patient_key, -1)        AS patient_key,
        -- provider version (one per provider today); orphan provider -> unknown
        COALESCE(dph.provider_key, -1)      AS provider_key,
        COALESCE(dph.specialty_key, -1)     AS specialty_key
    FROM clinical.encounters e
    LEFT JOIN dim_patient dp
           ON dp.patient_id = e.patient_id
    LEFT JOIN dim_provider_history dph
           ON dph.provider_id = e.provider_id         -- single version; date match trivial today
),
windowed AS (
    SELECT
        enc.*,
        LEAD(admission_date) OVER (
            PARTITION BY master_patient_key
            ORDER BY admission_date, encounter_id
        ) AS next_admission
    FROM enc
)
INSERT INTO fact_encounter (
    encounter_key, patient_key, provider_key, specialty_key, department_key,
    admission_date_key, discharge_date_key, visit_type,
    length_of_stay_days, readmitted_30d, days_to_next_admission, encounter_count)
SELECT
    w.encounter_id,
    w.patient_key,
    w.provider_key,
    w.specialty_key,
    COALESCE(dd.department_key, -1),
    to_char(w.admission_date, 'YYYYMMDD')::int,
    CASE WHEN w.discharge_date IS NOT NULL
         THEN to_char(w.discharge_date, 'YYYYMMDD')::int END,
    w.visit_type,
    -- length of stay only when the dates make sense (F-04: discharge<admission -> NULL)
    CASE WHEN w.discharge_date IS NOT NULL AND w.discharge_date >= w.admission_date
         THEN (w.discharge_date - w.admission_date) END,
    -- readmission: a valid discharge, followed by this patient's next admission
    -- within 30 days of that discharge
    CASE
        WHEN w.discharge_date IS NOT NULL
         AND w.discharge_date >= w.admission_date
         AND w.next_admission IS NOT NULL
         AND w.next_admission >  w.discharge_date
         AND w.next_admission <= w.discharge_date + 30
        THEN true ELSE false
    END,
    CASE WHEN w.next_admission IS NOT NULL AND w.discharge_date IS NOT NULL
         THEN (w.next_admission - w.discharge_date) END,
    1
FROM windowed w
LEFT JOIN dim_department dd ON dd.department_id = w.department_id;

-- Unknown-encounter member (key -1): the place orphan bills (F-03) and any
-- orphan diagnoses/procedures land, so a missing reference stays visible instead
-- of being dropped. Excluded from the encounter marts below so it adds no noise.
INSERT INTO fact_encounter (
    encounter_key, patient_key, provider_key, specialty_key, department_key,
    admission_date_key, discharge_date_key, visit_type,
    length_of_stay_days, readmitted_30d, days_to_next_admission, encounter_count)
VALUES (-1, -1, -1, -1, -1, -1, NULL, 'unknown', NULL, false, NULL, 1);

-- ---- fact_billing (orphans kept via unknown member; duplicates flagged) -----
-- is_duplicate: mark every copy after the first in a (encounter,charge,billed_at,
-- payer) group (F-02). encounter_key -> unknown member when the bill is an orphan
-- (F-03), so the money stays in the layer.
WITH b AS (
    SELECT
        bi.*,
        row_number() OVER (
            PARTITION BY bi.encounter_id, bi.charge_amount, bi.billed_at, bi.payer_type
            ORDER BY bi.billing_id
        ) AS rn
    FROM clinical.billing bi
)
INSERT INTO fact_billing (billing_key, encounter_key, patient_key, specialty_key,
                          billed_date_key, payer_type, charge_amount, paid_amount, is_duplicate)
SELECT
    b.billing_id,
    COALESCE(fe.encounter_key, -1),
    COALESCE(fe.patient_key, -1),
    COALESCE(fe.specialty_key, -1),
    COALESCE(to_char(b.billed_at, 'YYYYMMDD')::int, -1),
    b.payer_type,
    b.charge_amount,
    b.paid_amount,
    (b.rn > 1)
FROM b
LEFT JOIN fact_encounter fe ON fe.encounter_key = b.encounter_id;

-- ---- fact_diagnosis / fact_procedure ---------------------------------------
INSERT INTO fact_diagnosis (diagnosis_key, encounter_key, icd_key, is_primary, diagnosed_date_key)
SELECT
    d.diagnosis_id,
    COALESCE(fe.encounter_key, -1),
    COALESCE(di.icd_key, -1),
    d.is_primary,
    COALESCE(to_char(d.diagnosed_at, 'YYYYMMDD')::int, -1)
FROM clinical.diagnoses d
LEFT JOIN fact_encounter fe ON fe.encounter_key = d.encounter_id
LEFT JOIN dim_icd di        ON di.icd10_code    = d.icd10_code;

INSERT INTO fact_procedure (procedure_key, encounter_key, cpt_key, provider_key, performed_date_key)
SELECT
    p.procedure_id,
    COALESCE(fe.encounter_key, -1),
    COALESCE(dc.cpt_key, -1),
    COALESCE(dph.provider_key, -1),
    COALESCE(to_char(p.performed_at, 'YYYYMMDD')::int, -1)
FROM clinical.procedures p
LEFT JOIN fact_encounter fe        ON fe.encounter_key = p.encounter_id
LEFT JOIN dim_cpt dc               ON dc.cpt_code      = p.cpt_code
LEFT JOIN dim_provider_history dph ON dph.provider_id  = p.provider_id;

-- ---- bridge_dx_proc (resolve the Q2 many-to-many once) ----------------------
-- One row per (encounter, icd, cpt) co-occurrence, with how many times it paired.
INSERT INTO bridge_dx_proc (bridge_key, encounter_key, icd_key, cpt_key, pair_count)
SELECT
    row_number() OVER (ORDER BY fd.encounter_key, fd.icd_key, fp.cpt_key),
    fd.encounter_key,
    fd.icd_key,
    fp.cpt_key,
    count(*)
FROM fact_diagnosis fd
JOIN fact_procedure fp ON fp.encounter_key = fd.encounter_key
WHERE fd.encounter_key <> -1          -- don't pair orphans
GROUP BY fd.encounter_key, fd.icd_key, fp.cpt_key;

ANALYZE;   -- fresh stats so the planner uses the new indexes


-- ============================================================================
-- B. LAYER — analyst-facing views + materialized marts
-- ============================================================================
-- Views hide the surrogate keys and SCD-2 joins so an analyst queries in plain
-- business terms. Marts are the pre-computed ANSWERS the four questions read.

-- Convenience view: encounters with human-readable names attached.
CREATE OR REPLACE VIEW v_encounter AS
SELECT
    fe.encounter_key,
    dd.full_date      AS admission_date,
    dd.year, dd.month, dd.month_name,
    s.specialty_name,
    dep.department_name,
    fe.visit_type,
    fe.length_of_stay_days,
    fe.readmitted_30d,
    pat.master_patient_key
FROM fact_encounter fe
JOIN dim_date dd        ON dd.date_key       = fe.admission_date_key
JOIN dim_specialty s    ON s.specialty_key   = fe.specialty_key
JOIN dim_department dep ON dep.department_key = fe.department_key
JOIN dim_patient pat    ON pat.patient_key   = fe.patient_key
WHERE fe.encounter_key <> -1;

-- Q1 — busyness: encounters + distinct patients, by specialty / month / visit type.
DROP MATERIALIZED VIEW IF EXISTS mart_specialty_month CASCADE;
CREATE MATERIALIZED VIEW mart_specialty_month AS
SELECT
    s.specialty_name,
    dd.year, dd.month,
    fe.visit_type,
    count(*)                               AS encounters,
    count(DISTINCT pat.master_patient_key) AS distinct_patients
FROM fact_encounter fe
JOIN dim_date dd     ON dd.date_key     = fe.admission_date_key
JOIN dim_specialty s ON s.specialty_key = fe.specialty_key
JOIN dim_patient pat ON pat.patient_key = fe.patient_key
WHERE fe.encounter_key <> -1
GROUP BY s.specialty_name, dd.year, dd.month, fe.visit_type;
CREATE UNIQUE INDEX uq_mart_specialty_month
    ON mart_specialty_month (specialty_name, year, month, visit_type);

-- Q2 — diagnosis+procedure combinations, network-wide.
DROP MATERIALIZED VIEW IF EXISTS mart_dx_proc_combos CASCADE;
CREATE MATERIALIZED VIEW mart_dx_proc_combos AS
SELECT
    di.icd10_code, di.icd10_description,
    dc.cpt_code,  dc.cpt_description,
    sum(b.pair_count) AS co_occurrences
FROM bridge_dx_proc b
JOIN dim_icd di ON di.icd_key = b.icd_key
JOIN dim_cpt dc ON dc.cpt_key = b.cpt_key
GROUP BY di.icd10_code, di.icd10_description, dc.cpt_code, dc.cpt_description;
CREATE UNIQUE INDEX uq_mart_dx_proc_combos
    ON mart_dx_proc_combos (icd10_code, cpt_code);

-- Q3 — readmission rate by specialty (reads the precomputed flag).
DROP MATERIALIZED VIEW IF EXISTS mart_readmission_by_specialty CASCADE;
CREATE MATERIALIZED VIEW mart_readmission_by_specialty AS
SELECT
    s.specialty_name,
    count(*) FILTER (WHERE fe.discharge_date_key IS NOT NULL)                   AS discharged_encounters,
    count(*) FILTER (WHERE fe.readmitted_30d)                                    AS readmissions,
    round(100.0 * count(*) FILTER (WHERE fe.readmitted_30d)
          / NULLIF(count(*) FILTER (WHERE fe.discharge_date_key IS NOT NULL), 0), 2) AS readmission_rate_pct
FROM fact_encounter fe
JOIN dim_specialty s ON s.specialty_key = fe.specialty_key
WHERE fe.encounter_key <> -1
GROUP BY s.specialty_name;
CREATE UNIQUE INDEX uq_mart_readmission_by_specialty
    ON mart_readmission_by_specialty (specialty_name);

-- Q4 — revenue by specialty by month (duplicates excluded; orphans visible as Unknown).
DROP MATERIALIZED VIEW IF EXISTS mart_revenue_specialty_month CASCADE;
CREATE MATERIALIZED VIEW mart_revenue_specialty_month AS
SELECT
    s.specialty_name,
    dd.year, dd.month,
    sum(b.charge_amount) AS billed_revenue,
    sum(b.paid_amount)   AS collected_revenue,
    count(*)             AS bills
FROM fact_billing b
JOIN dim_date dd     ON dd.date_key     = b.billed_date_key
JOIN dim_specialty s ON s.specialty_key = b.specialty_key
WHERE b.is_duplicate = false          -- F-02: don't double-count
GROUP BY s.specialty_name, dd.year, dd.month;
CREATE UNIQUE INDEX uq_mart_revenue_specialty_month
    ON mart_revenue_specialty_month (specialty_name, year, month);


-- ============================================================================
-- C. REFRESH — one routine, meant to run on a schedule
-- ============================================================================
-- The marts are saved ANSWERS: fast to read, stale until refreshed. CONCURRENTLY
-- means readers are never blocked during a refresh (it needs the UNIQUE indexes
-- above). Documented schedule: nightly after the clinical extract lands (e.g.
-- 02:00), plus on demand. In production this is called by pg_cron / an external
-- scheduler; here you run reporting.refresh_marts() or re-run this whole file.
-- Schema-qualified so the procedure works from any session's search_path.
CREATE OR REPLACE PROCEDURE refresh_marts()
LANGUAGE plpgsql AS $$
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY reporting.mart_specialty_month;
    REFRESH MATERIALIZED VIEW CONCURRENTLY reporting.mart_dx_proc_combos;
    REFRESH MATERIALIZED VIEW CONCURRENTLY reporting.mart_readmission_by_specialty;
    REFRESH MATERIALIZED VIEW CONCURRENTLY reporting.mart_revenue_specialty_month;
END;
$$;

-- ============================================================================
-- End. Quick sanity counts after a load:
--   SELECT 'encounters' t, count(*) FROM fact_encounter
--   UNION ALL SELECT 'billing', count(*) FROM fact_billing
--   UNION ALL SELECT 'bridge',  count(*) FROM bridge_dx_proc;
-- ============================================================================
