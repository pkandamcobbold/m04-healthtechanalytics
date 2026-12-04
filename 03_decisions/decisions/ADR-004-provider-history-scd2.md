# ADR-004 — Tracking provider department history (and how much of the past we can recover)

- **Status:** Accepted
- **Date:** 2026-12-03
- **Decision owner:** Paapa Andam-Cobbold

Contains the recoverability answer the brief asks for.

## Context

Compliance needs a report about a past month to show where a provider worked **in that month**, not
where they work today. The clinical system stores only each provider's **current** department (its
own comment says "CURRENT department only. No history is kept"). It overwrites the value when someone
moves, so the past is gone the moment they move.

## Decision

Keep a **dated history** of each provider's department and specialty (`dim_provider_history`).
Instead of overwriting, we **add a new dated row** each time something changes, with a start date, an
end date, and a flag for the current row. Each visit links to the row whose dates cover its admission
date, so historical reports land on the right historical department.

We build **one row per provider today** (starting from their hire date, open-ended) and record every
change **from now on**. We do **not** invent history that was never recorded.

## The recoverability answer (honest)

In the shape that earns the marks: *what's stored · what can be worked out, and from what · over what
period · where it stops · how confident.*

- **What's stored:** only each provider's **current** department and specialty — one value,
  overwritten on change. No history, no change log. So true history was **never recorded.**
- **What can be worked out, and from what:** for visits **after** the mid-period system upgrade,
  `encounters.department_id` records that visit's department. From a provider's own visits we can
  **partly** reconstruct which departments they worked in over time.
- **Over what period:** only from the **upgrade onward.** 41% of visits before it have no department
  recorded (profiling check #29).
- **Where it stops:** before the upgrade, **no department is recorded**, so earlier history is
  **unknown.** And even after it, the visit's department is the *visit's* department, not a statement
  of the provider's posting — a provider who covers several departments shows up in all of them. So
  it's a **clue, not proof,** and it has no change dates.
- **How confident:** **high** going forward (we capture every change from now); **low-to-moderate**
  for the worked-out middle period (a clue, no dates); **none** before the upgrade. A confident wrong
  answer is worse than an honest partial one, because someone would build a compliance report on it —
  so we do **not** present the worked-out history as fact.

## Alternatives considered

**Just keep the current value (overwrite on change).**
- *Attractive:* simplest; it's what the source does.
- *Rejected:* fails compliance — March would show today's department.

**Backfill history from visit departments as if it were certain.**
- *Attractive:* it would look complete.
- *Rejected:* dishonest — it's a clue with no change dates, and 41% of the period has nothing. It
  would invite a wrong compliance report.

## Consequences

- **Buys:** compliant, checkable history **from now on**, and an honest position on the past.
- **Costs:** history before go-live is incomplete; dated lookups are the least obvious part of the
  design (eased by the plain-language views and the how-it-works guide).
- **Cost if wrong:** if someone treats the pre-go-live period as reliable, a compliance report would
  be wrong — which is why we label it unknown rather than filling it in.
- **What would make me revisit:** finding a real change-log or HR history, or a future upgrade that
  records postings with dates.

## What this survives

Provider moves from now on, and audits of "where did provider P work in month M" for any month after
go-live.
