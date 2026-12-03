# NoSQL memo — should any of this live in a document or key-value store?

**Audience:** the HealthTech team weighing a move to MongoDB, and Dr. Mensah, who asked for a
professional view on **both** alternatives (indexing the clinical DB, and going NoSQL).
**Bottom line:** keep the reporting layer **relational on PostgreSQL**. A document or key-value
store is strong at problems we don't have and weak at the problem we do have. One narrow future use
case could justify a document store, and it's named below.

## What NoSQL stores are actually good at

- **Document stores (e.g. MongoDB):** storing self-contained documents whose shape varies, written
  and read mostly **one whole document at a time by key**, at very high write volume, spread across
  many servers. Great for product catalogues, user profiles, event payloads, content.
- **Key-value stores (e.g. Redis):** fast lookups of a value by an exact key — caching, sessions,
  leaderboards, rate limiters.

Their common strength is **schema flexibility and key-based retrieval**. Their common weakness is
**combining data across many records** — joins and multi-entity aggregation are awkward, slow, or
must be hand-rolled, and most don't enforce integrity between documents.

## What our workload actually is

Every one of the four questions is a **cross-entity aggregation**: count encounters *joined* to
specialties and dates; pair diagnoses *with* procedures; link discharges *to* later admissions for
the same patient; total billing *through* encounters to specialty and month. And the diagnosis found
the system's real disease is **broken integrity** — orphan bills, duplicate patients, mismatched
specialties — the very things foreign keys and constraints exist to prevent.

So our workload is: **joins + aggregation + enforced integrity.** That is the textbook definition of
what a **relational** database does best, and close to the textbook definition of what a document
store does **worst**. Rebuilding our four questions in MongoDB would mean hand-writing aggregation
pipelines to imitate joins the relational engine does natively, and giving up the constraints that
catch the data problems we were hired to fix.

## Could *any* workload here suit NoSQL? (Honest yes, with limits)

- **Raw-extract landing zone (document store): plausible, but not needed.** Each night's extract
  could land as one JSON document per encounter (the visit with its diagnoses, procedures and bills
  nested inside). That's a tidy staging format. But we still have to **flatten it into the
  relational layer** to answer anything, so it adds a hop without removing work. Our flat-file +
  `\copy` load already does the job.
- **Caching the dashboard (key-value store): not worth it.** Redis could cache the four mart
  results. But the marts already return in **sub-millisecond** — a cache would add a moving part and
  a staleness question to save microseconds we don't need to save.
- **A real-time per-patient API (document store): the one genuine fit — but a different project.**
  If HealthTech later builds a clinician-facing app that fetches *one patient's whole record by id*,
  a document store keyed by patient could serve that read pattern very well. That is a
  **single-document-by-key** workload — NoSQL's sweet spot — and has nothing to do with leadership
  reporting. If it arises, adopt a document store **for that read path only**, not for analytics.

## Why the rest stays relational

1. **Integrity is the whole point.** The faults we found (orphans F-03/F-07, duplicates F-02/F-05)
   are what foreign keys, unique constraints and checks prevent. A schemaless store would let them
   multiply silently — the opposite of what the engagement needs.
2. **The questions are joins and aggregations.** PostgreSQL does these natively and, via the star
   schema + marts, in sub-millisecond at triple the data. A document store would make us re-implement
   joins by hand and lose the optimiser.
3. **One product, one skill set.** A second database is another system to run, secure, back up,
   monitor, and staff — and keep in sync with the first. That's real operational cost for no
   analytical gain. (It also runs against the hard rule: no new products this year.)

## The other alternative, briefly: don't index the clinical DB either

For completeness — the team's other idea was to add indexes to the clinical database and keep
querying it live. We reject that too, and the reasoning is in **ADR-005**: it's the forbidden action;
indexes add **write-overhead to the live clinical system** (the load that endangered bedside care);
and indexes alone don't fix Q3's O(n²) algorithm or give us the cleaned, deduped, history-aware data.

## Recommendation

**Keep the reporting layer relational on PostgreSQL.** It fits the workload (joins, aggregation,
integrity), meets the budget with room to spare, and adds no new product, skill set, or sync burden.
Reconsider a **document store only** if and when a real-time, per-patient, fetch-by-id application is
built — and then only for that specific read path, never for the analytics.
