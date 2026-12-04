# ADR-001 — What one row of the central table means

- **Status:** Accepted
- **Date:** 2026-12-02
- **Decision owner:** Paapa Andam-Cobbold

Agreed before any tables were created — the grain gate.

## Context

The reporting layer must answer four questions fast: busyness by specialty and month;
diagnosis-and-procedure combinations; 30-day readmission rate by specialty; revenue by specialty and
month. Before building anything, we have to decide **what one row of the central table stands for** —
the "grain." Everything else is built on it, so changing it later means rewriting the tables, the
load, and the reports.

## Decision

**The central table is `fact_encounter`, and one row = one patient visit (encounter).**

This is the **smallest real event** the questions need — not a pre-totalled summary. Summaries (like
specialty-by-month) are built *on top* as saved answers, never baked into the base.

Because two questions need finer detail than a visit, the design is a small **set of linked tables**,
not one big table:

| Table | One row = | Used for |
|---|---|---|
| `fact_encounter` | one visit | busyness, readmissions |
| `fact_billing` | one bill | revenue |
| `fact_diagnosis`, `fact_procedure` | one diagnosis / one procedure | the dx-procedure pairs |

## Alternatives considered

**Pre-totalled base (one row per specialty-month).**
- *Attractive:* tiny and fast.
- *Rejected:* the readmission question needs individual visits with their own dates, so it becomes
  impossible — and you can never break a total back into its parts.

**One big table (bills folded into the visit row).**
- *Attractive:* one table, simple.
- *Rejected:* a visit has many bills, and 311 bills have no visit at all (finding F-03) — folding
  revenue into the visit row makes that money vanish. A separate bills table with an "Unknown" row
  keeps it visible.

## Consequences

- **Buys:** answers all four questions from one solid base; supports questions not yet asked (by
  provider, by length of stay); keeps speed (summaries) separate from correctness (the base tables).
- **Costs:** more than one table; summaries must be built and refreshed on top.
- **Cost if wrong:** if the true unit is finer than a visit (e.g. a single visit that spans two
  departments), then visit-level department/specialty is a simplification and some totals are
  approximate.
- **What would make me revisit:** evidence that one visit spans more than one department/specialty,
  or a new question needing a finer event.

## What this survives

20%/year growth and the 3× test (the base grows steadily; the summaries stay small), and new
specialty/time breakdowns without a schema change.

## Assumption to confirm

A visit is treated as one event at one specialty/department. If visits span departments, that's a
simplification — and it links to the provider-history work in ADR-004.
