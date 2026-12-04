# Data findings — HealthTech clinical extract

## Summary

The data is **not broken everywhere — only in a few specific places.** Most checks passed: no
missing IDs, no invalid visit types, no bad diagnosis or procedure codes, no duplicate provider
numbers, no lost diagnoses or procedures. That tells us where *not* to waste effort.

The real problems cluster around **three of the four leadership questions**:

- **Specialty (Q1 busyness, Q4 revenue).** The specialty written on each visit is a hand-copied
  value that disagrees with the provider's real specialty on **1,397 visits (~1%)**. Both Q1 and Q4
  group by that value, so some volume and money land on the wrong specialty.
- **Revenue (Q4).** Two problems push revenue in opposite directions: duplicate bills **overstate**
  it by **$872,820.60**, and orphan bills (bills with no matching visit) **understate** it by
  **$636,177.56**. They don't cancel out, because they hit different specialties and months.
- **Readmissions (Q3).** 180 visits are discharged *before* they were admitted (impossible), and
  ~241 patients appear under more than one ID (which can hide readmissions). Q3 is the question the
  readmission penalty depends on, so small counts carry big risk here.

Each problem below is measured as a **number**, and ranked by **risk** (how much it hurts a leadership
number × how big it is × how sure we are it's real). **Severity** on each heading is that judgement
in one word: **High** = it changes a number leadership acts on today; **Medium** = it distorts a
number or blocks a question, but the size is bounded; **Low** = real, measured, and not worth
fixing before the others. Every check can be re-run from
`01_diagnosis/profiling/integrity_checks.sql`; raw output is in `evidence/profiling/`.

## Reconciliation (row counts)

Counts match the load and scale exactly ×4 at scaled1x — the extract loaded cleanly and the scaler
is faithful.

| Table | Sample | scaled1x (×4) | Factor |
|---|---|---|---|
| encounters | 138,688 | 554,752 | ×4.00 |
| diagnoses | 255,612 | 1,022,448 | ×4.00 |
| billing | 136,612 | 546,448 | ×4.00 |
| patients | 40,520 | 162,080 | ×4.00 |
| providers | 318 | 318 | ×1 (lookup) |

## Where each finding shows up in the reports

Each fault, tied to the saved answer and the column it would distort, and what the layer does about
it. The saved answers are defined in section B of `02_reporting_layer/load_and_refresh.sql`.

| Finding | Report (saved answer) | Column affected | How the layer handles it |
|---|---|---|---|
| F-01 specialty mismatch | Q1 `mart_specialty_month`, Q4 `mart_revenue_specialty_month`, Q3 `mart_readmission_by_specialty` | `specialty_name` (which row a visit or bill lands on) | specialty taken from the provider's dated version, not the copied field |
| F-02 duplicate bills | Q4 `mart_revenue_specialty_month` | `billed_revenue`, `collected_revenue`, `bills` | excluded by `WHERE is_duplicate = false` |
| F-03 orphan bills | Q4 `mart_revenue_specialty_month` | `billed_revenue` under the Unknown specialty | kept, attached to the unknown visit `-1` |
| F-04 discharge before admission | Q3 `mart_readmission_by_specialty` | `readmissions` (never counted); `discharged_encounters` (still counted) | length of stay left empty; readmission flag forced false |
| F-05 split patient identities | Q1 `distinct_patients`; Q3 `readmissions` | `distinct_patients`, `readmissions` | counted by `master_patient_key`, so one person is one patient |
| F-06 negative charges | Q4 `mart_revenue_specialty_month` | `billed_revenue` | included as recorded (−$297,981.30); flagged for the billing team |
| F-07 missing patient / provider | Q1, Q3 | `encounters`, `distinct_patients` under Unknown | attached to the unknown member `-1` |
| F-08 paid more than charged | Q4 `mart_revenue_specialty_month` | `collected_revenue` | included as recorded; flagged with F-06 |
| F-09 several primary diagnoses | none of the four questions | — | recorded only |
| F-10 impossible birth dates | none of the four questions | — | recorded only |

## Findings, worst first

> Counts are from the **sample** (the data as given). "×4" is the same check on scaled1x — proof the
> problem is real and scales, not a fluke.

### F-01: The visit's specialty disagrees with the provider's specialty — Severity: High

- **What's wrong:** Each visit carries a hand-copied specialty. It disagrees with the provider's own
  specialty on **1,397 visits**.
- **How I found it:** Check #90 — join each visit to its provider and compare the two specialties.
- **How big:** 1,397 of 138,688 visits (~1%); 5,588 at scaled1x.
- **Effect:** Hits **two** questions. Q1 (busyness) and Q4 (revenue) both group by this unreliable
  value, so ~1% of volume *and* revenue is counted under the wrong specialty — and it's concentrated,
  so some specialties are off by more than 1%.
- **Fix:** In the reporting layer, take the specialty from the provider instead of the copied field.
- **Still unsure:** if the provider's recorded specialty is itself wrong for some visits, we trade
  one error for another (see ADR-002).

### F-02: Duplicate bills overstate revenue — Severity: High

- **What's wrong:** **420 bills are exact duplicates** — same visit, same amount, same payer, and the
  **same timestamp**. A duplicate down to the second is a double-entry, not a real second bill.
- **How I found it:** Check #32, measured in `evidence/profiling/size_32_dup_bills.txt`.
- **How big:** 420 extra bills worth **$872,820.60**; 1,680 at scaled1x.
- **Effect:** Q4 revenue is **overstated by $872,820.60 (~0.33%)** if you add bills up naively.
- **Fix:** Flag each duplicate on load (`is_duplicate`) and exclude it from the revenue totals,
  so each bill counts once. The rows are kept, not deleted, so the original stays auditable.
- **Still unsure:** very unlikely, but if two identical bills were genuinely issued in the same
  second, we'd slightly undercount.

### F-03: Orphan bills vanish from reports, understating revenue — Severity: High

- **What's wrong:** **311 bills point to a visit that doesn't exist.** Any report that links bills to
  visits (like Q4) silently drops them.
- **How I found it:** Check #76, measured in `evidence/profiling/size_76_orphan_bills.txt`.
- **How big:** 311 bills worth **$636,177.56** — **0.24%** of the $265M total billed; 1,244 at
  scaled1x.
- **Effect:** Q4 revenue is **understated by $636,177.56** — and silently, which is worse than a
  visible error.
- **Fix:** Keep these bills in the reporting layer under an "Unknown" label, so the money stays
  visible.
- **Still unsure:** some may be bills for visits removed or outside the data window — real money, or
  just out of scope. We can size it; we can't confirm the reason from the data alone.

> **Net effect of F-02 and F-03:** +$872,820.60 − $636,177.56 = **+$236,643 overstated overall** —
> but they land on different specialties and months, so they must both be fixed, not cancelled.

### F-04: Visits discharged before they were admitted — Severity: Medium

- **What's wrong:** **180 visits** have a discharge date *earlier* than the admission date.
- **How I found it:** Check #80.
- **How big:** 180 of 138,688 (~0.13%); 720 at scaled1x.
- **Effect:** Q3 uses the discharge date to start the 30-day clock, so these make a nonsense window.
  Small count, but Q3 is the penalty question.
- **Fix:** These visits get no length of stay and can never be counted as a readmission. They
  **do** still count as discharged visits in the readmission rate's denominator, because they have
  a discharge date. With 720 such visits at scaled1x against roughly 550,000 discharged ones, that
  lowers the rate by about 0.03 percentage points — immaterial, but stated.
- **Still unsure:** if the two dates are simply swapped, excluding them loses real visits.

### F-05: The same patient saved under more than one ID — Severity: Medium

- **What's wrong:** **240 groups of patients** share the same name and birth date — 481 records, i.e.
  **241 extra IDs.** 196 groups also share the same sex (likely the same person twice); 25 differ
  (likely coincidence).
- **How I found it:** Check #31, measured in `evidence/profiling/size_31_dup_patients.txt`.
- **How big:** 241 extra IDs of 40,520 patients (~0.59%); 960 groups at scaled1x.
- **Effect:** Two problems. Q1 counts the same person twice (inflated patient counts). And Q3 matches
  readmissions by patient ID, so a patient readmitted under a *second* ID is **missed** — a hidden
  readmission.
- **Fix:** Merge these to one identity for counting and readmission logic.
- **Still unsure:** name+birthdate+sex will miss some real duplicates and wrongly merge some real
  people; the 25 differing-sex groups are the clearest "do not merge."

### F-06: Negative charges that aren't clean refunds — Severity: Medium

- **What's wrong:** **141 bills have a negative charge.** Normally that's a credit — but none of them
  have a matching negative payment, and 125 have a *positive* payment. A credit that received money
  is contradictory, so these look like errors, not tidy refunds.
- **How I found it:** Check #60, examined in `evidence/profiling/size_60_neg_charges.txt`.
- **How big:** 141 bills totalling **−$297,981.30**; 564 at scaled1x.
- **Effect:** Distorts Q4, and causes some of the "paid more than charged" rows (F-08).
- **Fix:** **Kept as recorded.** They are included in `billed_revenue` exactly as the source holds
  them, so they reduce it by $297,981.30 (0.11% of the $265M total). They are not excluded,
  because their meaning is unconfirmed — leaving them out would be a guess too, just in the other
  direction. They are named in the client memo for the billing team to settle.
- **Still unsure:** if they *are* real adjustments, excluding them under-reports true net revenue —
  only the billing team can say.

### F-07: Visits pointing to patients or providers that don't exist — Severity: Medium

- **What's wrong:** **95 visits** point to a missing patient and **240** to a missing provider.
- **How I found it:** Checks #70 and #71.
- **How big:** 95 (~0.07%) and 240 (~0.17%) of visits; 380 and 960 at scaled1x.
- **Effect:** Provider-less visits drop out of provider/specialty totals (and feed F-01).
- **Fix:** Keep them under "Unknown patient / Unknown provider" so totals stay complete.
- **Still unsure:** we keep the totals honest but can't recover who the real person was.

### F-08: Payments larger than the charge — Severity: Low

- **What's wrong:** **577 bills** were paid more than they were charged.
- **How I found it:** Check #81.
- **How big:** 577 of 136,612 (~0.42%); 2,308 at scaled1x.
- **Effect:** Overstates collected revenue in Q4. Some are the F-06 negative-charge rows.
- **Fix:** Review with F-06; a real cause could be several payers on one charge.
- **Still unsure:** without payer-level detail we can't always tell an error from a real multi-payer
  payment.

### F-09: More than one "primary" diagnosis on a visit — Severity: Low

- **What's wrong:** **1,515 visits** have more than one diagnosis marked primary, though there should
  be exactly one.
- **How I found it:** Check #82.
- **How big:** 1,515 of 138,688 (~1.1%); 6,060 at scaled1x.
- **Effect:** **No effect on the four questions as written** (Q2 doesn't use the primary flag). It
  would matter for any future "primary diagnosis" report.
- **Fix:** Note it; add a single-primary rule if a future report needs it.
- **Still unsure:** low risk for this lab.

### F-10: Impossible birth dates — Severity: Low

- **What's wrong:** **24 patients born in the future** and **70 born before 1900** (age over 125).
- **How I found it:** Checks #63 and #64.
- **How big:** 24 and 70 of 40,520 patients; 96 and 280 at scaled1x.
- **Effect:** **None of the four questions use age or birth date**, so no effect on the deliverables.
  Kept as a clear example of an impossible value.
- **Fix:** Flag for correction; no action needed now.

## Looked wrong, but isn't

These look alarming but are **not problems for this lab** — ruled out on purpose.

| Looks like | Count | Why it's fine here |
|---|---|---|
| Sex written many ways | 9 spellings; 23,878 (59%) not `M`/`F`; 3,372 blank | **No question breaks down by sex**, so the effect is zero. A tidy-up for the patient list, not a risk. |
| Department mostly blank | 57,434 (41%) | **Expected.** Department was added in a mid-period upgrade and is blank before it. This is the history gap the provider-history design handles — not corruption. |
| Discharge date blank | 565 | **Expected.** Still-admitted / open visits that have no discharge yet. |

## Could not verify

These need a person or a rule, not more querying:

- **Which specialty is the right one (F-01)** when the visit's copy and the provider's disagree —
  needs clinical informatics to confirm.
- **Whether the 25 differing-sex "duplicate" patients are the same person (F-05)** — could be an error
  or two real people; we flag, we don't merge.
- **Whether the negative charges are intended adjustments (F-06)** — only the billing team can say;
  the direction of the Q4 correction depends on it.
- **Whether the 311 orphan bills are truly lost revenue (F-03)** or bills for removed / out-of-window
  visits — we can size the money, not confirm the reason.
