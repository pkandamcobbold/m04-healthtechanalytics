# Source clinical schema — as given (ERD)

**Rendered ERD (Lucidchart):** ![source schema](source_schema_lucid.png)
Editable version: <https://lucid.app/lucidchart/d2c79a48-a93b-4b43-90e7-c4de5cc38ba9/view>
(The Mermaid source below is the version-controlled copy; the PNG is the Lucid export.)


This is the clinical system reproduced exactly as extracted (`source/schema.sql`). It is a
normalised transactional schema built to *record* care one row at a time. Two things the diagram
must make obvious, because they are the whole reason a reporting layer is needed:

- **No foreign keys.** Every relationship below is *intended* but **not enforced** by the
  database. That is why orphans exist (findings F-03, F-07) — nothing stops a bill or encounter
  pointing at a row that isn't there.
- **No indexes beyond the primary keys.** Every analytical query is a full table scan, which is
  why Q3 could not finish and Q1 sits on the edge of the budget.

> The lines are drawn as "one-to-many, optional" to reflect reality: the child *may* reference a
> parent, but nothing guarantees the parent exists.

```mermaid
erDiagram
    specialties ||..o{ providers   : "specialty_id — no FK"
    departments ||..o{ providers   : "department_id — CURRENT only, no history (F-? SCD)"
    specialties ||..o{ encounters  : "specialty_id — denormalised copy, no FK (F-01)"
    departments ||..o{ encounters  : "department_id — added mid-window, NULL before (expected)"
    patients    ||..o{ encounters  : "patient_id — no FK (F-07: 95 orphans)"
    providers   ||..o{ encounters  : "provider_id — no FK (F-07: 240 orphans)"
    encounters  ||..o{ diagnoses   : "encounter_id — no FK"
    encounters  ||..o{ procedures  : "encounter_id — no FK"
    encounters  ||..o{ billing     : "encounter_id — no FK (F-03: 311 orphans)"
    providers   ||..o{ procedures  : "provider_id — no FK"

    specialties {
        integer specialty_id PK
        text    specialty_name
    }
    departments {
        integer department_id PK
        text    department_name
        integer hospital_id
        text    hospital_name "repeated on every row (not normalised)"
    }
    providers {
        integer provider_id PK
        text    full_name
        integer specialty_id "intended -> specialties"
        integer department_id "CURRENT dept only; no history kept"
        text    npi
        boolean active
        date    hired_at
    }
    patients {
        integer patient_id PK
        text    first_name
        text    last_name
        date    date_of_birth "24 future / 70 pre-1900 (F-10)"
        text    sex "free text; 9 spellings (looks-wrong-is-fine)"
        text    city
        text    region
        date    registered_at
    }
    encounters {
        integer encounter_id PK
        integer patient_id "intended -> patients"
        integer provider_id "intended -> providers"
        integer department_id "intended -> departments; NULL pre-upgrade"
        text    visit_type "outpatient | emergency | inpatient"
        date    admission_date
        date    discharge_date "NULL where never closed; 180 < admission (F-04)"
        text    admission_source
        text    discharge_disposition
        integer specialty_id "denormalised copy; disagrees w/ provider 1397x (F-01)"
    }
    diagnoses {
        integer diagnosis_id PK
        integer encounter_id "intended -> encounters"
        text    icd10_code "hand-entered in >1 system"
        text    icd10_description
        boolean is_primary ">1 primary on 1515 encounters (F-09)"
        date    diagnosed_at
    }
    procedures {
        integer procedure_id PK
        integer encounter_id "intended -> encounters"
        text    cpt_code
        text    cpt_description
        date    performed_at
        integer provider_id "intended -> providers"
    }
    billing {
        integer billing_id PK
        integer encounter_id "intended -> encounters"
        numeric charge_amount "141 negative (F-06)"
        text    payer_type
        date    billed_at
        numeric paid_amount "577 > charge (F-08)"
        text    payment_status
    }
```

## How to read it (for a non-DBA)

- **`||..o{`** means "one optional-to-many": one patient *can* have many encounters — but the
  dotted line signals the link is **not enforced**, so a child can point at a missing parent.
- **`PK`** marks the primary key — the only thing the database guarantees is unique.
- Each table is an island. To answer any of the four leadership questions you must stitch several
  islands together at query time, with no indexes to help — that stitching is the slowness.

## Why this shape hurts the reporting work (ties to the diagnosis)

| Weakness in the source | Finding | Consequence for the four questions |
|---|---|---|
| `encounters.specialty_id` is a hand-copied value | F-01 | Q1 and Q4 group by an unreliable key (1,397 disagreements) |
| No FK on `billing.encounter_id` | F-03 | 311 bills ($636k) silently dropped by Q4's join |
| No FK on `encounters.patient_id` / `provider_id` | F-07 | 95 + 240 orphaned encounters |
| `providers.department_id` holds **current** dept only | SCD (ADR to come) | "where did this provider work in March?" is unanswerable from the source |
| No indexes beyond PKs | measurement report | every question is a full scan; Q3 cannot finish |

This is the "before" picture. The target design (next file) fixes each of these by construction:
enforced keys, a trusted derived specialty, a bill-grain fact that keeps orphans visible, and a
Type-2 history for provider department.
