# Fix record 01: The readmission rate

**Related decisions:** [ADR-005 — what we worked out ahead of time](../../03_decisions/decisions/ADR-005-precomputation.md) ·
[ADR-001 — what one row of the central table means](../../03_decisions/decisions/ADR-001-fact-grain.md)

## The problem

"Which specialties keep readmitting patients?" A readmission means a patient was
discharged and came back within 30 days. A penalty starts next financial year, and
nobody could work the number out in under an hour.

This is the question the whole project exists for.

## Before

The honest way to write it against the clinical system: for every discharged visit,
go and look for a later visit by the same patient.

```sql
EXISTS (
    SELECT 1 FROM encounters e2
    WHERE e2.patient_id    = e.patient_id
      AND e2.encounter_id <> e.encounter_id
      AND e2.admission_date >  e.discharge_date
      AND e2.admission_date <= e.discharge_date + INTERVAL '30 days'
)
```

That reads correctly. It just doesn't finish.

| What happened | Number |
|---|---|
| Visits to check | 554,752 |
| Visits re-read for **each** one | 554,752 |
| Database's own estimate of the work | **~20.5 billion row comparisons** |
| How much worse than Q2 | about **40,000×** |
| Result | **stopped at 120 seconds — never completed** |

The reason is simple: there is **no index** on the clinical system beyond the primary
keys. So to answer "did this patient come back?", the database has no shortcut — it
reads the whole visits table again. Once per discharged visit. And the plan runs that
work twice.

At 3× the data it is strictly worse, so we didn't run it.

> **This is the single number that explains the project.** It is why the database team
> had to lock analysts out during the day.

## What we changed

Stopped asking the question at report time. **Work the answer out once, when the data
loads**, using a window function — one pass over the visits, in patient-and-date order,
looking at each patient's *next* visit:

```sql
LEAD(admission_date) OVER (PARTITION BY patient_key ORDER BY admission_date)
```

One pass instead of 554,752 passes. The result is stored on each visit as a plain
true/false column, `readmitted_30d`, plus `days_to_next_admission`.

The report then becomes a counting job over a **13-row saved answer**
(`mart_readmission_by_specialty`), refreshed on the nightly schedule.

## After

| Measure | Before | After |
|---|---|---|
| Warm median at production scale | **> 120 s, did not finish** | **0.05 ms** |
| At 3× the data | worse | **0.05 ms** — unchanged |
| Rows the report reads | 554,752, repeatedly | 13 |

The 3× figure is the important one. The saved answer has one row per specialty, and
the hospital does not grow new specialties as it grows, so **the report does not get
slower as the data grows.**

## How we know it's right

- The two queries are **mathematically the same**. Admission dates per patient only ever
  move forward, so "is there *any* later visit within 30 days" and "is the *next* visit
  within 30 days" give the same answer. The window version can't miss one.
- The layer's answer is checked against the same specialties and counts of discharged
  visits as the as-is query produced on the sample.
- **An honest caveat, not a defect:** the rate comes out around 22–26% and similar for
  every specialty. That is the *definition*, not a bug — it counts any return visit
  within 30 days. The three holes in that definition (planned follow-ups, transfers,
  returns into a different specialty) are written up in the measurement report and put
  in front of Dr. Mensah in the memo.

## How to reproduce

The "after":

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -f 02_reporting_layer/layer_queries.sql
```

The "before" — expect it not to finish:

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -c "\timing on" -f 01_diagnosis/baseline_queries.sql
```

## Evidence

[`evidence/as_is/q3_scaled1x_plan.txt`](../../evidence/as_is/q3_scaled1x_plan.txt) (the cost estimate) ·
[`evidence/as_is/q3_scaled1x_timeout.txt`](../../evidence/as_is/q3_scaled1x_timeout.txt) (the run that didn't finish) ·
[`evidence/reporting_layer/layer_scaled1x.txt`](../../evidence/reporting_layer/layer_scaled1x.txt) ·
[`evidence/reporting_layer/layer_scaled3x.txt`](../../evidence/reporting_layer/layer_scaled3x.txt)
