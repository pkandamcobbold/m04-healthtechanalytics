# ADR-003 — Pairing diagnoses with procedures (Q2)

- **Status:** Accepted
- **Date:** 2026-12-03
- **Decision owner:** Paapa Andam-Cobbold

## Context

Q2 asks: *what conditions and treatments go together?* On a single visit there can be **many
diagnoses** and **many procedures**. "Which diagnosis goes with which procedure" is a **many-to-many**
link — neither side owns the other, so we can't just put a reference on one of them.

If we don't handle this on purpose, every run of Q2 has to re-pair diagnoses with procedures across
hundreds of thousands of rows from scratch.

## Decision

Add a **pairs table** (`bridge_dx_proc`): one row per **(visit, diagnosis, procedure)** that occurred
together, with a count. It's built **once at load** by pairing each visit's diagnoses with its
procedures. Q2 then reads a small summary of this table instead of re-pairing every time.

"Go together" means **on the same visit.** If a visit has 3 diagnoses and 2 procedures, that's 6
pairs for that visit.

**The counting rule, stated exactly**, because it decides what the Q2 number means:

- The bridge holds **one row per distinct (visit, diagnosis code, procedure code)**. A code entered
  twice on the same visit does not create a second row.
- That row's `pair_count` is the number of diagnosis lines × procedure lines behind it. A diagnosis
  code entered twice on a visit with one procedure gives `pair_count` = 2.
- The Q2 summary **adds up `pair_count`**. So it counts **line-level co-occurrences**: a code entered
  twice on one visit counts twice for that visit.

That is a choice, and it has an alternative. Counting **visits** instead — "on how many visits did
this pair occur?" — means counting bridge rows rather than adding `pair_count`, and a repeated code
can then never count twice. The two agree wherever no code is repeated within a visit. How much they
differ is measurable with one read-only query: the number of bridge rows with `pair_count > 1`. If
that is material, counting visits is the safer headline for Dr. Mensah, because it is the one a
clinician would assume.

## Alternatives considered

**Pair diagnoses and procedures at query time.**
- *Attractive:* no extra table.
- *Rejected:* it redoes the ~940k-row pairing on every run. The pairs table does it once.

**One combined table with repeating diagnosis/procedure columns.**
- *Rejected:* a visit's varying number of diagnoses and procedures doesn't fit fixed columns — it
  breaks the design and becomes unqueryable.

**Only store the final network-wide counts (skip the per-visit detail).**
- *Attractive:* smallest.
- *Rejected:* it throws away the ability to later ask "which pairs, for *this* specialty or month."
  Keeping the per-visit detail preserves that; the network-wide total is just a summary on top.

## Consequences

- **Buys:** Q2 is a fast read of a small summary, and we can later slice pairs by specialty or month
  without rebuilding.
- **Costs:** one extra table and its share of the refresh.
- **Cost if wrong:** if "go together" should mean "within one episode of care" across several linked
  visits, the per-visit grain is too narrow and under-counts cross-visit pairs.
- **What would make me revisit:** a request for episode-level or across-visit pairing.

## What this survives

Data growth (the summary stays small) and new diagnosis/procedure codes without a schema change.
