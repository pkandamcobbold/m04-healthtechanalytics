# Performance: tried, dropped, kept

Every speed idea considered, including the two the client's own team argued for. The
point of this page is that the chosen design was **chosen**, not defaulted into.

## The budget we were measured against

The brief asks for answers "inside the latency budget" but never names a number. So we
set one, from the brief's own test — *"fast enough to pull up mid-meeting"*:

> **≤ 2 seconds per question at production scale, ≤ 5 seconds at three times it.**

Committed **before** the layer was built, so it could not be quietly adjusted to
whatever the result turned out to be.

## Dropped — the two the team wanted

### 1. Add indexes to the clinical database

**The idea:** the questions are slow because nothing is indexed. Add indexes.

**Why it's attractive:** it is the smallest possible change, needs no new design, and
would genuinely speed up some of the questions.

**Why we rejected it:**

- It is the **forbidden action**. Leadership approved this work *on condition* the
  clinical database is never touched.
- Indexes make reads faster and **writes slower**. The clinical system's job is writing —
  recording care, one transaction at a time, at the bedside. Adding write cost is adding
  cost exactly where it is most dangerous.
- That write load is what was dragging the system down and forced the DBA to block
  analysts in the first place. Indexing it would push harder on the thing that was
  already breaking.
- It wouldn't even fix Q3. The readmission query's problem is **how it is written** —
  re-reading the whole table once per discharged visit. An index trims each pass; it does
  not remove 554,752 of them.

**Verdict: rejected on patient safety, not performance.** See
[ADR-005](../../03_decisions/decisions/ADR-005-precomputation.md).

### 2. Move everything to MongoDB

**The idea:** the relational model is the problem; a document store would be faster.

**Why we rejected it:** fully argued in the
[NoSQL memo](../../03_decisions/nosql_memo.md). In short — the four questions are
aggregations across *all* records, grouped and totalled, which is the workload
relational databases are strongest at. The data is highly relational: visits join to
patients, providers, diagnoses, procedures and bills. A document store would either
duplicate all of that or do the joins in application code. And the brief's first
constraint is **PostgreSQL only, no new products this year**.

The memo is honest that *some* workloads would suit a document store, and says which —
rejecting a technology without conceding its strengths is not a professional answer.

**Verdict: rejected on fit and on the stated constraint.**

### 3. A bigger server / more memory

**The idea:** Q1 spills its sort to disk. Give it more memory.

**Why we rejected it:** it hides the problem rather than fixing it. The sort spills
because it is sorting 554,752 rows that **do not need to be sorted at all** once the
monthly totals are worked out ahead of time. More memory would buy a reprieve until
next year's 20% growth spent it. The right fix was to remove the sort.

## Kept

### Pre-computed answers, refreshed on a schedule

The four questions are served by small **materialized views** — saved answers — rebuilt
on a nightly schedule. Correctness lives in the detailed tables; speed lives in the
saved answers, which are disposable and rebuildable.

| Saved answer | Rows | Serves |
|---|---|---|
| `mart_specialty_month` | 931 | Q1 busyness |
| `mart_dx_proc_combos` | 555 | Q2 combinations |
| `mart_readmission_by_specialty` | 13 | Q3 readmissions |
| `mart_revenue_specialty_month` | 312 | Q4 revenue |

**Why this is the scalability argument.** Those row counts depend on the number of
specialties, months, visit types and code pairs — **not on the number of visits.**
Three times the visits in the same two years, the same 931 / 555 / 13 / 312 rows. So:

| | Production scale | 3× |
|---|---|---|
| Q1 | 0.43 ms | 0.72 ms |
| Q2 | 0.19 ms | 0.30 ms |
| Q3 | 0.05 ms | 0.05 ms |
| Q4 | 0.19 ms | 0.15 ms |

**Query speed is independent of visit volume.** It is bounded, not unlimited: each new
month of history adds at most 39 rows to Q1 and 13 to Q4, so a year of growth takes Q1
from 931 to roughly 1,400 rows. At 20% more visits a year, the reports stay
sub-millisecond for as far ahead as this design needs to look.

### Refreshing without blocking anyone

`REFRESH MATERIALIZED VIEW CONCURRENTLY` — slower than a plain refresh, but it does not
lock readers out. An analyst running a report at 02:00 is not interrupted. It needs a
unique index on each saved answer, which is why those exist.

### Indexes — on *our* tables only

Every join and filter key in the reporting layer is indexed. That is allowed and
sensible: this layer is written once a night and read constantly, the exact opposite of
the clinical system's profile.

### The window-function rewrite

Q3's `LEAD()` pass, described in [record 01](01_q3_readmissions.md). The single largest
win in the project — from "never finishes" to 0.05 ms — and it came from changing the
**approach**, not the hardware.

## Where the cost actually went

The work did not disappear. It moved:

| | Before | After |
|---|---|---|
| Paid | on every query, by whoever is waiting | once a night, on a schedule |
| Cost | up to minutes, or never finishing | **2.83 s** at production scale, **5.00 s** at 3× |
| Who waits | the person in the meeting | nobody |

Note the refresh grows **sub-linearly**: three times the data costs about 1.8× the
refresh time, not 3×.

That trade — a few seconds of scheduled refresh in exchange for sub-millisecond reports
— is the honest headline, and it is the one to quote to Dr. Mensah. Saying "the reports
are instant" without saying "because something runs for three seconds each night" would
be the black box she already cancelled a contract over.

## What we deliberately did not build

Over-engineering costs credibility too:

- **No snapshot fact tables.** None of the four questions need them.
- **No Type-2 history on patients.** Patient attributes don't drive any of the four
  questions; `master_patient_key` is enough to resolve duplicates.
- **No payer dimension.** Payer isn't in any of the four questions — kept as a plain
  column on the bill.
- **No second star schema.** The course's own guidance applies: a check that tells her
  the update failed is worth more than another star schema. That is why the improvement
  is a [freshness monitor](07_freshness_monitor.md).

Atomic where the questions reach, and stop there.
