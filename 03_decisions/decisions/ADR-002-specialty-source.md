# ADR-002 — Which specialty a visit belongs to

- **Status:** Accepted
- **Date:** 2026-12-03
- **Decision owner:** Paapa Andam-Cobbold

## Context

Two questions group by specialty: busyness (Q1) and revenue (Q4). But the data gives specialty in two
places that disagree:

- **On the visit** (`encounters.specialty_id`) — a value hand-copied by the front end. It disagrees
  with the provider's own specialty on **1,397 visits** (~1%), and has no enforced link.
- **On the provider** (`providers.specialty_id`) — the specialty of the person who gave the care.
  This one is clean.

We need **one** trustworthy specialty per visit, because Q1 and Q4 are all about putting volume and
money under the right specialty.

## Decision

**Take the visit's specialty from the provider**, not from the hand-copied field. Visits whose
provider can't be found get an **Unknown** specialty rather than a guess.

## Alternatives considered

**Keep the visit's own copied specialty.**
- *Attractive:* it may be the service line the visit was booked under, and needs no work.
- *Rejected:* it disagrees with itself 1,397 times and has no enforced link — exactly the kind of
  untrustworthy field Dr. Mensah doesn't want. We can't defend a headline number built on a field we
  know is wrong ~1% of the time with no way to tell which rows.

**Pick the "more likely correct" of the two per visit.**
- *Attractive:* could be most accurate.
- *Rejected:* there's no third source to judge against — we'd be inventing a tiebreaker with no truth
  to check it. Over-engineering for a 1% disagreement.

**Keep both and let the analyst choose.**
- *Rejected:* brings back the black-box problem ("which one is *the* specialty?") and guarantees two
  analysts get two different answers.

## Consequences

- **Buys:** one defensible specialty per visit; fixes F-01.
- **Costs:** the ~240 (×scale) visits with no findable provider sit under "Unknown" — visible, but
  not attributed.
- **Cost if wrong:** if "specialty" is meant to be the **service line the visit was booked under**
  (e.g. a cardiologist doing a one-off consult in the ICU should count under the ICU), then taking it
  from the provider mis-assigns those cover visits. We have no reliable source for service line, so we
  used the reliable one and flagged this.
- **What would make me revisit:** the business confirming "specialty = booked service line" *and* a
  trustworthy source for it appearing.

## What this survives

Provider specialty changes over time (handled by ADR-004), and new specialties without a schema
change.
