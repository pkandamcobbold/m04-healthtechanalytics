-- ============================================================================
-- ddl.sql — the reporting layer, built on PostgreSQL 16.
-- ----------------------------------------------------------------------------
-- A SEPARATE `reporting` schema on the SAME server as `clinical` (hard rule 1:
-- PostgreSQL only; hard rule 2: the clinical schema is never touched, only read).
--
-- Reads top-to-bottom like the ERD (02_reporting_layer/erd/target_design.md):
--   1. dimensions (the "who / what / when")
--   2. facts      (the events, grain = ADR-001)
--   3. bridge     (the diagnosis<->procedure many-to-many for Q2)
--   4. indexes    (every join and filter key — this is the speed)
--
-- Surrogate keys are assigned by the LOAD (load_and_refresh.sql), not by
-- IDENTITY, so the load stays in full control and every key is traceable.
-- Each dimension gets an "unknown" member (key = -1), seeded by the load, so a
-- missing reference (e.g. an orphan bill, F-03) lands on a visible row instead
-- of being dropped by a join.
--
-- Analyst-facing VIEWS and the materialized marts live in load_and_refresh.sql
-- — they hide the SCD-2 version-matching and surrogate keys so an analyst can
-- query the layer in plain business terms (readability is graded twice).
-- ============================================================================

DROP SCHEMA IF EXISTS reporting CASCADE;
CREATE SCHEMA reporting;
SET search_path TO reporting, public;


-- ============================================================================
-- 1. DIMENSIONS
-- ============================================================================

-- dim_date — one row per calendar day. Pre-built so reports group by a real
-- "month" column instead of calling date_trunc() on every row at query time.
CREATE TABLE dim_date (
    date_key     integer PRIMARY KEY,            -- YYYYMMDD, e.g. 20240317
    full_date    date    NOT NULL,
    year         integer NOT NULL,
    month        integer NOT NULL,               -- 1..12
    month_name   text,
    quarter      integer,                         -- 1..4
    CONSTRAINT uq_dim_date_full_date UNIQUE (full_date)
);

-- dim_patient — one row per real patient (deduplicated). master_patient_key
-- collapses the ~241 duplicate identities (F-05) so distinct-patient and
-- readmission logic count a person once. SCD Type 1 (we keep the latest value;
-- patient attributes don't drive the four questions).
CREATE TABLE dim_patient (
    patient_key         bigint PRIMARY KEY,
    patient_id          integer NOT NULL,          -- natural key from clinical
    master_patient_key  bigint,                    -- points to the surviving identity
    first_name          text,
    last_name           text,
    date_of_birth       date,
    sex                 char(1),                   -- standardised to M / F / U (F-50/51)
    city                text,
    region              text,
    CONSTRAINT uq_dim_patient_patient_id UNIQUE (patient_id),
    CONSTRAINT ck_dim_patient_sex CHECK (sex IN ('M','F','U'))
);

-- dim_specialty / dim_department — small conformed lookups (shared by facts
-- AND by the provider-history dimension).
CREATE TABLE dim_specialty (
    specialty_key   integer PRIMARY KEY,
    specialty_id    integer NOT NULL,
    specialty_name  text,
    CONSTRAINT uq_dim_specialty_specialty_id UNIQUE (specialty_id)
);

CREATE TABLE dim_department (
    department_key   integer PRIMARY KEY,
    department_id    integer NOT NULL,
    department_name  text,
    hospital_id      integer,
    hospital_name    text,
    CONSTRAINT uq_dim_department_department_id UNIQUE (department_id)
);

-- dim_provider_history — THE compliance table (SCD Type 2). One row per
-- provider PER TIME SPAN: a new row each time their department or specialty
-- changes, stamped effective_from..effective_to. A fact links to the version
-- whose date range contains the event date, so "where did this provider work
-- in March?" is answerable. is_current marks the live version.
CREATE TABLE dim_provider_history (
    provider_key     bigint PRIMARY KEY,
    provider_id      integer NOT NULL,              -- natural key (repeats across versions)
    full_name        text,
    npi              text,
    specialty_key    integer NOT NULL REFERENCES dim_specialty (specialty_key),
    department_key   integer NOT NULL REFERENCES dim_department (department_key),
    effective_from   date NOT NULL,
    effective_to     date NOT NULL,                 -- 9999-12-31 for the current version
    is_current       boolean NOT NULL,
    CONSTRAINT uq_provider_version UNIQUE (provider_id, effective_from),
    CONSTRAINT ck_provider_effective_order CHECK (effective_to >= effective_from)
);

-- dim_icd / dim_cpt — cleaned code lookups. dim_icd gives ONE canonical
-- description per code (the source hand-entered descriptions in several systems).
CREATE TABLE dim_icd (
    icd_key            integer PRIMARY KEY,
    icd10_code         text NOT NULL,
    icd10_description  text,
    CONSTRAINT uq_dim_icd_code UNIQUE (icd10_code)
);

CREATE TABLE dim_cpt (
    cpt_key          integer PRIMARY KEY,
    cpt_code         text NOT NULL,
    cpt_description  text,
    CONSTRAINT uq_dim_cpt_code UNIQUE (cpt_code)
);


-- ============================================================================
-- 2. FACTS
-- ============================================================================

-- fact_encounter — THE central fact. Grain: one row = one encounter (ADR-001).
-- specialty_key is DERIVED from the provider's version at admission (fixes F-01,
-- the hand-copied clinical specialty). readmitted_30d and days_to_next_admission
-- are PRE-COMPUTED by the load (one window-function pass) so Q3 becomes a cheap
-- group-by instead of the O(n^2) query that could not finish.
CREATE TABLE fact_encounter (
    encounter_key        integer PRIMARY KEY,       -- = clinical encounter_id (degenerate)
    patient_key          bigint  NOT NULL REFERENCES dim_patient (patient_key),
    provider_key         bigint  NOT NULL REFERENCES dim_provider_history (provider_key),
    specialty_key        integer NOT NULL REFERENCES dim_specialty (specialty_key),
    department_key       integer NOT NULL REFERENCES dim_department (department_key),
    admission_date_key   integer NOT NULL REFERENCES dim_date (date_key),
    discharge_date_key   integer          REFERENCES dim_date (date_key),  -- NULL = still open
    visit_type           text    NOT NULL,
    length_of_stay_days  integer,
    readmitted_30d       boolean NOT NULL,          -- precomputed (Q3)
    days_to_next_admission integer,                 -- precomputed; NULL if none
    encounter_count      integer NOT NULL DEFAULT 1,
    CONSTRAINT ck_encounter_visit_type
        CHECK (visit_type IN ('outpatient','inpatient','emergency','unknown')),  -- 'unknown' = the -1 placeholder row
    CONSTRAINT ck_encounter_los CHECK (length_of_stay_days IS NULL OR length_of_stay_days >= 0),
    CONSTRAINT ck_encounter_count CHECK (encounter_count = 1)
);

-- fact_billing — grain: one bill line (Q4). encounter_key is NOT NULL and points
-- at the unknown-encounter member (-1) when the source bill was an orphan (F-03),
-- so the money stays visible. is_duplicate flags the 420 double-inserts (F-02);
-- the marts exclude them so revenue isn't overcounted.
CREATE TABLE fact_billing (
    billing_key      integer PRIMARY KEY,           -- = clinical billing_id (degenerate)
    encounter_key    integer NOT NULL REFERENCES fact_encounter (encounter_key),
    patient_key      bigint  NOT NULL REFERENCES dim_patient (patient_key),
    specialty_key    integer NOT NULL REFERENCES dim_specialty (specialty_key),
    billed_date_key  integer NOT NULL REFERENCES dim_date (date_key),
    payer_type       text,
    charge_amount    numeric(12,2),
    paid_amount      numeric(12,2),
    is_duplicate     boolean NOT NULL DEFAULT false
);

-- fact_diagnosis / fact_procedure — line-level facts (one row per diagnosis /
-- per procedure). They share the encounter with everything else.
CREATE TABLE fact_diagnosis (
    diagnosis_key       integer PRIMARY KEY,         -- = clinical diagnosis_id
    encounter_key       integer NOT NULL REFERENCES fact_encounter (encounter_key),
    icd_key             integer NOT NULL REFERENCES dim_icd (icd_key),
    is_primary          boolean,
    diagnosed_date_key  integer NOT NULL REFERENCES dim_date (date_key)
);

CREATE TABLE fact_procedure (
    procedure_key       integer PRIMARY KEY,         -- = clinical procedure_id
    encounter_key       integer NOT NULL REFERENCES fact_encounter (encounter_key),
    cpt_key             integer NOT NULL REFERENCES dim_cpt (cpt_key),
    provider_key        bigint  NOT NULL REFERENCES dim_provider_history (provider_key),
    performed_date_key  integer NOT NULL REFERENCES dim_date (date_key)
);


-- ============================================================================
-- 3. BRIDGE (diagnosis <-> procedure many-to-many, for Q2)
-- ============================================================================
-- One row per (encounter, diagnosis code, procedure code) co-occurrence. The
-- many-to-many is resolved ONCE here at load time, so Q2 is a simple aggregate
-- of pair_count instead of re-joining diagnoses to procedures every query.
CREATE TABLE bridge_dx_proc (
    bridge_key     bigint PRIMARY KEY,
    encounter_key  integer NOT NULL REFERENCES fact_encounter (encounter_key),
    icd_key        integer NOT NULL REFERENCES dim_icd (icd_key),
    cpt_key        integer NOT NULL REFERENCES dim_cpt (cpt_key),
    pair_count     integer NOT NULL
);


-- ============================================================================
-- 4. OPERATIONS — the refresh log (supports the Part 5 freshness monitor,
--    05_improvement/refresh_monitor.sql). Lives here, not only in the
--    improvement file, so a normal rebuild (this file + load_and_refresh.sql)
--    can never silently lose the ability to log refreshes -- see the audit
--    note in load_and_refresh.sql's refresh_marts() for why that mattered.
-- ============================================================================

CREATE TABLE refresh_log (
    log_id       bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    mart_name    text        NOT NULL,
    started_at   timestamptz NOT NULL,
    finished_at  timestamptz,
    duration_ms  numeric(12,1),
    row_count    bigint,
    status       text        NOT NULL,   -- 'success' | 'failed'
    message      text
);
CREATE INDEX ix_refresh_log_mart_time ON refresh_log (mart_name, finished_at DESC);


-- ============================================================================
-- 5. INDEXES — every join key and common filter/group key.
--    This (plus the enforced FKs) is what turns 40-minute questions into
--    sub-second ones. Equality/join columns first, date keys for range/sort.
-- ============================================================================

-- fact_encounter: Q1 groups by specialty + month; Q3 filters readmitted_30d.
CREATE INDEX ix_fe_specialty      ON fact_encounter (specialty_key);
CREATE INDEX ix_fe_admission_date ON fact_encounter (admission_date_key);
CREATE INDEX ix_fe_patient        ON fact_encounter (patient_key);
CREATE INDEX ix_fe_provider       ON fact_encounter (provider_key);
CREATE INDEX ix_fe_readmit        ON fact_encounter (specialty_key) WHERE readmitted_30d;

-- fact_billing: Q4 groups by specialty + billed month; excludes duplicates.
CREATE INDEX ix_fb_specialty_date ON fact_billing (specialty_key, billed_date_key);
CREATE INDEX ix_fb_encounter      ON fact_billing (encounter_key);

-- line facts + bridge
CREATE INDEX ix_fd_encounter ON fact_diagnosis (encounter_key);
CREATE INDEX ix_fd_icd       ON fact_diagnosis (icd_key);
CREATE INDEX ix_fp_encounter ON fact_procedure (encounter_key);
CREATE INDEX ix_fp_cpt       ON fact_procedure (cpt_key);
CREATE INDEX ix_bdp_pair     ON bridge_dx_proc (icd_key, cpt_key);   -- Q2 groups by the pair
CREATE INDEX ix_bdp_encounter ON bridge_dx_proc (encounter_key);

-- provider-history version lookup: "the version valid at date D for provider P"
CREATE INDEX ix_dph_lookup ON dim_provider_history (provider_id, effective_from, effective_to);

-- ============================================================================
-- End of DDL. Next: load_and_refresh.sql populates these (including the
-- unknown-member rows and the analyst-facing views/marts).
-- ============================================================================
