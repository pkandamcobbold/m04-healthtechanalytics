# Fix record 04: Where the money comes from

**Related decisions:** [ADR-001 — the fact grain](../../03_decisions/decisions/ADR-001-fact-grain.md) ·
[ADR-002 — which specialty a bill belongs to](../../03_decisions/decisions/ADR-002-specialty-source.md)

## The problem

Revenue by specialty by month, from billing.

This one was **fast and wrong** — the most dangerous combination, because nobody
questions a report that returns quickly.

## Before

**0.56 seconds.** Comfortably inside the budget. It totals bills down to 288 rows, so
there is nothing large to sort. At 3× the data it grew only to 1.23 s, because the
answer stays small — only the scanning grows, and that splits across CPUs.

So the speed was never the problem. **The number was.** Two faults pushed revenue in
opposite directions:

| Fault | Effect on the revenue figure | Size |
|---|---|---|
| **Duplicate bills** — 420 bills are exact copies: same visit, same amount, same payer | **Overstates** revenue | **+$872,820.60** |
| **Orphan bills** — 311 bills point at a visit that doesn't exist, so any join to visits silently drops them | **Understates** revenue | **−$636,177.56** |

They do **not** cancel out. They land on different specialties and different months, so
some specialties were overstated and others understated at the same time. Of a
$265,274,207.01 total, the orphans alone are 0.24%.

And the specialty each bill was credited to came from the visit's hand-copied specialty,
which disagrees with the provider's on about 1% of visits (finding F-01) — so some money
was landing under the wrong specialty entirely.

> This is the one to open a presentation with. The report was fast, so nobody looked. A
> wrong number delivered quickly is worse than a slow one, because it gets believed.

## What we changed

1. **Duplicates flagged, not deleted.** Each bill carries `is_duplicate`. The saved
   answer counts each real bill once. We flag rather than delete so the original is
   still auditable — nobody has to take our word for it.
2. **Orphan bills kept and labelled.** Instead of vanishing in a join, a bill with no
   matching visit is attached to a visible "unknown visit" placeholder. The $636k stays
   on the report, under a heading that says what it is. Money should never silently
   disappear from a revenue report.
3. **Specialty taken from the provider**, not the hand-copied field.
4. The result is a **312-row** saved answer, `mart_revenue_specialty_month`.

## After

| Measure | Before | After |
|---|---|---|
| Warm median, production scale | 0.56 s | **0.19 ms** |
| At 3× the data | 1.23 s | **0.15 ms** |
| Double-counted revenue | +$872,820.60 | corrected |
| Silently dropped revenue | −$636,177.56 | kept and labelled |
| Money on the wrong specialty | ~1% of bills | corrected |

## How we know it's right

- Total billed reconciles with the source: the layer's total, plus the flagged
  duplicates, equals what the raw table holds. Nothing is lost, nothing invented.
- The orphan total is checked by an anti-join that counts true orphans separately from
  bills with no visit reference at all — a missing reference is not the same as a broken
  one.
- **What we could not confirm:** whether the duplicates are data-entry errors or
  legitimate re-bills. We flagged them and said so, rather than guessing. Only the
  billing team can settle it.

## How to reproduce

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -f 02_reporting_layer/layer_queries.sql
```

The two faults, counted directly:

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -f 01_diagnosis/profiling/integrity_checks.sql
```

## Evidence

[`evidence/as_is/q4_scaled1x.txt`](../../evidence/as_is/q4_scaled1x.txt) ·
[`q4_scaled3x.txt`](../../evidence/as_is/q4_scaled3x.txt) ·
[`evidence/profiling/size_32_dup_bills.txt`](../../evidence/profiling/size_32_dup_bills.txt) ·
[`size_76_orphan_bills.txt`](../../evidence/profiling/size_76_orphan_bills.txt) ·
[`evidence/reporting_layer/layer_scaled1x.txt`](../../evidence/reporting_layer/layer_scaled1x.txt)
