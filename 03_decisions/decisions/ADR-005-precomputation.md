# ADR-005 — What we worked out ahead of time (and why not just speed up the clinical database)

- **Status:** Accepted
- **Date:** 2026-12-03
- **Decision owner:** Paapa Andam-Cobbold

## Context

The agreed speed target is **≤ 2 seconds per question at normal scale, ≤ 5 seconds at 3×.** The
"before" measurements show the raw system misses it: busyness is borderline (2.07 s) and the
readmission question **never finished in 120 seconds** because of how it's computed (it re-checks
every visit for every visit). We have to hit the target **without touching the clinical system** —
that load is what put patient care at risk.

## Decision

Work the answers out ahead of time, in two layers — **correctness in the base tables, speed in the
saved answers:**

1. **A readmission flag on each visit** (`readmitted_30d`), worked out **once at load** in a single
   pass over each patient's visits. This turns the readmission question from "re-check every visit"
   into a simple count.
2. **Four saved-answer tables (marts)** — one per question — rebuilt on a schedule. Each question
   reads a small summary instead of scanning the base tables.

## Alternatives considered

**Add indexes to the clinical database and keep querying it live.**
- *Attractive:* no second copy; always live.
- *Rejected:* three reasons. (1) It's the **forbidden action** — we must never change the clinical
  system. (2) Indexes **slow down every save** on the live clinical system — the exact load that
  endangered patient care, so it makes the original problem worse. (3) Even ignoring those, indexes
  **don't fix the readmission blow-up**, and give us none of the cleaned, de-duplicated,
  history-aware data. Not enough, and unsafe.

**Index the reporting base tables and query them live (no saved answers).**
- *Attractive:* always fresh; one fewer layer.
- *Rejected:* still scans hundreds of thousands of rows per question — busyness stays borderline and
  the readmission computation stays heavy. The saved answers make query time **independent of data
  size** (proven: unchanged from 1× to 3×).

**Pre-total everything into one big summary and drop the base tables.**
- *Rejected:* throws away detail and any question not yet asked — the same brittleness we rejected in
  ADR-001.

## Consequences

- **Buys:** every question answers in **under a millisecond** at both scales, with the clinical system
  untouched.
- **Costs:** answers are **as of the last update** (not live), and an update runs nightly (~3 s at
  1×, ~5 s at 3×, without blocking anyone).
- **Cost if wrong:** if leadership needs **live** figures, a nightly saved answer is the wrong tool.
- **What would make me revisit:** a need for near-live reporting (then: update the saved answers more
  often, or incrementally) — a bigger build we didn't take on, because monthly leadership reporting
  doesn't need it.

## What this survives

20%/year growth and the 3× test (query time stays flat; only the update lengthens), and new questions
(add a saved-answer table without disturbing the others).
