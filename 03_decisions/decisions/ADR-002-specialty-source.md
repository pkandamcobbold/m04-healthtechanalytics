# ADR-002 — Which specialty an encounter belongs to

**Status:** Accepted (2026-12-03).

## Context

Two of the four questions group by specialty: Q1 (busyness by specialty) and Q4 (revenue by
specialty). But the source offers specialty in two places that disagree:

- `encounters.specialty_id` — a denormalised value hand-copied onto each encounter by the front
  end. Profiling check #90 found it disagrees with the provider's own specialty on **1,397
  encounters** (~1% at sample scale), and it has no foreign key, so some values are unenforced.
- `providers.specialty_id` — the specialty recorded on the provider who delivered the care. This
  one resolves cleanly (orphan rate 0 in profiling check #78).

We need **one** specialty per encounter that analysts and leadership can trust, because the whole
point of Q1/Q4 is to attribute volume and money to the right specialty.

## Decision

**`fact_encounter.specialty_key` is derived from the provider's record** (via the provider's
history version valid at the encounter, ADR-004), **not** from the hand-copied
`encounters.specialty_id`. Encounters whose provider cannot be resolved (orphan provider, F-07)
get the **Unknown** specialty member rather than a guessed value.

## Alternatives considered

**Keep the encounter's own `specialty_id`.**
- *How it would work:* group directly by `encounters.specialty_id`, as the as-is queries did.
- *Why attractive:* it is arguably the "service line the visit was booked under," which may be what
  leadership means by specialty; and it needs no derivation.
- *Why rejected:* it is self-inconsistent (1,397 disagreements), unenforced, and exactly the
  "unreadable, untrustworthy" kind of field Dr. Mensah distrusts. We cannot defend a headline number
  built on a field we've shown to be wrong ~1% of the time with no way to tell which rows.

**Reconcile per row (pick the "most likely correct" of the two).**
- *Why attractive:* could be the most accurate.
- *Why rejected:* there is no third source to reconcile against — we'd be inventing a tiebreak rule
  with no ground truth. Over-engineering for a 1% disagreement.

**Store both and let the analyst choose.**
- *Why attractive:* maximum flexibility.
- *Why rejected:* it reintroduces the black-box problem — "which specialty is *the* specialty?" —
  and guarantees two analysts produce two different busyness numbers. One trusted value is the goal.

## Consequences

- **Buys:** a single, defensible specialty per encounter; fixes F-01; Q1 and Q4 attribute to a
  source that is internally consistent.
- **Costs:** the ~240 (×scale) orphan-provider encounters land under "Unknown" rather than a
  specialty — visible, not hidden, but not attributed.
- **Cost if I'm wrong:** if leadership's "specialty" means the **clinical service line of the
  visit** (e.g., a cardiologist doing a one-off consult in the ICU should count under the ICU's
  service line, not Cardiology), then deriving from the provider mis-attributes those cross-cover
  cases. We have no reliable source for service-line, so we chose the reliable proxy and flagged it.
- **What would make me revisit:** the business confirming "specialty = booked service line" **and** a
  trustworthy source for it appearing (e.g., the clinical system adding an enforced service-line
  field).

## What this survives

Provider specialty changes over time (handled by ADR-004's dated history), and new specialties
without a schema change.
