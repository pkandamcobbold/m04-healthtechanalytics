# Part 3 — Decisions

Every judgement call, named and defended, including the alternatives that were rejected and what
would make each decision worth revisiting.

| Decision | What it settles |
|---|---|
| [ADR-001](decisions/ADR-001-fact-grain.md) | **What one row of the central table means** — the grain everything else is built on. |
| [ADR-002](decisions/ADR-002-specialty-source.md) | Which specialty a visit belongs to, when the two sources in the clinical system disagree 1,397 times. |
| [ADR-003](decisions/ADR-003-dx-proc-bridge.md) | How the diagnosis-to-procedure **many-to-many** is handled. |
| [ADR-004](decisions/ADR-004-provider-history-scd2.md) | How provider department history is tracked — and **honestly, how much of the past is recoverable**. |
| [ADR-005](decisions/ADR-005-precomputation.md) | What was worked out ahead of time, and why the clinical database was not simply indexed instead. |
| [`nosql_memo.md`](nosql_memo.md) | Which workloads, if any, suit a document or key-value store — and why the rest stay relational. |

Each ADR follows the house template: Status / Date / Decision owner, then Context · Decision ·
Alternatives considered · Consequences · What this survives. ADR-001 adds one section the template
does not require, **Assumption to confirm**, because the grain rests on an assumption about the
source data that only the client can verify. It is kept rather than folded away so the open
question stays visible.

**The two alternatives the client's team argued for are both answered here:** adding indexes to the
clinical database (ADR-005) and moving to MongoDB (`nosql_memo.md`).
