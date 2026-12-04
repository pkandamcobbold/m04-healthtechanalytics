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

The 3× figure is the important one. The saved answer has one row per specialty, so its
size depends on how many specialties there are, not on how many visits. Three times the
visits, still 13 rows. **The report does not get slower as visit volume grows.** It only
grows if the hospital adds a specialty — one more row each time.

## How we know it's right

- **For ordinary visits, the two queries find the same readmissions.** Looking at a
  patient's *next* visit is enough: it is the earliest one that could count, so if it
  isn't within 30 days of discharge, no later one is either.
- **They differ on purpose in two places.** The layer counts a patient saved under two
  IDs as one person (F-05), so it can find readmissions the as-is query misses. And a
  visit discharged before it was admitted (F-04) can never count as a readmission.
- **One case is not yet measured.** If a patient's next visit record starts *inside* the
  current stay — an overlapping record — the layer sees that visit, finds it is not after
  discharge, and stops. A genuine return visit a week later would then be missed, where the
  as-is query would catch it. So the layer can only ever *under*-count here, never invent
  a readmission. The profiling pass did not measure overlapping visits; the read-only
  query in the measurement report's caveats gives an upper bound on how many are affected.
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
