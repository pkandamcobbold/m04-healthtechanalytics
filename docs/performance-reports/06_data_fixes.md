# Fix record 06: The data problems, and what each one costs

**Related decision:** [ADR-002 — which specialty a visit belongs to](../../03_decisions/decisions/ADR-002-specialty-source.md)
· Full write-up: [`04_writeup/data_findings.md`](../../04_writeup/data_findings.md)

## The problem

The extract was handed over as "fine". It isn't — the problems are planted on purpose,
and finding them is graded. But so is **not** crying wolf: some of what looks wrong is
perfectly normal.

Ten real problems were found by a nine-dimension profiling pass (volume, completeness,
uniqueness, validity, consistency, range, referential integrity, cross-field,
cross-table). Each is costed as a **number**, never an adjective, and ranked by risk.

## Before — what was found

Counts are from the sample; "×4" is the same check at production scale.

| # | Problem | How big | What it costs | Severity |
|---|---|---|---|---|
| F-01 | Visit's specialty disagrees with the provider's | 1,397 of 138,688 visits (~1%) | Q1 volumes **and** Q4 revenue land on the wrong specialty | High |
| F-02 | Duplicate bills — exact copies | 420 bills | revenue **overstated by $872,820.60** | High |
| F-03 | Orphan bills — point at a visit that doesn't exist | 311 bills | revenue **understated by $636,177.56** (0.24% of $265M) | High |
| F-04 | Discharged before admitted | 180 visits | breaks the 30-day readmission clock | Medium |
| F-05 | Same patient under more than one ID | 241 extra IDs of 40,520 | inflates patient counts, **hides readmissions** | Medium |
| F-06 | Negative charges that aren't clean refunds | 141 bills, −$297,981.30 | meaning unknown — can't be netted off safely | Medium |
| F-07 | Visits pointing at missing patients / providers | 95 and 240 visits | rows vanish from joined reports | Medium |
| F-08 | Paid more than charged | 577 bills | looks like adjustments | Low |
| F-09 | More than one "primary" diagnosis | 1,515 visits | "primary diagnosis" reports are ambiguous | Low |
| F-10 | Impossible birth dates | 24 future, 70 before 1900 | no leadership number depends on age | Low |

**Three of the ten change a number leadership acts on today.** That is the ranking that
matters — not the counts. F-09 affects 1,515 visits and is rated Low; F-03 affects 311
bills and is rated High, because one changes a revenue figure and the other doesn't.

### What looked wrong but isn't

Worth as much as the faults, and easy to get wrong in the other direction:

- **`sex` recorded nine different ways** (`F`, `Female`, `f`, `2`, …) — messy, but every
  value maps cleanly. No patient is lost. Standardised on load, not a finding.
- **41% of `department_id` empty before a certain date** — not corruption. The column was
  added in a system upgrade partway through the extract window. Expected, and the date
  of the upgrade is visible in the data.
- **Revenue not matching between two ways of counting** — explained entirely by F-02 and
  F-03 once both are accounted for.

> Flagging normal things as faults costs credibility. Dr. Mensah cancelled a contract
> over a supplier she couldn't trust; "I checked this and it's fine" is part of the job.

## What we changed

Each fault is handled **as the data loads**, not by editing the source — the clinical
system is never touched.

| Finding | What the load does |
|---|---|
| F-01 | Takes the specialty from the provider's dated version, not the copied field |
| F-02 | Flags each duplicate (`is_duplicate`); saved answers count each bill once |
| F-03 | Attaches orphan bills to a visible "unknown visit" so the money stays on the report |
| F-04 | No length of stay; can never count as a readmission (still counted as a discharged visit) |
| F-05 | Merges split identities into one `master_patient_key` |
| F-06, F-08 | Kept **as recorded** in the revenue totals and named for the billing team — excluding them would be a guess too |
| F-07 | Enforced foreign keys plus visible "unknown" placeholders |
| F-09, F-10 | Recorded, no change — not worth fixing before the others |

One deliberate decision worth defending: **F-05 merges patients only when name, birth
date *and* standardised sex agree.** 196 of the 241 groups match on all three; the other
25 disagree on sex and are **left separate**. Merging those could invent a readmission
for a patient who was never readmitted. After the fix: 162,080 patient records resolve
to 161,228 identities — 852 merged, and the 25 doubtful groups untouched.

## After

| Measure | Result |
|---|---|
| Faults found | 10, each with a number attached |
| Faults corrected during load | 7 |
| Faults recorded but deliberately not "fixed" | 3, with the reason stated |
| Things ruled out as normal | 3, written up explicitly |
| Source data edited | **none** — the clinical schema is read-only to this work |

## How we know it's right

- Every check is a **re-runnable query** in `integrity_checks.sql`, not a one-off. Anyone
  can re-run the whole dashboard and get the same counts.
- The reconciliation table in `data_findings.md` shows source row counts against loaded
  row counts, so nothing is lost without being accounted for.
- Counts were verified at the sample **and** at production scale — a fault that scales ×4
  is real, not a quirk of a small sample.

## How to reproduce

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -f 01_diagnosis/profiling/integrity_checks.sql
```

The narrative version, one check at a time with its result inline, is in
[`01_diagnosis/profiling/profiling.ipynb`](../../01_diagnosis/profiling/profiling.ipynb).

## Evidence

[`evidence/profiling/integrity_checks_scaled1x.txt`](../../evidence/profiling/integrity_checks_scaled1x.txt) ·
[`integrity_checks_sample.txt`](../../evidence/profiling/integrity_checks_sample.txt) ·
[`size_31_dup_patients.txt`](../../evidence/profiling/size_31_dup_patients.txt) ·
[`size_32_dup_bills.txt`](../../evidence/profiling/size_32_dup_bills.txt) ·
[`size_60_neg_charges.txt`](../../evidence/profiling/size_60_neg_charges.txt) ·
[`size_76_orphan_bills.txt`](../../evidence/profiling/size_76_orphan_bills.txt)
