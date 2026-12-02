-- ============================================================================
-- integrity_checks.sql  —  one-shot data-quality dashboard
-- ----------------------------------------------------------------------------
-- A single re-runnable report: ONE ROW PER CHECK, with the number of offending
-- rows (`n`). Companion to profiling.ipynb (narrative) and profiling_checklist.md
-- (the full catalogue). Run it against any database on the server:
--
--   docker compose exec -w /work db psql -U postgres -d scaled1x -f 01_diagnosis/profiling/integrity_checks.sql
--
-- `n = 0` means the check passed. `severity`: high = likely real fault,
-- med = investigate, info = expected/context (not a fault by itself).
-- Interpret, cost, and rank in 04_writeup/data_findings.md.
-- ============================================================================

SET search_path TO clinical, public;

-- This dashboard fires ~40 checks in one statement. Several want an 8 MB parallel
-- shared-memory segment, which overflows Docker's default 64 MB /dev/shm
-- ("could not resize shared memory segment ... No space left on device").
-- Counting faults is not timing-sensitive, so we disable parallelism here.
-- (The durable fix for heavy PARALLEL queries is shm_size in docker-compose.yml.)
SET max_parallel_workers_per_gather = 0;

SELECT ord, dimension, check_name, severity, n FROM (

  -- 1. VOLUME (context: row counts per table) -------------------------------
  SELECT 10 ord, '1 volume' dimension, 'encounters rows'  check_name, 'info' severity, (SELECT count(*) FROM encounters) n
  UNION ALL SELECT 11, '1 volume', 'diagnoses rows',  'info', (SELECT count(*) FROM diagnoses)
  UNION ALL SELECT 12, '1 volume', 'billing rows',    'info', (SELECT count(*) FROM billing)

  -- 2. COMPLETENESS (NULLs that matter; dept/discharge NULLs are expected) ---
  UNION ALL SELECT 20, '2 completeness', 'encounters.patient_id IS NULL',   'high', (SELECT count(*) FROM encounters WHERE patient_id IS NULL)
  UNION ALL SELECT 21, '2 completeness', 'encounters.provider_id IS NULL',  'high', (SELECT count(*) FROM encounters WHERE provider_id IS NULL)
  UNION ALL SELECT 22, '2 completeness', 'encounters.visit_type IS NULL',   'high', (SELECT count(*) FROM encounters WHERE visit_type IS NULL)
  UNION ALL SELECT 23, '2 completeness', 'encounters.specialty_id IS NULL', 'high', (SELECT count(*) FROM encounters WHERE specialty_id IS NULL)
  UNION ALL SELECT 24, '2 completeness', 'billing.charge_amount IS NULL',   'high', (SELECT count(*) FROM billing WHERE charge_amount IS NULL)
  UNION ALL SELECT 25, '2 completeness', 'patients.date_of_birth IS NULL',  'high', (SELECT count(*) FROM patients WHERE date_of_birth IS NULL)
  UNION ALL SELECT 26, '2 completeness', 'patients.sex IS NULL',            'med',  (SELECT count(*) FROM patients WHERE sex IS NULL)
  UNION ALL SELECT 27, '2 completeness', 'providers.npi IS NULL',           'med',  (SELECT count(*) FROM providers WHERE npi IS NULL)
  UNION ALL SELECT 28, '2 completeness', 'encounters.discharge_date IS NULL (expected: open)',    'info', (SELECT count(*) FROM encounters WHERE discharge_date IS NULL)
  UNION ALL SELECT 29, '2 completeness', 'encounters.department_id IS NULL (expected: pre-upgrade)', 'info', (SELECT count(*) FROM encounters WHERE department_id IS NULL)

  -- 3. UNIQUENESS (duplicates beyond the primary key) -----------------------
  UNION ALL SELECT 30, '3 uniqueness', 'providers sharing an NPI (dup values)', 'high',
    (SELECT count(*) FROM (SELECT npi FROM providers WHERE npi IS NOT NULL GROUP BY npi HAVING count(*) > 1) d)
  UNION ALL SELECT 31, '3 uniqueness', 'patients same (first,last,dob) (dup groups)', 'med',
    (SELECT count(*) FROM (SELECT 1 FROM patients GROUP BY lower(first_name), lower(last_name), date_of_birth HAVING count(*) > 1) d)
  UNION ALL SELECT 32, '3 uniqueness', 'billing same (encounter,charge,billed_at,payer) (dup groups)', 'high',
    (SELECT count(*) FROM (SELECT 1 FROM billing GROUP BY encounter_id, charge_amount, billed_at, payer_type HAVING count(*) > 1) d)

  -- 4. VALIDITY (value not in the allowed form) -----------------------------
  UNION ALL SELECT 40, '4 validity', 'visit_type not in {outpatient,inpatient,emergency}', 'high',
    (SELECT count(*) FROM encounters WHERE visit_type IS NOT NULL AND visit_type NOT IN ('outpatient','inpatient','emergency'))
  UNION ALL SELECT 41, '4 validity', 'npi not exactly 10 digits', 'med',
    (SELECT count(*) FROM providers WHERE npi IS NOT NULL AND npi !~ '^[0-9]{10}$')
  UNION ALL SELECT 42, '4 validity', 'icd10_code not letter+2digits pattern', 'high',
    (SELECT count(*) FROM diagnoses WHERE icd10_code IS NOT NULL AND icd10_code !~ '^[A-Z][0-9]{2}')
  UNION ALL SELECT 43, '4 validity', 'cpt_code not 5 digits', 'med',
    (SELECT count(*) FROM procedures WHERE cpt_code IS NOT NULL AND cpt_code !~ '^[0-9]{5}$')

  -- 5. CONSISTENCY (same real thing written many ways) ----------------------
  UNION ALL SELECT 50, '5 consistency', 'distinct sex spellings', 'med',
    (SELECT count(DISTINCT sex) FROM patients)
  UNION ALL SELECT 51, '5 consistency', 'patients.sex not in {M,F}', 'med',
    (SELECT count(*) FROM patients WHERE sex IS NOT NULL AND sex NOT IN ('M','F'))
  UNION ALL SELECT 52, '5 consistency', 'icd10_code with >1 description', 'high',
    (SELECT count(*) FROM (SELECT icd10_code FROM diagnoses GROUP BY icd10_code HAVING count(DISTINCT icd10_description) > 1) d)

  -- 6. RANGE (impossible numbers / dates) -----------------------------------
  UNION ALL SELECT 60, '6 range', 'billing.charge_amount < 0', 'high', (SELECT count(*) FROM billing WHERE charge_amount < 0)
  UNION ALL SELECT 61, '6 range', 'billing.charge_amount = 0', 'med',  (SELECT count(*) FROM billing WHERE charge_amount = 0)
  UNION ALL SELECT 62, '6 range', 'billing.paid_amount < 0',   'high', (SELECT count(*) FROM billing WHERE paid_amount < 0)
  UNION ALL SELECT 63, '6 range', 'patients.date_of_birth in the future', 'high', (SELECT count(*) FROM patients WHERE date_of_birth > current_date)
  UNION ALL SELECT 64, '6 range', 'patients.date_of_birth before 1900',   'med',  (SELECT count(*) FROM patients WHERE date_of_birth < DATE '1900-01-01')

  -- 7. REFERENTIAL INTEGRITY (no FKs: anti-join, true orphans only) ---------
  UNION ALL SELECT 70, '7 referential', 'encounters.patient_id -> patients (orphan)', 'high',
    (SELECT count(*) FROM encounters e LEFT JOIN patients p ON e.patient_id = p.patient_id WHERE e.patient_id IS NOT NULL AND p.patient_id IS NULL)
  UNION ALL SELECT 71, '7 referential', 'encounters.provider_id -> providers (orphan)', 'high',
    (SELECT count(*) FROM encounters e LEFT JOIN providers pr ON e.provider_id = pr.provider_id WHERE e.provider_id IS NOT NULL AND pr.provider_id IS NULL)
  UNION ALL SELECT 72, '7 referential', 'encounters.specialty_id -> specialties (orphan)', 'high',
    (SELECT count(*) FROM encounters e LEFT JOIN specialties s ON e.specialty_id = s.specialty_id WHERE e.specialty_id IS NOT NULL AND s.specialty_id IS NULL)
  UNION ALL SELECT 73, '7 referential', 'encounters.department_id -> departments (orphan)', 'med',
    (SELECT count(*) FROM encounters e LEFT JOIN departments d ON e.department_id = d.department_id WHERE e.department_id IS NOT NULL AND d.department_id IS NULL)
  UNION ALL SELECT 74, '7 referential', 'diagnoses.encounter_id -> encounters (orphan)', 'high',
    (SELECT count(*) FROM diagnoses x LEFT JOIN encounters e ON x.encounter_id = e.encounter_id WHERE x.encounter_id IS NOT NULL AND e.encounter_id IS NULL)
  UNION ALL SELECT 75, '7 referential', 'procedures.encounter_id -> encounters (orphan)', 'high',
    (SELECT count(*) FROM procedures x LEFT JOIN encounters e ON x.encounter_id = e.encounter_id WHERE x.encounter_id IS NOT NULL AND e.encounter_id IS NULL)
  UNION ALL SELECT 76, '7 referential', 'billing.encounter_id -> encounters (orphan)', 'high',
    (SELECT count(*) FROM billing b LEFT JOIN encounters e ON b.encounter_id = e.encounter_id WHERE b.encounter_id IS NOT NULL AND e.encounter_id IS NULL)
  UNION ALL SELECT 77, '7 referential', 'procedures.provider_id -> providers (orphan)', 'med',
    (SELECT count(*) FROM procedures x LEFT JOIN providers pr ON x.provider_id = pr.provider_id WHERE x.provider_id IS NOT NULL AND pr.provider_id IS NULL)
  UNION ALL SELECT 78, '7 referential', 'providers.specialty_id -> specialties (orphan)', 'med',
    (SELECT count(*) FROM providers p LEFT JOIN specialties s ON p.specialty_id = s.specialty_id WHERE p.specialty_id IS NOT NULL AND s.specialty_id IS NULL)

  -- 8. CROSS-FIELD LOGIC (two columns, same row, disagree) ------------------
  UNION ALL SELECT 80, '8 cross-field', 'discharge_date < admission_date', 'high',
    (SELECT count(*) FROM encounters WHERE discharge_date < admission_date)
  UNION ALL SELECT 81, '8 cross-field', 'billing.paid_amount > charge_amount', 'high',
    (SELECT count(*) FROM billing WHERE paid_amount > charge_amount)
  UNION ALL SELECT 82, '8 cross-field', 'encounters with >1 primary diagnosis', 'med',
    (SELECT count(*) FROM (SELECT encounter_id FROM diagnoses WHERE is_primary GROUP BY encounter_id HAVING count(*) > 1) d)

  -- 9. CROSS-TABLE LOGIC (two tables disagree) ------------------------------
  UNION ALL SELECT 90, '9 cross-table', 'encounter specialty <> provider specialty', 'high',
    (SELECT count(*) FROM encounters e JOIN providers pr ON e.provider_id = pr.provider_id WHERE e.specialty_id IS DISTINCT FROM pr.specialty_id)

) checks
ORDER BY ord;
