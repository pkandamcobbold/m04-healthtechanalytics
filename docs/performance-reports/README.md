# Fix records: before → what changed → after

One file per thing that was fixed or built. Each follows the same pattern:
*measure first, change one thing, measure again, keep every pair of numbers*.

**The problem · Before (numbers and what the database actually did) · What we
changed · After (numbers) · How we know it's right · How to reproduce ·
Evidence.**

The ADRs in [`03_decisions/decisions/`](../../03_decisions/decisions/) explain *why* each
approach was chosen over the alternatives. These records show *what happened*, with the numbers.

## If you're presenting this

A running order that works in about 15 minutes. It opens with the finding that makes people
lean in, not with the architecture.

| # | Record | Minutes | The one thing to land |
|---|---|---|---|
| 1 | [Revenue](04_q4_revenue.md) | 2 | "This report answered in half a second, so nobody questioned it. It was overstating revenue by $872,820.60 and silently dropping $636,177.56." Fast and wrong is worse than slow. |
| 2 | [Readmission rate](01_q3_readmissions.md) | 3 | The number the penalty depends on **could not be produced at all** — 554,752 visits re-read once per discharged visit, stopped at 120 seconds. Now 0.05 ms. |
| 3 | [Data fixes](06_data_fixes.md) | 3 | Ten problems, each costed as a number. Three change a figure leadership acts on. **And three things that looked wrong and weren't** — say this part out loud. |
| 4 | [Provider history](05_provider_history.md) | 3 | The compliance ask, and the honest recoverability answer: reliable from now on, partly inferable back to the system upgrade, unknown before it. |
| 5 | [Performance: tried, dropped, kept](performance.md) | 3 | Why not index the clinical database, why not MongoDB — and what was deliberately *not* built. |
| 6 | [Freshness monitor](07_freshness_monitor.md) | 1 | A problem the new design *created*, found and fixed before anyone asked. |

[Record 02](02_q1_busyness.md) and [record 03](03_q2_combinations.md) are there if someone asks
about the other two questions — they're the quieter wins. Worth mentioning only that Q2 and Q4
were already fine: an honest diagnosis says what's healthy, not just what's broken.

**Three answers to have ready:**

- *"Did you change the answer to make it fast?"* — Not the method. For ordinary visits the fast
  version finds exactly the same readmissions, because a patient's next visit is the earliest one
  that could count. It differs on purpose where the data was wrong — duplicate patients merged,
  impossible discharge dates excluded — and record 01 names the one case still to be measured.
- *"Why not just add indexes?"* — `performance.md`. It's the forbidden action, it adds write cost
  to the system that was endangering bedside care, and it wouldn't fix the readmission query
  anyway: an index trims each pass, it doesn't remove 554,752 of them.
- *"So what does this cost?"* — A few seconds of scheduled refresh each night (2.83 s, 5.00 s at
  3× the data) and one person who understands the design. Nothing new to buy.

**Don't claim the reports are instant without saying why.** "Instant because something runs for
three seconds each night" is the trustworthy version — and this client cancelled a contract over
a black box.

## The records

| # | Record | Before | After |
|---|---|---|---|
| 01 | [Readmission rate](01_q3_readmissions.md) | never finished — stopped at 120 s; ~20.5 billion row comparisons | 0.05 ms, from a 13-row saved answer |
| 02 | [Specialty busyness](02_q1_busyness.md) | 2.07 s, sorting 554k visits on disk | 0.43 ms, no sort at all |
| 03 | [Diagnosis + procedure pairs](03_q2_combinations.md) | 1.66 s, the pairing redone on every run | 0.19 ms, paired once at load |
| 04 | [Revenue](04_q4_revenue.md) | 0.56 s, and the figure was wrong twice over: +$872,820.60 counted twice, −$636,177.56 dropped | 0.19 ms, and both errors corrected |
| 05 | [Provider department history](05_provider_history.md) | impossible — the system stored only today's department | answerable for any month, from now on |
| 06 | [Data fixes](06_data_fixes.md) | 10 real problems found, 3 changing numbers leadership acts on | each one corrected or flagged as the data loads |
| 07 | [Freshness monitor](07_freshness_monitor.md) | a failed overnight update was invisible | one line: `OK` or `ALERT`, before an analyst sees a stale number |
| — | [Performance: tried, dropped, kept](performance.md) | every speed idea considered, including the two the client's team argued for | what was kept: pre-computed answers refreshed on a schedule |

All raw output is in [`evidence/`](../../evidence/). Timings come from an ordinary
laptop and vary a little from day to day (see the caveats in
[`04_writeup/measurement_report.md`](../../04_writeup/measurement_report.md)); the amount of
work each query does doesn't.

## The one-line summary

Four questions, measured at production scale and again at three times it:

| Question | Before | After | Still fine at 3× data? |
|---|---|---|---|
| Q1 busyness | 2.07 s | 0.43 ms | yes — 0.72 ms |
| Q2 combinations | 1.66 s | 0.19 ms | yes — 0.30 ms |
| Q3 readmissions | **did not finish** | 0.05 ms | yes — 0.05 ms |
| Q4 revenue | 0.56 s | 0.19 ms | yes — 0.15 ms |

The saved answers grow with the calendar (a few dozen rows a month), not with the number
of visits. The work didn't vanish. It moved to a scheduled refresh that runs in **2.83 s**
(5.00 s at 3× the data) and never blocks anyone.
