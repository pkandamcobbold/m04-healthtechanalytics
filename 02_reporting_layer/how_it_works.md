# How the reporting layer works

*Written for a smart non-DBA — Dr. Mensah's team, and whoever maintains this after me.
No prior database theory assumed. Where a term matters, it's explained in plain words the
first time.*

---

## The one-sentence version

We built a **second, read-only copy of the data, reshaped for answering questions** — living in
its own area (`reporting`) on the same PostgreSQL server, completely separate from the clinical
system that runs patient care. The four leadership questions now read **pre-calculated summaries**
instead of grinding through hundreds of thousands of raw records, so they answer in **under a
millisecond** instead of minutes (or never).

Nothing we built can slow bedside care, because **we never changed the clinical system** — we only
read from it to build our copy.

---

## Why the old way was slow (the problem we fixed)

The clinical system is brilliant at *recording* care — one visit, one bill, one diagnosis at a
time. But every leadership question needs the *opposite*: sweeping across **all** the records and
summarising them. Asking the clinical system to do that is like asking a filing cabinet to tell you
the monthly totals — it has to pull and read every folder, every time. That's why reports dragged
the system down, and why the DBA had to block analysts during business hours.

The worst case was the **readmission question**. Measuring "was this patient back within 30 days?"
meant, for every discharged visit, re-scanning every other visit to look for a follow-up. With half
a million visits that's hundreds of billions of comparisons — it **never finished** in our tests.

---

## The idea: separate "recording" from "reporting"

Think of it as two different buildings:

- **The clinical system** is the *working pharmacy* — fast at handling one prescription at a time,
  never to be disturbed.
- **The reporting layer** is a *quiet back office* that receives a copy of the day's records each
  night and arranges them for fast summarising.

Analysts work only in the back office. The pharmacy is never interrupted.

---

## What's in the reporting layer

The data is reshaped into a small number of purpose-built tables (this is called a **star schema**
— a central "events" table surrounded by "lookup" tables):

- **One central events table, `fact_encounter`** — **one row = one patient visit (encounter).**
  This is the anchor: everything connects to it. We chose the *visit* as the unit because it's the
  finest thing the four questions need (the readmission question needs individual visits with their
  own dates). You can always add visits up into monthly totals; you can't pull a monthly total back
  apart into visits.
- **A billing events table, `fact_billing`** — one row per bill. Kept separate because a visit can
  have several bills.
- **Diagnosis and procedure tables, and a "pairs" table** (`bridge_dx_proc`) that links which
  diagnoses and procedures happened together — this answers the "what conditions and treatments go
  together" question.
- **Lookup tables** ("dimensions") for the descriptive details: patient, provider, specialty,
  department, calendar date, diagnosis code, procedure code.

## How each question is answered now

We pre-calculate each answer into a small **summary table** (a "materialized view" — a saved
*answer*, refreshed on a schedule). The question then just reads that small table.

| Question | Reads | Why it's instant |
|---|---|---|
| **How busy is each specialty, by month?** | `mart_specialty_month` (931 rows) | The half-million visits were summarised once; the question reads 931 rows. |
| **What conditions & treatments go together?** | `mart_dx_proc_combos` (555 rows) | The diagnosis/procedure pairing was worked out once at build time. |
| **Which specialties keep readmitting?** | `mart_readmission_by_specialty` (13 rows) | Each visit was *flagged* "readmitted within 30 days?" once, when the data was loaded — so the impossible scan never happens at question time. |
| **Where does the money come from?** | `mart_revenue_specialty_month` (312 rows) | Revenue was totalled by specialty and month once, up front. |

**The key trick:** these summaries stay the same size no matter how much the hospital grows. Same
specialties, same months. So **the reports stay instant even as the data triples** — we tested that.
Only the nightly refresh takes slightly longer.

## The provider-history requirement, in plain words

Compliance asked: *a report about March must show where a provider worked in March — not where they
work today.* The clinical system only stores each provider's **current** department, so it can't do
this.

Our fix keeps a **dated history** of each provider's department and specialty (the technical name is
"slowly changing dimension, type 2"). Instead of overwriting a provider's department when it
changes, we **add a new dated row**: "Dr. X, Cardiology, from Jan 2024 to Jun 2024," then "Dr. X,
ICU, from Jun 2024 onward." A report then looks up the row whose dates cover the month in question.

**Honest limit:** we can only keep this history reliably **from now on**. The source never recorded
past changes, so we cannot invent them. (The full recoverability answer is in ADR-004.)

## How the fixes from the diagnosis are built in

The reporting layer isn't just faster — it's also *cleaner*, because each data problem we found is
corrected as the data is copied in:

- **Duplicate bills** are flagged and excluded, so revenue isn't double-counted.
- **Bills with no matching visit** are kept under an "Unknown" label instead of silently vanishing
  — so the money stays visible and auditable.
- **The same patient entered twice** is merged to one identity, so "distinct patients" is honest and
  readmissions aren't missed.
- **Specialty** is taken from the provider record (reliable) rather than the hand-typed copy on each
  visit (which disagreed with itself 1,397 times).

Every one of these traces back to a specific finding in `data_findings.md`.

## Keeping it readable (so it's not a black box)

We deliberately avoided the thing that sank the previous contract — logic buried in code only one
person understands. Instead:

- The whole design is a **diagram** (the ERD) you can point at.
- An analyst queries plain-language **views** (e.g. `v_encounter`) and the small summary tables —
  they never have to understand the internal "surrogate keys" or the dated-history lookups.
- Every design decision is written down as a short **decision record** (ADR).

## The refresh schedule (how it stays current)

The summaries are **saved answers**, so they're only as fresh as the last refresh. The routine
`reporting.refresh_marts()` rebuilds all four, and is meant to run **nightly, right after the day's
clinical extract lands** (e.g. 02:00). It uses a "concurrent" refresh, which means **analysts are
never blocked** while it runs. Timing: about 3 seconds at today's size, ~5 seconds at triple the
data.

So the data an analyst sees is "as of last night" — which is exactly right for monthly leadership
reporting, and avoids ever touching the live clinical system during the day.

## What to be careful about (honesty)

- **The numbers are "as of last night,"** not live. Correct for leadership reporting; not for
  real-time clinical use.
- **The readmission rate uses a broad definition** (any visit within 30 days, including planned
  follow-ups), which makes it run high and look similar across specialties. A stricter clinical
  definition would change the numbers — this is a choice to confirm with clinical staff, not a
  calculation error.
- **Provider history is reliable going forward only** — see ADR-004.
