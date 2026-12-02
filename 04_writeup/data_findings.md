# Data findings — HealthTech clinical extract

## Summary

The clinical extract is **not broken everywhere — it is broken in a few specific places.**
Most quality checks passed: no missing keys, no invalid visit types, no bad diagnosis or
procedure codes, no duplicate provider NPIs, and no orphaned diagnoses or procedures. That
matters, because it tells us where *not* to spend effort.

The real problems cluster around **three of the four leadership questions**:

- **Specialty (Q1 busyness and Q4 revenue).** The specialty stamped on an encounter is a
  hand-copied value that disagrees with the provider's actual specialty in **1,397 encounters
  (~1%)**. Because both Q1 and Q4 group by that stamped value, volume and money land on the
  wrong specialty. This single structural weakness is the main reason the reporting layer needs
  to *derive* specialty rather than trust the copy.
- **Revenue (Q4).** Two faults push the revenue number in **opposite directions**: duplicate
  bills **overstate** revenue by **$872,820.60**, while orphaned bills dropped by the join
  **understate** it by **$636,177.56**. They do not cancel out, because they hit different
  specialties and months. Both must be fixed.
- **Readmissions (Q3).** 180 encounters are discharged *before* they were admitted, which
  corrupts the 30-day clock, and ~241 patients appear under more than one patient id, which
  can *hide* real readmissions. Q3 is the question the readmission penalty rides on, so these
  small counts carry outsized risk.

Everything below is costed as a **number**, ranked by **risk** (impact × size × certainty),
not by raw count. Every check is re-runnable from `01_diagnosis/profiling/integrity_checks.sql`;
raw output is in `evidence/profiling/`.

## Reconciliation (Volume)

Row counts match the load (`source/load.sql`) and scale **exactly ×4** at scaled1x — confirming
the extract loaded cleanly and that `scale_up.py` reproduces the same data faithfully.

| Table | Sample (postgres) | scaled1x (×4) | Factor |
|---|---|---|---|
| encounters  | 138,688 | 554,752 | ×4.00 |
| diagnoses   | 255,612 | 1,022,448 | ×4.00 |
| billing     | 136,612 | 546,448 | ×4.00 |
| patients    | 40,520 | 162,080 | ×4.00 |
| providers   | 318 | 318 | ×1 (dimension, copied once) |
| specialties | 12 | 12 | ×1 (dimension) |
| departments | 33 | 33 | ×1 (dimension) |

## Findings, ranked by risk

> All counts are from the **sample** (the extract as given). The "×4" figure is the same check
> on scaled1x, shown to prove the fault is real and scales, not a one-off.

### F-01 — Encounter specialty disagrees with the provider's specialty (structural)

- **What's wrong (+ count):** The specialty recorded on an encounter (`encounters.specialty_id`)
  is a denormalised copy written by the front end. It disagrees with the specialty on the
  provider who delivered the care in **1,397 encounters**.
- **How detected:** Check #90 — join encounters to their provider and compare the two specialty
  ids (`evidence/profiling/integrity_checks_sample.txt`).
- **Scale:** 1,397 of 138,688 encounters (**~1.0%**); 5,588 at scaled1x (×4.00).
- **Effect on the client's number:** Hits **two** of the four questions. Q1 (busyness by
  specialty) and Q4 (revenue by specialty) both group by the unreliable stamped value, so ~1%
  of all volume *and* all revenue is attributed to the wrong specialty — and the error is
  concentrated, not spread evenly, so individual specialties can be off by more than 1%.
- **What I'll do:** In the reporting layer, derive each encounter's specialty from a single
  trusted source rather than the copied field (the choice of source is an open design question
  — see "Could not verify"). This removes the disagreement by construction.
- **Residual risk:** If the *provider's* recorded specialty is itself wrong for some encounters
  (e.g. a cardiologist covering a shift in another unit), deriving from the provider trades one
  error for another. Needs a rule, not just a column swap.

### F-02 — Duplicate bills overstate revenue

- **What's wrong (+ count):** **420 billing rows are exact duplicates** — same encounter, same
  charge, same payer, and the **same `billed_at` timestamp to the second**. A duplicate down to
  the timestamp is a double-insert, not two genuine bills.
- **How detected:** Check #32, then sized in `evidence/profiling/size_32_dup_bills.txt`
  (420 groups × 2 copies = 420 extra rows).
- **Scale:** 420 extra rows worth **$872,820.60**; 1,680 groups at scaled1x (×4.00).
- **Effect on the client's number:** Q4 revenue is **overstated by $872,820.60 (~0.33%)** if you
  sum billing naively. The inflated rows also overstate bill counts.
- **What I'll do:** De-duplicate on load — keep one row per (encounter, charge, billed_at, payer)
  so the reporting layer counts each bill once.
- **Residual risk:** If any of these "duplicates" are legitimately two identical charges issued
  in the same second (rare but possible), de-duplication would slightly *under*count. Given the
  timestamp match, this is unlikely.

### F-03 — Orphaned bills are silently dropped, understating revenue

- **What's wrong (+ count):** **311 bills point to an encounter id that does not exist.** Any
  query that joins billing to encounters (as Q4 must, to get specialty and month) drops these
  rows — the revenue simply disappears from the report.
- **How detected:** Check #76 (anti-join), sized in `evidence/profiling/size_76_orphan_bills.txt`.
- **Scale:** 311 bills worth **$636,177.56**, i.e. **0.24%** of the $265,274,207.01 total billed;
  1,244 at scaled1x (×4.00).
- **Effect on the client's number:** Q4 revenue is **understated by $636,177.56** — and silently,
  which is worse than a visible error because nobody notices money going missing.
- **What I'll do:** Load billing into the reporting layer regardless of whether the encounter
  resolves, and surface the orphan total as a monitored exception rather than letting a join hide
  it.
- **Residual risk:** Some orphans may be bills for encounters that were purged or fall outside
  the extract window — in which case the money is not "lost", just out of scope. We can size it,
  but we cannot confirm the business reason (see "Could not verify").

> **Net revenue note:** F-02 (+$872,820.60) and F-03 (−$636,177.56) leave a net **+$236,643**
> overstatement network-wide — but they land on different specialties and months, so they must be
> fixed separately, not netted against each other.

### F-04 — Encounters discharged before they were admitted

- **What's wrong (+ count):** **180 encounters have `discharge_date` earlier than
  `admission_date`** — an impossible order of events.
- **How detected:** Check #80 (`evidence/profiling/integrity_checks_sample.txt`).
- **Scale:** 180 of 138,688 (~0.13%); 720 at scaled1x (×4.00).
- **Effect on the client's number:** Q3 readmissions uses the discharge date as the start of the
  30-day clock. A discharge before admission produces a nonsensical window and can create or miss
  a readmission flag. The count is small, but Q3 is the **penalty-critical** question, so the risk
  is higher than the count suggests.
- **What I'll do:** Flag these rows, and either correct the ordering if the two dates are
  obviously transposed, or exclude them from the readmission calculation with the exclusion
  counted openly.
- **Residual risk:** If the dates are swapped rather than wrong, excluding them discards real
  encounters; if they are genuinely corrupt, including them poisons the rate. The honest default
  is to exclude and report how many we excluded.

### F-05 — The same patient appears under more than one patient id

- **What's wrong (+ count):** **240 groups of patients share the same first name, last name and
  date of birth** — 481 patient records, i.e. **241 "extra" ids**. Of these groups, 196 also share
  the same sex (likely the same person entered twice), 25 differ on sex (likely coincidence), and
  19 have no sex recorded.
- **How detected:** Check #31, sized in `evidence/profiling/size_31_dup_patients.txt`.
- **Scale:** 241 extra ids of 40,520 patients (**~0.59%**); 960 groups at scaled1x (×4.00).
- **Effect on the client's number:** Two effects. Q1 `count(distinct patient_id)` is **inflated**
  — the same person counted as two people. More importantly, Q3 matches readmissions on
  `patient_id`, so a patient readmitted under a *second* id is **not detected** — a hidden
  readmission, which understates the very rate the penalty depends on.
- **What I'll do:** Build a patient-matching rule in the reporting layer (name + DOB + sex as a
  starting key) so one person maps to one identity for distinct-patient and readmission logic.
- **Residual risk:** Name + DOB + sex will both miss true duplicates (different spelling) and
  merge genuine distinct people who collide on all three. The 25 differing-sex groups are the
  clearest "do not merge" cases.

### F-06 — Negative charges that are not clean refunds

- **What's wrong (+ count):** **141 bills have a negative `charge_amount`.** A negative charge is
  usually a credit or adjustment — but none of these have a matching negative payment, and 125 of
  them have a *positive* `paid_amount`. A credit that received money is contradictory, so these
  look like sign errors or broken adjustments rather than tidy refunds.
- **How detected:** Check #60, examined in `evidence/profiling/size_60_neg_charges.txt`
  (0 with negative paid, 16 with zero paid, range −$23,317.01 to −$48.31).
- **Scale:** 141 rows summing to **−$297,981.30**; 564 at scaled1x (×4.00).
- **Effect on the client's number:** Q4 revenue is distorted by nearly −$298k, and these rows are
  part of what trips F-08 (paid > charge). Direction is hard to call until the intent is known.
- **What I'll do:** Hold these rows in a review bucket rather than summing them blindly; decide
  per-rule once the billing team confirms whether negatives are intended adjustments.
- **Residual risk:** If they *are* legitimate adjustments, excluding them under-reports true net
  revenue. We cannot resolve this from the data alone — it needs the billing team (see "Could not
  verify").

### F-07 — Encounters referencing patients or providers that do not exist

- **What's wrong (+ count):** **95 encounters** point to a non-existent patient and **240** to a
  non-existent provider (true orphans; null references are counted separately and are not the
  issue here).
- **How detected:** Checks #70 and #71 (anti-joins).
- **Scale:** 95 (~0.07%) and 240 (~0.17%) of encounters; 380 and 960 at scaled1x (×4.00).
- **Effect on the client's number:** Provider orphans drop out of any provider- or
  specialty-via-provider rollup (and feed F-01). Patient orphans still carry a `patient_id`, so
  they count in Q1 volume but attach to no real person.
- **What I'll do:** Load them, but route unresolved references to an "unknown patient / unknown
  provider" placeholder so totals stay complete and the gap is visible rather than silently
  dropped.
- **Residual risk:** Placeholders keep volumes honest but cannot recover who the real patient or
  provider was.

### F-08 — Payments greater than the charge

- **What's wrong (+ count):** **577 bills have `paid_amount` greater than `charge_amount`.**
- **How detected:** Check #81.
- **Scale:** 577 of 136,612 bills (~0.42%); 2,308 at scaled1x (×4.00).
- **Effect on the client's number:** Overstates collected revenue in Q4. Some of these are the
  F-06 negative-charge rows (a positive payment against a negative charge is automatically
  "paid > charge").
- **What I'll do:** Investigate alongside F-06; a genuine cause is multiple payers on one charge,
  which may be legitimate and simply need the charge modelled differently.
- **Residual risk:** Without payer-level detail we cannot always tell an overpayment error from a
  legitimate multi-payer settlement.

### F-09 — More than one "primary" diagnosis on an encounter

- **What's wrong (+ count):** **1,515 encounters have more than one diagnosis flagged primary**,
  though an encounter should have exactly one.
- **How detected:** Check #82.
- **Scale:** 1,515 of 138,688 (~1.1%); 6,060 at scaled1x (×4.00).
- **Effect on the client's number:** **No effect on the four questions as written** — Q2 pairs
  diagnoses with procedures without filtering on the primary flag. It is a model-integrity issue
  that would bite any future "primary diagnosis" report.
- **What I'll do:** Note it; add a single-primary rule if a future report needs the primary flag.
- **Residual risk:** Low for this lab; deferred, not dismissed.

### F-10 — Impossible birth dates

- **What's wrong (+ count):** **24 patients have a date of birth in the future** and **70 before
  1900** (implied age > 125).
- **How detected:** Checks #63 and #64.
- **Scale:** 24 and 70 of 40,520 patients; 96 and 280 at scaled1x (×4.00).
- **Effect on the client's number:** **None of the four questions use age or birth date**, so the
  effect on the deliverables is zero. Included as a clear example of an impossible-value check and
  because any future age-based report would need it fixed.
- **What I'll do:** Flag for correction; no action needed for the current four questions.
- **Residual risk:** Low.

## Looked wrong, is not wrong

These look alarming but are **not faults for this lab** — ruled out explicitly so the big numbers
don't distract from the real risks.

| Looks like | Count | Why it is not a fault (for this lab) |
|---|---|---|
| Sex coded many ways | 9 distinct spellings; 23,878 (**59%**) not `M`/`F`; 3,372 NULL | Striking number, but **none of the four questions break down by sex**, so the effect on the deliverables is zero. It is a standardisation chore for the patient dimension, not a risk to Dr. Mensah's numbers. |
| `department_id` mostly empty | 57,434 (**41%**) NULL | **Expected.** The schema comment says department was added in a mid-stream system upgrade and is empty before it. This is the **history gap** that the slowly-changing-dimension design exists to handle — not corruption. |
| `discharge_date` empty | 565 | **Expected.** These are open / still-admitted encounters that have no discharge yet. Q3 already requires a discharge date, so they are correctly excluded from the readmission clock. |

## Could not verify

Honest limits — these need a person or a rule, not more SQL:

- **Which specialty source is authoritative (F-01).** When the encounter's stamped specialty and
  the provider's specialty disagree, the data cannot say which is correct. Deriving from the
  provider is the likely rule, but it needs confirmation from clinical informatics.
- **Whether the 25 differing-sex "duplicate" patients are the same person (F-05).** Same name and
  birth date but different sex could be a data error or two genuinely different people. We flag,
  we do not merge, without more identifiers.
- **Whether negative charges are intended adjustments (F-06).** The data shows they are not clean
  refund reversals, but only the billing team can confirm whether they are deliberate credits or
  errors — the direction of the Q4 correction depends on that answer.
- **Whether the 311 orphaned bills (F-03) are truly lost revenue** or bills for encounters purged
  or outside the extract window. We can size the money; we cannot confirm the reason from the
  extract alone.
