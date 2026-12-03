# Memo to Dr. Efua Mensah

**From:** Paapa Andam-Cobbold
**Date:** 2026-12-03
**About:** The new reporting system — what changed, what it costs, and what to watch

---

Your four leadership reports now run in **under a second each**. Before this work, the
readmission report **never finished** — we stopped it after two minutes, and on the full data it
would run for hours. That slow report is the reason the database team had to lock analysts out
during the day. That problem is now gone.

We did this **without touching the clinical system** that runs patient care. The reports read from
a separate copy that updates overnight. So nothing we built can slow down the system your clinicians
use at the bedside. That was the biggest risk in the old way of working, and we removed it.

## What I found in your data

Most of your data is fine. But your **revenue figure was wrong in two ways at the same time**:

- About **$870,000 of bills were being counted twice.**
- About **$640,000 of bills were missing from reports** because they weren't linked to a visit.

We fixed both — the double entries are removed, and the missing bills are now kept and labelled.
We also found the **same patient saved under more than one record** (which inflates patient counts
and hides some readmissions), and a **specialty label on each visit that disagreed with the
provider's own specialty about 1% of the time.** The full list, ordered by how much each one
affects your numbers, is in the findings report.

## What I built, against what you asked for

| You asked for | Done? | Where to check |
|---|---|---|
| Reports fast enough to open in a meeting | Yes — all four under one second | measurement report |
| Still fast as the hospital grows | Yes — tested at **three times** today's data; still under a second | measurement report |
| Never put the clinical system at risk | Yes — we only read from it; we never changed it | design notes |
| Track where each provider worked over time | Built in — reliable from now on (see caveat) | provider-history decision note |
| Something your team can understand, not a black box | Yes — a diagram, a plain-English guide, and simple views your analysts read directly | the "how it works" guide |
| Honesty about what can't be proven | Yes — see below | this memo |

**What it costs you:** an update that runs in a **few seconds each night**, and **one person who
understands the design.** We kept the design readable on purpose — a picture and plain documents,
not code only one contractor can read. There is **nothing new to buy**; it runs on the system you
already have.

## What I recommend

1. **Use this as the home for reporting**, and let analysts work in it during the day — the clinical
   system is no longer in the way.
2. **Agree the readmission definition with your clinical team** before anyone acts on that number.
   It is the one figure a penalty depends on (see below).
3. **Keep the overnight health check we built.** It warns your team if the nightly update ever
   fails — *before* someone shows a stale number in a meeting.

## What I could not be sure about

- **The readmission rate looks high (about 23%) and nearly the same for every specialty.** That's
  because it currently counts *any* return visit within 30 days, including planned follow-ups. The
  number is correct for that definition, but the definition is broad. A stricter, clinical
  definition would give lower and more useful numbers. **This is a clinical decision, not a
  technical one.**
- **Provider work-history is reliable only from now on.** Your current system stored only each
  provider's *present* department, so the true past was never recorded. We can partly estimate it
  back to a system upgrade partway through, and not at all before that — so I would **not** build a
  compliance report on the older history. The detailed version of this answer is in the decision
  notes.
- **A few billing oddities** (charges entered as negative numbers, and payments larger than the
  charge) look like adjustments rather than mistakes, but only your billing team can confirm what
  they mean. We flagged them instead of guessing.
