# ADR-005 — What we pre-computed (and why not just index the clinical DB)

**Status:** Accepted (2026-12-03).

## Context

The committed latency budget is **≤ 2 s per question at default scale, ≤ 5 s at 3×**. The as-is
measurements showed the raw schema misses it: Q1 is borderline (2.07 s), and Q3 (readmissions)
**did not finish in 120 s** because its correlated self-join is O(n²). We must get inside budget
**without touching the clinical system** (hard rule 2 — that load is what endangered bedside care).

## Decision

Pre-compute in two layers, keeping **correctness in the atomic facts and speed in derived copies**:

1. **A readmission flag on `fact_encounter`** (`readmitted_30d`, plus `days_to_next_admission`),
   computed **once at load** with a single window-function pass over each patient's visits. This
   collapses Q3 from "re-scan every visit for every visit" to a simple `count(... FILTER ...)`.
2. **Four materialized marts** — saved *answers* for Q1–Q4 — refreshed on a schedule. Each question
   reads a small summary (≤ 931 rows) instead of scanning the facts.

## Alternatives considered

**Add indexes to the clinical database and keep querying it live.**
- *How it would work:* index `encounters(patient_id, admission_date)` etc. and run the four
  questions against `clinical`.
- *Why attractive:* no second copy; always live; less to build.
- *Why rejected:* three reasons. (1) It is the **forbidden action** — we must never modify the
  clinical system. (2) Indexes add **write-overhead to every insert** on the live clinical system —
  the exact load that was endangering patient care, so it makes the original problem worse. (3) Even
  setting those aside, **indexes alone don't fix Q3's algorithm** (the O(n²) self-join), and give us
  none of the cleaned/deduped data, the SCD-2 history, or the derived specialty. Insufficient *and*
  unsafe.

**Index the reporting facts and query them live (no marts).**
- *Why attractive:* always fresh; one fewer layer.
- *Why rejected:* still scans and sorts hundreds of thousands of rows per question — Q1 stays
  borderline and the readmission self-join stays expensive. The marts make query time **independent
  of data volume** (proven: unchanged from 1× to 3×), which live querying can't.

**Pre-compute everything into one big summary and drop the atomic facts.**
- *Why attractive:* smallest, fastest.
- *Why rejected:* throws away drill-down and any question not yet asked — the exact brittleness we
  rejected in ADR-001.

## Consequences

- **Buys:** every question answers in **sub-millisecond** at both scales, thousands of times inside
  budget, with the clinical system untouched.
- **Costs:** the answers are **as-of-last-refresh** (stale between refreshes), and a scheduled
  refresh runs nightly (~3 s at 1×, ~5 s at 3×, concurrent so no one is blocked).
- **Cost if I'm wrong:** if leadership needs **real-time** figures, a nightly mart is the wrong tool
  and would mislead.
- **What would make me revisit:** a requirement for near-real-time reporting (then: incremental
  refresh, or triggers maintaining the marts, or a streaming approach) — a bigger build we did not
  take on because monthly leadership reporting doesn't need it.

## What this survives

20%/year growth and the 3× test (query time flat; only refresh lengthens), and new questions (add a
mart without disturbing the others).
