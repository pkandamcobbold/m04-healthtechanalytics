-- ============================================================================
-- baseline_queries.sql  —  the four leadership questions, answered DIRECTLY
-- against the clinical schema (no reporting layer).
-- ----------------------------------------------------------------------------
-- These are the "before" baselines. We time them at scaled1x (x4) and
-- scaled3x (x12) to PROVE the pain the brief describes.
-- Latency budget to beat in Part 2:  <= 2s at default,  <= 5s at 3x.
-- Note: encounters.specialty_id is a denormalised copy with known integrity
-- issues (see profiling cross-table check 90); we use it here because it is
-- what the clinical schema offers an analyst. The reporting layer will fix this.
-- ============================================================================

SET search_path TO clinical, public;

-- Q1. How busy is each specialty, month by month?
--     Encounter volumes and DISTINCT patients, by visit type, per month.
SELECT
    s.specialty_name,                                   -- the specialty (joined for its name)
    date_trunc('month', e.admission_date) AS month,     -- bucket each encounter into its month
    e.visit_type,                                       -- outpatient | inpatient | emergency
    count(*)                      AS encounters,        -- how many visits in that cell
    count(DISTINCT e.patient_id)  AS distinct_patients  -- how many unique people
FROM encounters e
LEFT JOIN specialties s ON e.specialty_id = s.specialty_id   -- LEFT so unknown/orphan specialties still show
GROUP BY s.specialty_name, date_trunc('month', e.admission_date), e.visit_type
ORDER BY s.specialty_name, month, e.visit_type;


-- Q2. What conditions and treatments go together?
--     Most common diagnosis + procedure combinations, network-wide.
--     Diagnoses and procedures are both children of an encounter (many-to-many
--     THROUGH the encounter), so we pair them by shared encounter_id.
SELECT
    d.icd10_code, d.icd10_description,
    p.cpt_code,   p.cpt_description,
    count(*) AS co_occurrences                 -- how often this dx+procedure pair shows up
FROM diagnoses d
JOIN procedures p ON d.encounter_id = p.encounter_id   -- pair every diagnosis with every procedure on the same visit
GROUP BY d.icd10_code, d.icd10_description, p.cpt_code, p.cpt_description
ORDER BY co_occurrences DESC
LIMIT 50;


-- Q3. Which specialties keep readmitting patients?
--     Readmission = a discharge followed by a NEW encounter for the SAME patient
--     within 30 days. Rate per specialty = readmitted index encounters / all
--     discharged index encounters.
--     NOTE (definition holes to flag for Dr Mensah): this counts ANY later visit
--     (incl. planned follow-ups, outpatient visits, transfers) as a readmission,
--     and uses the index encounter's (unreliable) specialty_id.
WITH discharged AS (
    SELECT
        e.encounter_id,
        e.specialty_id,
        EXISTS (                                     -- was there a qualifying later visit?
            SELECT 1
            FROM encounters e2
            WHERE e2.patient_id   = e.patient_id         -- same patient
              AND e2.encounter_id <> e.encounter_id      -- a different visit
              AND e2.admission_date >  e.discharge_date                       -- after discharge
              AND e2.admission_date <= e.discharge_date + INTERVAL '30 days'  -- within 30 days
        ) AS readmitted
    FROM encounters e
    WHERE e.discharge_date IS NOT NULL               -- only discharged visits can start the clock
)
SELECT
    s.specialty_name,
    count(*)                                   AS discharged_encounters,
    count(*) FILTER (WHERE d.readmitted)        AS readmissions,
    round(100.0 * count(*) FILTER (WHERE d.readmitted) / count(*), 2) AS readmission_rate_pct
FROM discharged d
LEFT JOIN specialties s ON d.specialty_id = s.specialty_id
GROUP BY s.specialty_name
ORDER BY readmission_rate_pct DESC;


-- Q4. Where does the money come from? Revenue by specialty by month, from billing.
--     Revenue here = billed amount (charge_amount). paid_amount (collected) shown too,
--     since "revenue" can mean billed or collected — a definition choice to flag.
--     Billing has no specialty/date of its own, so we reach them THROUGH the encounter.
SELECT
    s.specialty_name,
    date_trunc('month', e.admission_date) AS month,
    sum(b.charge_amount) AS billed_revenue,     -- what was charged
    sum(b.paid_amount)   AS collected_revenue,  -- what was actually paid
    count(*)             AS bills
FROM billing b
JOIN encounters e  ON b.encounter_id = e.encounter_id      -- bill -> its encounter
LEFT JOIN specialties s ON e.specialty_id = s.specialty_id -- encounter -> specialty name
GROUP BY s.specialty_name, date_trunc('month', e.admission_date)
ORDER BY s.specialty_name, month;
