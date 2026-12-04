# Fix record 02: How busy is each specialty, month by month

**Related decisions:** [ADR-001 — what one row of the central table means](../../03_decisions/decisions/ADR-001-fact-grain.md) ·
[ADR-002 — which specialty a visit belongs to](../../03_decisions/decisions/ADR-002-specialty-source.md)

## The problem

Visit counts and **distinct patients**, split by outpatient / inpatient / emergency,
per month, per specialty. Wanted instantly, mid-meeting.

## Before

**2.07 seconds** at production scale — just inside the 2-second budget, but the runs
ranged from 1.7 s to 2.2 s, so it crossed the line regularly.

Where the time went:

| Step | Time |
|---|---|
| Reading all 554,752 visits | ~44 ms — fast |
| **Sorting them to count distinct patients** | **almost all of the rest** |

The sort was too big for the memory the database had, so it **spilled to disk**. That
is the whole problem. Adding memory would have hidden it, not fixed it — and at 3× the
data it would spill again.

At 3× it took 3.12 s. It only stayed inside the 5-second budget because the database
split the work across 2 CPUs. That is a fragile reason to pass.

> A borderline pass is worth reporting as borderline. Calling 2.07 s "meets the budget"
> and moving on would have been the comfortable answer, not the true one.

## What we changed

Two things:

1. **Count once, at load time.** The monthly totals are worked out when data loads and
   stored as a saved answer, `mart_specialty_month` — **931 rows**. The report reads
   those 931 rows instead of sorting 554,752.
2. **Fixed the specialty while we were at it.** The old query grouped by the specialty
   written on each visit, which disagrees with the provider's own specialty on about 1%
   of visits (finding F-01). The layer takes the specialty from the provider instead, so
   the volumes land on the right specialty. See [record 06](06_data_fixes.md).

Also worth saying plainly: a calendar table (`dim_date`) means the report groups by a
real `month` column, instead of calculating the month from a date on every single row.

## After

| Measure | Before | After |
|---|---|---|
| Warm median, production scale | **2.07 s** (1.7–2.2 s) | **0.43 ms** |
| At 3× the data | 3.12 s | **0.72 ms** |
| Rows read | 554,752 | 931 |
| Budget ≤ 2 s / ≤ 5 s | Borderline | Yes — about 4,800× inside it |

The 931 rows are one per specialty, month and visit type, so they grow with the
**calendar**, not with the number of visits. Three times the visits in the same two
years: still 931 rows. Each new month adds at most 39 (13 specialties × 3 visit types),
so a further year of history takes it to roughly 1,400 rows — still trivially small.

## How we know it's right

- Visit counts reconcile with the source row counts (the reconciliation table in
  [`data_findings.md`](../../04_writeup/data_findings.md)).
- Distinct-patient counts use the merged patient identity, so a patient saved twice is
  counted once — see finding F-05 in [record 06](06_data_fixes.md).
- The specialty totals differ slightly from the as-is answer **on purpose**, and the
  reason is written down: the ~1% of visits whose hand-copied specialty was wrong now
  land on the provider's specialty.

## How to reproduce

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -f 02_reporting_layer/layer_queries.sql
```

## Evidence

[`evidence/as_is/q1_scaled1x.txt`](../../evidence/as_is/q1_scaled1x.txt) ·
[`q1_scaled1x_cold.txt`](../../evidence/as_is/q1_scaled1x_cold.txt) ·
[`q1_scaled3x.txt`](../../evidence/as_is/q1_scaled3x.txt) ·
[`evidence/reporting_layer/layer_scaled1x.txt`](../../evidence/reporting_layer/layer_scaled1x.txt)
