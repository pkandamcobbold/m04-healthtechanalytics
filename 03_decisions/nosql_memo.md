# NoSQL memo — should any of this live in a document or key-value store?

**For:** the HealthTech team weighing a move to MongoDB, and Dr. Mensah, who asked for a professional
view on **both** alternatives (adding indexes to the clinical database, and going NoSQL).
**Bottom line:** keep the reporting layer **relational**. A document or key-value store is good at
problems we don't have and weak at the problem we do have. One narrow future use could justify a
document store, and it's named below.

## What NoSQL stores are good at

- **Document stores (e.g. MongoDB):** storing self-contained documents whose shape varies, written
  and read mostly **one whole document at a time by its key**, at very high volume across many
  servers. Great for product catalogues, user profiles, event data.
- **Key-value stores (e.g. Redis):** very fast lookups of a value by its exact key — caching,
  sessions, counters.

Their shared strength is **flexible shape and lookup-by-key**. Their shared weakness is **combining
data across many records** — joining and totalling across records is awkward or slow, and most don't
enforce links between records.

## What our work actually needs

Every one of the four questions **combines several kinds of record**: count visits *joined to*
specialties and dates; pair diagnoses *with* procedures; link discharges *to* later admissions for
the same patient; total bills *through* visits to specialty and month. And the problem we were hired
to fix is **broken links** — orphan bills, duplicate patients, mismatched specialties.

So our work is: **joining + totalling + enforcing links.** That is exactly what a **relational**
database does best, and close to what a document store does **worst**. Rebuilding the four questions
in MongoDB would mean hand-writing steps to imitate joins the relational engine does for free, and
giving up the rules that catch the very data problems we found.

## Could any part suit NoSQL? (Honest yes, with limits)

- **A landing spot for the nightly extract (document store): possible, not needed.** Each visit could
  arrive as one document with its diagnoses, procedures and bills nested inside. Tidy — but we'd still
  have to flatten it to answer anything, so it adds a step without removing work. Our simple file load
  already does the job.
- **Caching the dashboard (key-value store): not worth it.** The reports already return in under a
  millisecond; a cache would add a moving part to save time we don't need to save.
- **A real-time, per-patient app (document store): the one genuine fit — but a different project.** If
  HealthTech later builds an app that fetches *one patient's whole record by ID*, a document store
  keyed by patient would serve that well. That's a single-record-by-key job — NoSQL's strength — and
  has nothing to do with leadership reporting.

## Why the rest stays relational

1. **Enforcing links is the whole point.** The problems we found (orphans, duplicates) are exactly
   what relational rules prevent. A flexible store would let them pile up silently.
2. **The questions are joins and totals.** A relational database does these natively and, with our
   design, in under a millisecond even at triple the data.
3. **One system, one skill set.** A second database is another thing to run, secure, back up, staff,
   and keep in sync — real cost for no gain. (It also breaks the rule of no new products this year.)

## The other idea, briefly: don't add indexes to the clinical database either

For completeness — the team's other suggestion was to speed up the clinical database directly and
keep querying it. We reject that too (full reasoning in ADR-005): it's the forbidden action; it adds
load to the **live** clinical system (the load that endangered patient care); and it still wouldn't
fix the readmission question's blow-up, or give us the cleaned, de-duplicated, history-aware data.

## Recommendation

**Keep the reporting layer relational.** It fits the work (joins, totals, enforced links), meets the
speed target with room to spare, and adds no new product or skill to support. Revisit a document
store **only** if a real-time, per-patient, fetch-by-ID app is built later — and then only for that
one job, never for the reporting.
