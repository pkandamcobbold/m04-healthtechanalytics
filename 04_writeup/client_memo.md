# Memo to Dr. Efua Mensah

**From:** Stanley Boateng · **Re:** The reporting system — what changed, what it cost, what to watch
**Date:** 2026-12-03

---

The four reports your leadership team asks for — how busy each specialty is, what conditions and
treatments go together, which specialties keep readmitting patients, and where the revenue comes
from — **now answer in under a second each.** Before this work, the readmission report **could not
finish at all** (we stopped it after two minutes; on the full data it would run for hours), which is
the real reason the database team had to shut analysts out during the day. That problem is gone.

Just as important: **we never touched the clinical system that runs patient care.** The reports read
from a separate copy that refreshes overnight. Nothing we built can slow down a bedside system —
which was the whole risk the old reports created.

## What I found in your data

The data is sound in most places, but it was quietly distorting your revenue figure in **two
opposite directions at once**: about **$870,000 of bills were counted twice**, while about
**$640,000 of bills were dropping out of reports entirely** because they weren't linked to a visit.
Both are now corrected — double entries are removed, and previously invisible bills are kept and
labelled. We also found the same patient recorded under more than one identity (which both inflates
patient counts and hides some readmissions), and a specialty label on each visit that disagreed with
the provider's own specialty about 1% of the time. The full list, ranked by how much each one moved a
number, is in the findings report.

## What I built, against your success criteria

| You asked for | Status | Evidence |
|---|---|---|
| Reports fast enough to pull up mid-meeting | **Done** — all four under one second | measurement report (before/after, at today's size and triple it) |
| It must still be fast at next year's growth | **Done** — tested at **3× the data**; reports stayed under a second | measurement report |
| Never endanger the clinical system | **Done** — the clinical system is read-only to us and was never changed | design notes |
| Track where a provider worked, historically | **Built in from the start** — reliable from now on (see caveat) | decision note on provider history |
| A design your team can understand, not a black box | **Done** — a diagram, plain-language write-up, and simple views your analysts read directly | the "how it works" write-up |
| Honesty about what can't be verified | **Provided** — below and in the findings | this memo |

**What it costs you:** a refresh that runs in a few seconds each night, and **one person who
understands the design** — which is deliberately a diagram and plain documents, not code only one
contractor can read. There is no new product to buy or license; it runs on the system you already
have.

## What I recommend

1. **Adopt it as the reporting source** and let analysts work from it during business hours — the
   clinical system is no longer in the firing line.
2. **Confirm the readmission definition with your clinical staff** before anyone acts on that number
   (see below) — it's the one figure a penalty rides on.
3. We also built a small **overnight health check** that tells your team if the nightly refresh ever
   fails — *before* an analyst presents a stale number in a meeting. I'd keep it on.

## What I could not stand behind

- **The readmission rate runs high (~23%) and looks similar across every specialty.** That's because
  it currently counts *any* return visit within 30 days, including planned follow-ups. It's correct
  as defined, but the definition is broad — a stricter clinical definition would give lower, more
  meaningful numbers. **This needs a clinical decision, not a technical one.**
- **Provider work-history is reliable only from now on.** Your current system stored only each
  provider's *present* department, so true past history was never recorded. We can partly estimate
  it back to a mid-period system upgrade, and not at all before that — so I would **not** build a
  compliance report on the older history. The detailed, dated version of this answer is in the
  decision notes.
- **A few billing oddities** (charges entered as negatives, payments larger than the charge) look
  like adjustments rather than errors, but only your billing team can confirm their intent — so we
  flagged them rather than guessing.
