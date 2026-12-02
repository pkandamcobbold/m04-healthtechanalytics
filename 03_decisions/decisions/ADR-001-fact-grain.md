# ADR-001 — Grain of the central fact table

**Status:** Locked (2026-12-02). Gate passed before any DDL.
**Expand in Part 3:** full Alternatives section. This file is the locked record the build sits on.

## Context

The reporting layer must answer four questions fast: Q1 busyness (encounters + distinct
patients by visit type / specialty / month), Q2 diagnosis–procedure combinations, Q3 30-day
readmission rate by specialty, Q4 revenue by specialty by month. The grain of the central fact
table — what one row stands for — is decided before any table is created, because the DDL, the
load, and every report are built on it; changing it later means rewriting all three.

## Decision

**The central fact is `fact_encounter`, at grain: one row = one completed patient encounter
(one patient visit).**

This is the **atomic** grain — the finest business event the source records — not a
pre-aggregated level. Summaries (e.g. specialty × month) are built *on top* as materialized
marts, never baked into the base.

Because two questions are finer than the encounter, the model is a small **fact constellation**
sharing conformed dimensions (patient, provider, specialty, date), not one table:

| Fact | Grain (one row =) | Serves |
|---|---|---|
| `fact_encounter` | one encounter | Q1, Q3 |
| `fact_billing` | one bill line | Q4 |
| `fact_diagnosis`, `fact_procedure` | one diagnosis / one procedure line | Q2 (+ dx↔proc bridge) |

## Alternatives considered (summary — expanded in Part 3)

- **Pre-aggregated base (one row per specialty-month).** Attractive: tiny and fast. Rejected:
  Q3 (per-visit 30-day gap) becomes impossible, and you can never drill down from a summary.
- **One big table (billing folded into the encounter row).** Attractive: single table, simple
  joins. Rejected: a visit has many bills, and 311 bills have no encounter at all (finding
  F-03) — folding revenue into the encounter row makes that money vanish silently. A bill-grain
  fact with an "unknown encounter" member keeps it visible.

## Consequences

- **Buys:** answers all four questions from one atomic foundation; supports questions not yet
  asked (by provider, by length-of-stay, etc.); isolates speed (marts) from correctness (facts).
- **Costs:** more than one fact table; summaries must be built and refreshed on top.
- **Cost if I'm wrong:** if the real atomic unit is finer than the encounter (e.g. transfers or
  multi-department stays hidden inside one `encounter_id`), encounter-level specialty/department
  is a simplification and some rollups are approximate.
- **What would make me revisit:** evidence that a single `encounter_id` spans more than one
  department/specialty, or a new question that needs a finer clinical event.

## What this survives

20% yearly growth and the 3× scale test (atomic rows grow linearly; marts stay small), and new
specialty/provider/time rollups without a schema change.

## Assumption to confirm (honesty)

An encounter is treated as one visit at one specialty/department. If transfers or
multi-department stays exist within a single `encounter_id`, that assumption is a simplification
and interacts with the provider-department-history (SCD Type 2) requirement.
