# ADR-003 — Handling the diagnosis ↔ procedure many-to-many (Q2)

**Status:** Accepted (2026-12-03).

## Context

Q2 asks: *what conditions and treatments go together?* On a single encounter there can be **many
diagnoses** and **many procedures**. "Which diagnosis goes with which procedure" is therefore a
**many-to-many** relationship — the classic case a star schema can't express by putting a foreign
key on one side, because neither side owns the other.

If we don't model this deliberately, every run of Q2 has to re-pair diagnoses with procedures across
hundreds of thousands of rows — a cross-join computed from scratch each time.

## Decision

Introduce a **bridge table, `bridge_dx_proc`**, at grain **one row per (encounter, diagnosis code,
procedure code) co-occurrence**, carrying `pair_count`. It is built **once at load** by pairing each
encounter's diagnoses with its procedures. Q2 then aggregates the bridge (summed into the
`mart_dx_proc_combos` summary) instead of re-joining the raw line tables.

"Go together" is defined as **appearing on the same encounter**. If a visit has 3 diagnoses and 2
procedures, that is 6 diagnosis–procedure pairs for that visit.

## Alternatives considered

**Join the diagnosis and procedure tables at query time.**
- *How it would work:* `diagnoses JOIN procedures ON encounter_id`, grouped, every time Q2 runs.
- *Why attractive:* no extra table to build or maintain.
- *Why rejected:* it recomputes the ~940k-row pairing on every run — the expensive work is paid
  repeatedly instead of once. The bridge moves that cost to load time.

**One combined fact with repeating diagnosis/procedure columns.**
- *Why attractive:* "one table."
- *Why rejected:* a visit's variable number of diagnoses and procedures doesn't fit fixed columns;
  it breaks the grain and produces an unqueryable mess.

**Pre-compute only the final network-wide pair counts (skip the encounter grain).**
- *Why attractive:* smallest possible footprint.
- *Why rejected:* it throws away the ability to later slice "which pairs, for *this* specialty or
  month." Keeping the bridge at encounter grain preserves that; the small network-wide summary is
  then just a view on top.

## Consequences

- **Buys:** Q2 is a fast read of a tiny summary; and because the bridge keeps the encounter, we can
  later answer "common pairs *within Cardiology*" without re-engineering.
- **Costs:** one extra table and its share of the refresh.
- **Cost if I'm wrong:** if "go together" should mean co-occurrence **within an episode of care**
  (across several linked visits) rather than within a single encounter, the bridge grain is too
  narrow and would under-count cross-visit pairings.
- **What would make me revisit:** a request for episode-level or temporal co-occurrence (e.g.,
  "diagnoses that lead to a procedure on a later visit").

## What this survives

Growth in data volume (the summary stays small), and new diagnosis/procedure codes without a schema
change.
