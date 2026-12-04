# Profiling checklist — HealthTech clinical extract

Nine data-quality dimensions, tailored to *this* schema. We run these in Phase 1 as
`integrity_checks.sql` (one row per check, `UNION ALL`), count each, cost each, and
**rank by risk** in `data_findings.md`. The last section lists things that **look**
wrong but are fine — surfacing those is graded too.

Legend: [fault] likely a real fault · [check] investigate · [benign] expected/benign (rule out, don't "fix").

---

## 1. Volume — did every row arrive?
CSV row count (minus header) vs `count(*)` in the database, per table. Any gap must be
explained (a bad row the loader skipped), not shrugged at. Feeds the Reconciliation table.
- All 8 tables: `wc -l` of the CSV vs `count(*)`.

## 2. Completeness — how much is missing (NULL per column)?
Count NULLs in every column; then judge which matter.
- [fault] `encounters.patient_id` / `provider_id` NULL → an encounter linked to nobody.
- [fault] `encounters.visit_type` NULL → can't bucket Q1.
- [fault] `patients.date_of_birth` NULL, `patients.sex` NULL.
- [fault] `billing.charge_amount` NULL → breaks Q4 revenue.
- [check] `diagnoses.icd10_code` / `procedures.cpt_code` NULL, `providers.npi` NULL.
- [benign] `encounters.discharge_date` NULL → encounter never closed (expected; matters for Q3).
- [benign] `encounters.department_id` NULL → rows before the mid-extract upgrade (expected; this is the recoverability subject, **not** a fault).

## 3. Uniqueness — anything repeated that shouldn't be? (beyond the PK)
- [check] `patients`: same person twice → `GROUP BY lower(first_name), lower(last_name), date_of_birth HAVING count(*)>1`.
- [fault] `providers.npi`: an NPI identifies one provider → `GROUP BY npi HAVING count(*)>1` (ignore NULLs).
- [fault] `billing`: same bill entered twice → `GROUP BY encounter_id, charge_amount, billed_at, payer_type HAVING count(*)>1`.
- [check] `diagnoses`: same code twice on one encounter → `GROUP BY encounter_id, icd10_code HAVING count(*)>1`.
- [check] `procedures`: `GROUP BY encounter_id, cpt_code, performed_at HAVING count(*)>1`.
- [check] `specialties` / `departments`: duplicate names.

## 4. Validity — is each value in the allowed form?
- [fault] `encounters.visit_type` ∈ {outpatient, inpatient, emergency} → `SELECT DISTINCT visit_type` (catches typos/casing/new values).
- [fault] `patients.sex` — sample shows `Female`, `F`, **`2`** → not a single allowed form. `SELECT DISTINCT sex`.
- [fault] `diagnoses.icd10_code` — sample shows `N18.3` (dotted) vs **`D571`** (no dot): ICD-10 should be letter+2 digits, optional `.`+more. Regex-check `^[A-Z][0-9]{2}`.
- [check] `providers.npi` = exactly 10 digits → `npi !~ '^\d{10}$'`.
- [check] `procedures.cpt_code` = 5 characters (CPT) → `cpt_code !~ '^\d{5}$'` (some may be alphanumeric HCPCS).
- [check] `billing.payment_status` (sample: `paid`, `written_off`), `payer_type` (`NHIS`, `private_insurance`), `encounters.admission_source` (`walk_in`, `ambulance`, `referral`), `discharge_disposition` (`home`) → `SELECT DISTINCT` each, confirm a closed set.

## 5. Consistency — is the same thing written one way?
- [fault] `patients.sex`: `M` / `Male` / `male` / `F` / `Female` / `1` / `2` coded differently by different systems → one spelling per real value?
- [check] `encounters.visit_type` casing (`Outpatient` vs `outpatient`).
- [fault] `diagnoses`: same `icd10_code` → different `icd10_description` (hand-entered in >1 system) → `GROUP BY icd10_code HAVING count(DISTINCT icd10_description)>1`.
- [check] `procedures`: same `cpt_code` → different `cpt_description`.
- [check] `patients.city` / `region`, `billing.payer_type` spelling/casing variants.
- [check] `departments`: same `hospital_id` → more than one `hospital_name` spelling.

## 6. Range — are numbers and dates believable?
- [fault] `billing.charge_amount` < 0, or = 0; `paid_amount` < 0.
- [fault] `patients.date_of_birth` in the future, absurdly old (< 1900), or **after** `registered_at`.
- [check] dates outside the ~2-year extract window: `admission_date` / `billed_at` / `performed_at` in the future (today = 2026-12-02) or long before the window.
- [check] `providers.hired_at` in the future.
- [check] encounter length `discharge_date - admission_date` negative (see §8) or implausibly long (> ~1 year).

## 7. Referential integrity — does every link point at something real?
Every link below is **"No foreign key"** in the schema. Anti-join each; count **true orphans**
(`fk IS NOT NULL AND parent missing`) **separately** from NULLs.
- [fault] `encounters.patient_id` → `patients`
- [fault] `encounters.provider_id` → `providers`
- [fault] `encounters.specialty_id` → `specialties`
- [check] `encounters.department_id` → `departments` (remember pre-upgrade NULLs are not orphans)
- [fault] `diagnoses.encounter_id` → `encounters`
- [fault] `procedures.encounter_id` → `encounters`
- [fault] `billing.encounter_id` → `encounters`
- [check] `procedures.provider_id` → `providers`
- [check] `providers.specialty_id` → `specialties`
- [check] `providers.department_id` → `departments`

## 8. Cross-field logic — do two columns in the same row agree?
- [fault] `encounters`: `discharge_date < admission_date` (impossible).
- [check] `encounters`: `discharge_disposition` set but `discharge_date` NULL (or the reverse).
- [fault] `billing`: `paid_amount > charge_amount` (paid more than charged).
- [check] `billing`: `payment_status = 'paid'` but `paid_amount < charge_amount` (or `= 0`).
- [check] `diagnoses.diagnosed_at` / `procedures.performed_at` outside `[admission_date, discharge_date]` (cross-table too — see §9).
- [check] `providers`: `active = true` but `hired_at` NULL.
- [check] `diagnoses.is_primary`: **more than one** primary per encounter, or **none** per encounter.

## 9. Cross-table logic — do two tables agree?
- [fault] **Specialty mismatch (the headline one):** `encounters.specialty_id` (a denormalised copy written by the front end) vs the provider's own `providers.specialty_id` for `encounters.provider_id`. Count mismatches — this directly threatens Q1 and Q4, which slice by specialty.
- [check] `diagnoses.diagnosed_at` / `procedures.performed_at` vs their encounter's admission/discharge window.
- [benign] `procedures.provider_id` ≠ `encounters.provider_id` → often legitimate (a different clinician performs the procedure); flag, don't assume fault.
- [benign] encounters with no `billing` row, or no `diagnoses` → may be normal (open/short visits).

---

# Beyond the nine — extra checks this dataset earns
The nine dimensions above are the frame, not the ceiling. These are specific to *this*
schema and the lab's questions; add them to the notebook too.

## 10. Timeliness / temporal coverage — when does the data actually span?
**Why:** the brief promises ~2 years, growth over time, and a **mid-extract system upgrade** that started populating `department_id`. We need the real timeline — it underpins Q1/Q4 (per-month) and especially the **provider-history recoverability** answer.
- [fault] **Find the upgrade cutover:** `max(admission_date)` where `department_id IS NULL` vs `min(admission_date)` where `department_id IS NOT NULL` → the date before which department history is simply absent.
- [check] min/max of every date column (`admission_date`, `discharge_date`, `diagnosed_at`, `performed_at`, `billed_at`, `registered_at`, `hired_at`) — does anything fall outside the window?
- [check] **Monthly encounter counts** — any empty months (collection gaps) or an implausible spike/cliff? (Also confirms Q1 has data for every month.)

## 11. Distribution / outliers — is anything statistically absurd?
**Why:** range checks catch impossible values; distribution catches *implausible* ones that still skew averages and totals.
- [check] `billing.charge_amount` percentiles (`percentile_cont(0.5/0.95/0.99)`) + max — a single 10,000,000 charge distorts Q4.
- [check] **encounters per patient** — a patient with hundreds of encounters may be a merge error or a test record.
- [check] **diagnoses per encounter** and **procedures per encounter** — extreme counts flag data-entry loops.

## 12. Sentinel / placeholder values — fake data wearing a real type
**Why:** systems often write a "magic" value instead of NULL; it passes type and range checks but isn't real.
- [check] sentinel dates: `date_of_birth`/`admission_date` = `1900-01-01`, `9999-12-31`, `1970-01-01`.
- [check] empty string vs NULL in text columns (`sex`, `region`, `discharge_disposition`) — `= ''` is not the same as NULL and hides in counts.
- [check] placeholder text: `sex`/`region`/`payer_type` IN ('Unknown','N/A','NA','','null').
- [check] zero-id foreign keys (`provider_id = 0`, `patient_id = 0`) used as "unknown".

## 13. Granularity / cardinality — sanity for the fact-table grain (feeds Part 2)
**Why:** before we declare "one row = one encounter," we must know how encounters relate to billing, diagnoses and procedures — or the grain loses or double-counts money and counts.
- [check] encounters with **0** billing rows, and encounters with **>1** billing row (does revenue sum cleanly per encounter?).
- [check] encounters with **0** diagnoses, and with **0** procedures (normal, but quantify).
- [fault] encounters with **>1** `is_primary = true` diagnosis, or **0** primary (Q2 and clinical logic assume one).
- [check] billing rows per encounter vs a single encounter total — informs whether billing is its own fact.

## 14. HealthTech business-rule checks (question-specific)
**Why:** these target the exact definitions the four questions depend on.
- [check] **Readmission-definition stress (Q3):** encounters with `discharge_date` NULL (can't start a 30-day clock); same-patient encounters that **overlap** in time; `discharge_disposition` indicating a **transfer** (a transfer-out then transfer-in could false-count as a readmission — a definition hole to name).
- [check] **visit_type vs stay length:** `outpatient` with a multi-day `discharge − admission`; `inpatient`/`emergency` with same-day or NULL discharge.
- [check] **billing coherence (Q4):** `payment_status = 'paid'` but `paid_amount < charge_amount`; status `written_off`/`denied` but `paid_amount > 0`.
- [check] **provider activity:** `active = false` providers who still have recent encounters/procedures.

---

## Looks wrong — is (probably) fine. Rule these out explicitly.
The brief grades surfacing *misleading* problems. Candidates here:
- `encounters.department_id` empty before the system upgrade → **by design**; it's the provider/department-history recoverability question, not a fault to "fix".
- `encounters.discharge_date` empty → encounter still open / never closed; expected.
- `departments.hospital_name` repeated on every row → denormalisation, not duplication.
- `encounters.specialty_id` existing as a denormalised copy → by design (but **mismatches** in §9 are real).
- `providers.active = false` → inactive provider, not bad data.
- `billing.paid_amount < charge_amount` → normal partial/pending payment, unless the status claims paid (§8).
- `procedures.provider_id` differing from the encounter's provider → usually legitimate (§9).

## For each real fault, record (into `data_findings.md`)
(1) what's wrong + the count · (2) the re-runnable query · (3) **what it costs, as a number or an honest "can't size it because…"** (never an adjective) · (4) the fix + its risk. **Rank by risk, not count.**
