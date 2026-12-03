# Memo to Dr. Efua Mensah

**From:** Paapa Andam-Cobbold
**Date:** 2026-12-03
**Subject:** The new reporting system — what changed, what it costs, and what to watch

---

Your four leadership reports now answer in **under a second each**. Before this work the
readmission report **never finished** — we stopped it after two minutes. That report is the reason
the database team had to lock analysts out during the day. That problem is gone.

We did it **without touching the clinical system** that runs patient care. The reports read a
separate copy that updates overnight, so nothing we built can slow the system your clinicians use
at the bedside.

## What I found in your data

Most of your data is fine. But your **revenue figure was wrong in two ways at once**:

- About **$870,000 of bills were counted twice.**
- About **$640,000 of bills were missing from reports**, because they weren't linked to a visit.

Both are fixed. We also found the **same patient saved under more than one record** — which
inflates patient counts and hides readmissions — and a **specialty label on each visit that
disagreed with the provider's own about 1% of the time.** The full list, ordered by how much each
affects your numbers, is in the findings report.

## What I built, against what you asked for

| You asked for | Done? | Where to check |
|---|---|---|
| Reports fast enough to open in a meeting | Yes — all four under one second | measurement report |
| Still fast as the hospital grows | Yes — tested at **three times** today's data; still under a second | measurement report |
| Never put the clinical system at risk | Yes — we only read from it; we never changed it | design notes |
| Track where each provider worked over time | Built in — reliable from now on (see caveat) | provider-history decision note |
| Something your team can understand, not a black box | Yes — a diagram, a plain-English guide, and views analysts read directly | the "how it works" guide |

**What it costs you:** an update that runs for a **few seconds each night**, and **one person who
understands the design.** We kept it readable on purpose — a diagram and plain documents, not code
only one contractor can read. There is **nothing new to buy.**

## What I recommend

1. **Make this the home for reporting**, and let analysts work in it during the day.
2. **Agree the readmission definition with your clinical team** before anyone acts on that number.
   It is the one figure a penalty depends on.
3. **Keep the overnight health check we built.** It warns your team if the nightly update fails —
   *before* someone shows a stale number in a meeting.

## What I could not be sure about

- **The readmission rate looks high (about 23%) and nearly identical across specialties.** It counts
  *any* return visit within 30 days. Three things it does not separate: **planned follow-ups**, so a
  scheduled review counts as a readmission; **transfers**, where a patient moved between units looks
  like a discharge and a new visit; and **returns into a different specialty**, which are counted
  against the specialty that discharged them rather than the one that treated them. All three push
  the number up. It is correct for that definition, but the definition is broad — and narrowing it
  is a **clinical decision, not a technical one.**
- **Provider work-history is reliable only from now on.** Your current system stored only each
  provider's *present* department, so the past was never recorded. We can partly estimate it back to
  a system upgrade partway through, and not at all before that — so I would **not** build a
  compliance report on the older history. Full answer in the decision notes.
- **A few billing oddities** — negative charges, and payments larger than the charge — look like
  adjustments rather than mistakes, but only your billing team can confirm. We flagged them
  instead of guessing.
