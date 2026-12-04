# Part 2 — The reporting layer

A separate `reporting` schema on the same PostgreSQL 16 server. The clinical schema is read, never
written. This is the **"after"** half of the lab.

**If you read one file, read [`how_it_works.md`](how_it_works.md)** — the whole design explained in
plain language, no database background assumed.

| File | What it is |
|---|---|
| [`how_it_works.md`](how_it_works.md) | The design explained for a smart non-DBA: why the old way was slow, what was built, how it stays current, what to be careful about. |
| [`erd/`](erd/) | The diagrams. [`erd/source_schema.md`](erd/source_schema.md) is the clinical system as given; [`erd/target_design.md`](erd/target_design.md) is this design. Both have a `.drawio` file as the version of record. |
| [`ddl.sql`](ddl.sql) | The schema itself: 7 dimensions, 4 facts, 1 bridge, the refresh log, and every index. Runs top to bottom. |
| [`load_and_refresh.sql`](load_and_refresh.sql) | How data gets in and stays current: surrogate keys, the SCD-2 provider history, the pre-computed readmission flag, the four materialized marts, and `refresh_marts()`. |
| [`layer_queries.sql`](layer_queries.sql) | The same four questions, re-answered against this layer. Sub-millisecond at both scales. |

Run order is `ddl.sql` → `load_and_refresh.sql` → `layer_queries.sql`; the exact commands are in the
[root README](../README.md#4-part-2--the-after).

**The saved answers are filled in when they are created**, so `layer_queries.sql` works straight
after `load_and_refresh.sql`. They are a snapshot: once the clinical data changes, run
`CALL reporting.refresh_marts();` before querying, or the reports show the previous answer.

## What happens when a refresh fails

Two different jobs, with different behaviour. Both are stated here because neither is all-or-nothing.

**The nightly refresh, `refresh_marts()`.** It refreshes the four saved answers one at a time and
**commits after each one**. It is deliberately *not* atomic across the four:

| If it fails on… | Already refreshed | The failing one | Not yet reached |
|---|---|---|---|
| the third saved answer | first two: new data, committed, logged | keeps its **previous** contents | fourth: keeps its previous contents |

- No saved answer is ever left half-built. `REFRESH … CONCURRENTLY` builds the new version alongside
  the old and swaps it in only on success, so readers see either the old answer or the new one.
- Committing per answer is the point: the ones that succeeded stay fresh, and the log shows exactly
  which one is behind.
- **Known limitation:** a failed refresh writes **no** `failed` row to `refresh_log`, although the
  table's `status` column allows one. `REFRESH … CONCURRENTLY` cannot run inside the error-catching
  block PL/pgSQL would need to record it. A failure is therefore detected by **staleness**: the
  saved answer's last successful refresh stops advancing, and after 26 hours the Part 5 monitor
  reports it as `STALE`. The error itself is returned to whatever ran the command.

**The full reload, `load_and_refresh.sql`.** It empties every reporting table and reloads it,
statement by statement. It is **not** wrapped in one transaction, so a failure partway through
leaves the layer partly loaded. It is safe to re-run from the top: it starts by emptying the tables,
so a second run never duplicates anything. Run it with `-v ON_ERROR_STOP=1` (as the README does) so
it stops at the first error instead of carrying on. Wrapping section A in a single transaction would
make it all-or-nothing; that is a sensible next hardening step, not done here.

## Contracts — what each table guarantees

What a consumer can rely on without reading the DDL. Enforced by the database, not by convention.

| Table | One row = | Unique key | Always filled in (`NOT NULL`) | Other rules |
|---|---|---|---|---|
| `fact_encounter` | one visit | `encounter_key` | patient, provider, specialty, department, admission date, visit type, readmission flag | `visit_type` is outpatient / inpatient / emergency / unknown; length of stay is empty or ≥ 0; `encounter_count` = 1 |
| `fact_billing` | one bill line | `billing_key` | visit, patient, specialty, billed date, duplicate flag | money is `numeric(12,2)`; an orphan bill points at visit `-1` |
| `fact_diagnosis` | one diagnosis line | `diagnosis_key` | visit, diagnosis code, diagnosed date | — |
| `fact_procedure` | one procedure line | `procedure_key` | visit, procedure code, provider, performed date | — |
| `bridge_dx_proc` | one (visit, diagnosis code, procedure code) | `bridge_key` | all three keys, `pair_count` | see ADR-003 for the counting rule |
| `dim_patient` | one patient record | `patient_key`; `patient_id` unique | `patient_id` | `sex` can only be `M`, `F` or `U`; the column itself may be empty, but the load always sets it |
| `dim_provider_history` | one provider for one time span | `provider_key`; (`provider_id`, `effective_from`) unique | provider, specialty, department, both effective dates, `is_current` (name and NPI may be empty) | `effective_to` ≥ `effective_from`; current version ends 9999-12-31 |
| `dim_specialty`, `dim_department`, `dim_icd`, `dim_cpt` | one reference value | surrogate key; natural code unique | the natural code | — |
| `dim_date` | one calendar day | `date_key` (YYYYMMDD); `full_date` unique | date, year, month | — |

Every foreign key is enforced. The only one allowed to be empty is
`fact_encounter.discharge_date_key`, which is empty while a visit is still open. Every dimension has
an **unknown member with key `-1`**, so a missing reference lands on a visible "Unknown" row instead
of being dropped by a join.

**How `sex` is standardised.** The clinical system stores it as free text, coded differently by
different systems (`sex` in `source/schema.sql` is never edited — the rule is applied on the way
in). Case is ignored:

| Source value | Becomes |
|---|---|
| `m`, `male`, `1` | `M` |
| `f`, `female`, `2` | `F` |
| anything else, including empty | `U` (unknown) |

The rule lives in section A of [`load_and_refresh.sql`](load_and_refresh.sql), in the
`patients_std` step, and the `CHECK` on `dim_patient.sex` rejects any other value.

Why each design choice was made is in [`../03_decisions/`](../03_decisions/) — in particular what one
row of the central table means (ADR-001) and what was pre-computed (ADR-005).
