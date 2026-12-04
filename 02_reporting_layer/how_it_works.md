# How the reporting layer works

*Written in plain language for Dr. Mensah's team, and whoever maintains this later. No database
background needed.*

**The nightly workflow, end to end:** ![nightly workflow](erd/workflow_lucid.png)
Editable version: <https://lucid.app/lucidchart/5e00fc08-00cb-45d5-bdbf-b5cc3ff59a0c/view>

---

## In one sentence

We built a **second, read-only copy of the data, reshaped for answering questions** — in its own
area called `reporting`, separate from the clinical system that runs patient care. The four reports
now read **ready-made summaries** instead of grinding through hundreds of thousands of records, so
they answer in **under a second** instead of minutes (or never). We **never changed the clinical
system**, so nothing we built can slow patient care.

## Why the old way was slow

The clinical system is great at *recording* care — one visit, one bill at a time. But every
leadership question needs the opposite: sweeping across **all** the records to total them up. Asking
the clinical system to do that is like asking a filing cabinet for monthly totals — it has to pull
and read every folder, every time. That's why reports dragged the system down and analysts were
locked out during the day.

The worst case was **readmissions**. Checking "was this patient back within 30 days?" meant, for
every discharged visit, re-checking every other visit. With half a million visits that's hundreds of
billions of comparisons — it **never finished** in our tests.

## The idea: separate recording from reporting

Think of two buildings:

- **The clinical system** is the *working pharmacy* — fast at one prescription at a time, never to be
  disturbed.
- **The reporting layer** is a *quiet back office* that gets a copy of the records each night and
  arranges them for fast totalling.

Analysts work only in the back office. The pharmacy is never interrupted.

## What's inside

The data is reshaped into a few purpose-built tables:

- **One central table of visits** (`fact_encounter`) — **one row = one patient visit.** Everything
  connects to it. We chose the visit as the unit because it's the smallest thing the questions need
  (readmissions need individual visits with their own dates). You can always add visits up into
  monthly totals; you can't pull a monthly total back apart into visits.
- **A bills table** (`fact_billing`) — one row per bill (a visit can have several).
- **Diagnosis and procedure tables, and a "pairs" table** that records which diagnoses and procedures
  happened together — this answers "what conditions and treatments go together."
- **Lookup tables** for the labels: patient, provider, specialty, department, date, diagnosis code,
  procedure code.

## How each question is answered now

We work out each answer **once**, into a small summary table, on a schedule. The question then just
reads that small table.

| Question | Reads | Why it's instant |
|---|---|---|
| **How busy is each specialty, by month?** | a 931-row summary | The half-million visits were totalled once. |
| **What conditions & treatments go together?** | a 555-row summary | The pairings were worked out once. |
| **Which specialties keep readmitting?** | a 13-row summary | Each visit was flagged "readmitted within 30 days?" once, at load time — so the impossible re-checking never happens at report time. |
| **Where does the money come from?** | a 312-row summary | Revenue was totalled by specialty and month once. |

**The key point:** these summaries grow with the **calendar**, not with the number of visits. More
patients in the same months changes the numbers inside the summary, not how many rows it has. We
tested that: three times the visits over the same two years left every summary exactly the same
size, so **the reports stayed instant even as the data tripled.** What does add rows is time — each
new month adds about 39 rows to the busyness summary and 13 to the revenue one — and a new specialty
or a new diagnosis code adds a few more. That is still tiny. Only the nightly update takes a little
longer as volume grows.

## Tracking where a provider worked (the compliance ask)

Compliance asked: *a report about March must show where a provider worked in March — not today.* The
clinical system only stores each provider's **current** department, so it can't do this.

Our fix keeps a **dated history** of each provider's department. Instead of overwriting the
department when it changes, we **add a new dated row**: "Dr. X, Cardiology, Jan–Jun 2024," then "Dr.
X, ICU, Jun 2024 onward." A report then picks the row whose dates cover the month in question.

**Honest limit:** we can only keep this reliably **from now on** — the old system never recorded past
changes, so we can't invent them. Full detail is in ADR-004.

## The data problems, fixed as the data comes in

The reporting layer is also **cleaner**, because each problem we found is corrected during the copy:

- **Duplicate bills** are removed, so revenue isn't double-counted.
- **Bills with no visit** are kept under "Unknown" instead of silently vanishing.
- **The same patient saved twice** is merged to one identity.
- **Specialty** comes from the provider (reliable), not the hand-typed copy (which disagreed with
  itself 1,397 times).

Each one traces back to a specific finding in `data_findings.md`.

## Keeping it readable (not a black box)

We deliberately avoided what sank the last contract — logic buried in code only one person
understands. Instead:

- The whole design is a **diagram** you can point at.
- Analysts read plain-language **views** and the small summaries — they never touch the inner
  plumbing.
- Every decision is written down as a short note (an ADR).

## How it stays current

The summaries are **saved answers**, so they're only as fresh as the last update. The routine
`reporting.refresh_marts()` rebuilds all four, meant to run **nightly, just after the day's data
arrives** (e.g. 02:00). It updates without blocking analysts. Timing: about 3 seconds at today's
size, 5 at triple the data.

So analysts see data "as of last night" — exactly right for monthly leadership reporting, and it
never touches the live clinical system during the day.

## What to be careful about

- **The numbers are "as of last night,"** not live. Right for leadership reporting; not for
  real-time clinical use.
- **The readmission rate uses a broad definition** (any visit within 30 days, including planned
  follow-ups), so it runs high and looks similar across specialties. A stricter clinical definition
  would change it — a choice for clinical staff, not a calculation error.
- **Provider history is reliable going forward only** — see ADR-004.
