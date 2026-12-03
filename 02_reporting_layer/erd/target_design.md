# Target reporting layer — design (ERD)

![target design](target_design.svg)

**The ERD of record is [`target_design.drawio`](target_design.drawio)**; the picture above
([`target_design.svg`](target_design.svg)) is rendered from the same geometry so the diagram is
viewable without opening anything. Both are produced by
[`tools/make_erd.py`](../../tools/make_erd.py) — re-run `python tools/make_erd.py` after editing
the table or relationship lists at the top of that script. Open the `.drawio` file in
[app.diagrams.net](https://app.diagrams.net), the draw.io desktop app, or the VS Code "Draw.io
Integration" extension.

It shows all 12 modelled tables with every column and type, a PK/FK gutter, each table's **grain**
as a subtitle, crow's-foot connectors attached to the exact foreign-key column, and a legend
explaining the notation in plain words.

It uses a **channel layout** so the diagram stays readable: facts in one column, dimensions in
another, and three empty channels between and around them that carry nothing but connectors —
fact→fact on the left, fact→dimension in the middle, dimension→dimension on the right. Every
connector is orthogonal (out sideways, down its own vertical lane, in sideways) and every lane
sits in a channel, so **no line ever crosses a table** and nothing runs diagonally.

The Mermaid block below is a third rendering of the same model, inline for anyone reading this
file on GitHub.

A **separate `reporting` schema** on the same PostgreSQL 16 server (hard rule 1 — PostgreSQL
only; hard rule 2 — the `clinical` schema is never touched, only read). The design is the fact
**constellation** locked in [ADR-001](../../03_decisions/decisions/ADR-001-fact-grain.md):
atomic facts at their own grains, sharing conformed dimensions, with pre-computed answers layered
on top.

Unlike the source, **every relationship here is an enforced foreign key** (solid lines) and every
join column is indexed — that is what turns a 40-minute question into a sub-second one.

### Reading the notation (cardinality)

Every relationship in this design is **exactly one → zero-or-many**, with a single exception.
The two ends are decided by different things, which is why it is worth stating:

| End of the line | What it answers | What decides it |
|---|---|---|
| **Parent** (dimension) — double bar `‖` | How many parent rows does one fact row point at? | The **DDL**. All 21 foreign keys are `NOT NULL`, so the answer is **exactly one**. |
| **Child** (fact) — circle + crow's foot `○<` | How many fact rows does one dimension row have? | **Nothing in the DDL constrains this.** A schema never forces a parent to have children, so the honest answer is **zero or many**. |

**The one exception:** `fact_encounter.discharge_date_key` is the only nullable foreign key
(`ddl.sql:133` — NULL means the encounter is still open), so its parent end is **zero-or-one**,
drawn as a bar + circle on a dashed line.

Why the child end is *zero*-or-many rather than one-or-many: a plain crow's foot would claim every
dimension row has at least one fact. That is not true and not enforced — a calendar day with no
encounters, an ICD code nobody used, an encounter that was never billed, an encounter with a
diagnosis but no procedure (so no row in `bridge_dx_proc`) are all legal. Drawing it as
one-or-many would be a promise the database does not keep.

`bridge_dx_proc` looks like a many-to-many and conceptually is one; drawn as foreign keys it is
three separate one-to-many relationships *into* the bridge. That is the point of the bridge — see
[ADR-003](../../03_decisions/decisions/ADR-003-dx-proc-bridge.md).

```mermaid
erDiagram
    dim_date              ||--o{ fact_encounter : "admission_date_key"
    dim_date              |o--o{ fact_encounter : "discharge_date_key (nullable)"
    dim_patient           ||--o{ fact_encounter : "patient_key"
    dim_provider_history  ||--o{ fact_encounter : "provider_key (version @ admission)"
    dim_specialty         ||--o{ fact_encounter : "specialty_key"
    dim_department        ||--o{ fact_encounter : "department_key"

    fact_encounter        ||--o{ fact_diagnosis : "encounter_key"
    fact_encounter        ||--o{ fact_procedure : "encounter_key"
    fact_encounter        ||--o{ fact_billing   : "encounter_key"
    fact_encounter        ||--o{ bridge_dx_proc : "encounter_key"

    dim_date              ||--o{ fact_billing   : "billed_date_key"
    dim_icd               ||--o{ fact_diagnosis : "icd_key"
    dim_cpt               ||--o{ fact_procedure : "cpt_key"
    dim_provider_history  ||--o{ fact_procedure : "provider_key"
    dim_icd               ||--o{ bridge_dx_proc : "icd_key"
    dim_cpt               ||--o{ bridge_dx_proc : "cpt_key"

    dim_patient           ||--o{ fact_billing   : "patient_key"
    dim_specialty         ||--o{ fact_billing   : "specialty_key"
    dim_date              ||--o{ fact_diagnosis : "diagnosed_date_key"
    dim_date              ||--o{ fact_procedure : "performed_date_key"
    dim_specialty         ||--o{ dim_provider_history : "specialty_key"
    dim_department        ||--o{ dim_provider_history : "department_key"

    dim_date {
        int  date_key PK
        date full_date
        int  year
        int  month
        text month_name
        int  quarter
    }
    dim_patient {
        int  patient_key PK "surrogate"
        int  patient_id "natural key"
        int  master_patient_key "resolves duplicates (F-05)"
        text first_name
        text last_name
        date date_of_birth
        text sex "standardised: M | F | U (F-50/51)"
        text city
        text region
    }
    dim_provider_history {
        int  provider_key PK "surrogate — one row per version"
        int  provider_id "natural key"
        text full_name
        text npi
        int  specialty_key FK
        int  department_key FK
        date effective_from "SCD-2"
        date effective_to "SCD-2 (9999-12-31 if current)"
        boolean is_current
    }
    dim_specialty {
        int  specialty_key PK
        int  specialty_id "natural"
        text specialty_name
    }
    dim_department {
        int  department_key PK
        int  department_id "natural"
        text department_name
        int  hospital_id
        text hospital_name
    }
    dim_icd {
        int  icd_key PK
        text icd10_code
        text icd10_description "canonical (one desc per code)"
    }
    dim_cpt {
        int  cpt_key PK
        text cpt_code
        text cpt_description
    }

    fact_encounter {
        int  encounter_key PK "= encounter_id (degenerate)"
        int  patient_key FK
        int  provider_key FK "SCD-2 version valid @ admission"
        int  specialty_key FK "derived from provider (fixes F-01)"
        int  department_key FK
        int  admission_date_key FK
        int  discharge_date_key FK "unknown member if open"
        text visit_type "degenerate: outpatient|inpatient|emergency"
        int  length_of_stay_days
        boolean readmitted_30d "PRECOMPUTED — fixes Q3"
        int  days_to_next_admission "PRECOMPUTED"
        int  encounter_count "= 1 (additive)"
    }
    fact_billing {
        int  billing_key PK "= billing_id (degenerate)"
        int  encounter_key FK "unknown member if orphan (F-03)"
        int  patient_key FK
        int  specialty_key FK
        int  billed_date_key FK
        text payer_type "degenerate"
        numeric charge_amount
        numeric paid_amount
        boolean is_duplicate "flags the 420 double-inserts (F-02)"
    }
    fact_diagnosis {
        int  diagnosis_key PK "= diagnosis_id"
        int  encounter_key FK
        int  icd_key FK
        boolean is_primary
        int  diagnosed_date_key FK
    }
    fact_procedure {
        int  procedure_key PK "= procedure_id"
        int  encounter_key FK
        int  cpt_key FK
        int  provider_key FK
        int  performed_date_key FK
    }
    bridge_dx_proc {
        int  encounter_key FK
        int  icd_key FK
        int  cpt_key FK
        int  pair_count "diagnosis+procedure co-occurrence"
    }
```

## One row of each table (the grains)

| Table | One row = | Role |
|---|---|---|
| `fact_encounter` | one patient encounter | **central fact** (Q1, Q3) |
| `fact_billing` | one bill line | revenue (Q4); keeps orphan bills via an unknown-encounter member |
| `fact_diagnosis` / `fact_procedure` | one diagnosis / one procedure line | line detail |
| `bridge_dx_proc` | one diagnosis+procedure pairing on an encounter | resolves the Q2 many-to-many |
| `dim_date` | one calendar day | month/quarter rollups without `date_trunc` at query time |
| `dim_patient` | one patient (deduplicated) | distinct-patient and readmission identity |
| `dim_provider_history` | **one provider *for one time span*** | SCD-2 — "where did this provider work in March?" |
| `dim_specialty` / `dim_department` / `dim_icd` / `dim_cpt` | one reference value | conformed lookups, cleaned |

## How each question is answered — and why it's now fast

- **Q1 busyness:** read a tiny pre-aggregated mart `mart_specialty_month` (built from
  `fact_encounter` + `dim_date` + `dim_specialty`). No per-query sort of 554k rows → the
  on-disk sort that made Q1 borderline disappears.
- **Q2 combinations:** aggregate `bridge_dx_proc` (the many-to-many is resolved once at load, not
  re-joined every query).
- **Q3 readmissions:** the 30-day flag is **pre-computed** on `fact_encounter.readmitted_30d` by
  a single window-function pass at load. The query becomes `count(*) FILTER (WHERE readmitted_30d)`
  per specialty — a cheap group-by instead of the O(n²) correlated subquery that could not finish.
- **Q4 revenue:** read `mart_revenue_specialty_month` (built from `fact_billing`, de-duplicated,
  specialty attached). Orphan bills land on the unknown-encounter member so the money stays
  visible instead of vanishing.

## The two design moves that do the heavy lifting

**1. SCD Type 2 on provider department/specialty (the compliance requirement).**
A normal dimension keeps only the latest value — exactly the source's flaw (`providers` stores
*current* department only). Type 2 keeps a **new row each time a provider's department or
specialty changes**, stamped with `effective_from` / `effective_to`. `fact_encounter` links to the
provider *version whose date range contains the admission date*, so a March report shows March's
assignment. This also fixes **F-01**: the encounter's trustworthy specialty is read from the
provider's version at that time, not the hand-copied `encounters.specialty_id`.

> **Recoverability (honest, full answer in ADR-004):** the source stores only *today's* provider
> department, so true history was never tracked. Going forward we capture every change from load
> onward (fully reliable). Backward, we can partially reconstruct department from
> `encounters.department_id` — but only for encounters *after* the mid-window system upgrade
> (41% are NULL before it, finding #29). So: reliable from now on; partially inferable back to the
> upgrade; unknown before it — stated, not guessed.

**2. Pre-computed answers (the "what I pre-computed" ADR).**
The atomic facts are the source of truth; the four questions are served by small **materialized
marts** refreshed on a schedule (`mart_specialty_month`, `mart_revenue_specialty_month`,
`mart_dx_proc_combos`, `mart_readmission_by_specialty`) plus the readmission flag on
`fact_encounter`. Correctness lives in the facts; speed lives in the marts — rebuildable and
disposable.

## Findings fixed by construction

| Finding | Source problem | Fixed here by |
|---|---|---|
| F-01 | hand-copied encounter specialty | `specialty_key` derived from provider's SCD-2 version |
| F-02 | 420 duplicate bills | `is_duplicate` flag; marts count each bill once |
| F-03 | 311 orphan bills dropped | unknown-encounter member keeps them in `fact_billing` |
| F-04 | 180 discharge < admission | flagged/excluded in load; LOS validated |
| F-05 | duplicate patient ids | `master_patient_key` in `dim_patient` |
| F-07 | orphan encounters | enforced FKs + unknown members |
| Q3 DNF | O(n²) correlated subquery | pre-computed `readmitted_30d` |
| slowness | no indexes | enforced FKs + indexes on every join/filter key |

## What this deliberately does **not** add (avoiding over-engineering)

No snapshot/accumulating-snapshot facts, no patient SCD-2 (patients' attributes don't drive the
four questions), no payer dimension (payer isn't in any of the four questions — kept as a
degenerate column). Atomic where the questions reach, and stop.
