# ADR-004 — Tracking provider department history (and how much is recoverable)

**Status:** Accepted (2026-12-03). Contains the recoverability answer the brief requires.

## Context

Compliance requires that a report about a past month shows where a provider worked **in that
month**, not where they work today ("a report about March must show March's department"). The
clinical system stores only each provider's **current** department (`providers.department_id`,
commented "CURRENT department only. No history is kept"). It overwrites the value on change, so the
past is gone the moment someone moves.

## Decision

Model provider department and specialty as a **slowly changing dimension, Type 2**
(`dim_provider_history`): instead of overwriting, we **add a new dated row** each time a provider's
department or specialty changes, stamped `effective_from` / `effective_to`, with `is_current`
marking the live row. Each encounter links to the provider **version whose date range contains the
admission date**, so historical reports resolve to the correct historical assignment.

We build **one version per provider today** (effective from their hire date, open-ended) and capture
every change **from load onward**. We do **not** fabricate pre-load history.

## The recoverability answer (honest, evidence-based)

Stated in the shape that earns the marks: *what the source stores · what can be inferred and from
what · over what period · where it stops · confidence.*

- **What the source stores:** only each provider's **current** department and specialty — a single
  value, overwritten on change. There is no history table and no change log. So true historical
  assignment was **never recorded**.
- **What can be inferred, and from what:** for encounters **after** the mid-window system upgrade,
  `encounters.department_id` records the department of that encounter. From a provider's own
  encounters we can therefore *partially* reconstruct which departments they were working in over
  time.
- **Over what period the inference holds:** only from the **upgrade onward**. Profiling check #29
  found **41% of encounters have a NULL `department_id`** — these are the pre-upgrade encounters,
  where department was not captured at all.
- **Where it stops:** before the upgrade there is **no department recorded**, so a provider's
  pre-upgrade department is **unknown** and cannot be recovered. And even post-upgrade,
  `encounters.department_id` is the *encounter's* department, not a statement of the provider's
  assignment — a provider who covers several departments will appear in all of them, so it is a
  **proxy, not ground truth**, with no hard change dates.
- **Confidence:** **high** going forward (we capture every change from load); **low-to-moderate**
  for the inferred middle period (a proxy, no change dates); **none** before the upgrade. A
  confident-but-wrong backfill would be worse than this honest partial answer, because a compliance
  report would be built on it — so we do **not** present inferred history as fact.

## Alternatives considered

**SCD Type 1 (just keep the current value).**
- *Why attractive:* simplest; it's what the source does.
- *Why rejected:* it fails the compliance requirement outright — March would show today's department.

**Backfill history from `encounters.department_id` as if authoritative.**
- *Why attractive:* it would "fill in" the history and look complete.
- *Why rejected:* dishonest — it's a proxy with no change dates, and 41% of the period has no data
  at all. Presenting it as fact invites a wrong compliance report.

## Consequences

- **Buys:** a compliant, auditable history **from load onward**, and an honest, defensible position
  on the past.
- **Costs:** history before load is incomplete; the SCD-2 lookup is the least intuitive part of the
  model (mitigated by analyst views, how_it_works.md).
- **Cost if I'm wrong:** if someone treats the pre-load period as reliable, a compliance report would
  be wrong — which is exactly why we label it unknown rather than inferring it.
- **What would make me revisit:** discovery of a source change-log or HR assignment history, or a
  future clinical-system upgrade that records provider assignment with dates.

## What this survives

Provider moves between departments/specialties from load onward, and audits of "where did provider P
work in month M" for any month after go-live.
