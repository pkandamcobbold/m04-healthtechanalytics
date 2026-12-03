# Part 1 — Diagnosis

Proving the clinical schema's pain with real timings, and finding the data faults behind the
numbers leadership is given. This is the **"before"** half of the lab.

Read in this order:

| File | What it is |
|---|---|
| [`baseline_queries.sql`](baseline_queries.sql) | The four leadership questions written against the **raw clinical schema**, exactly as it is. Each is timed; Q3 (readmissions) never finishes. |
| [`profiling/profiling_checklist.md`](profiling/profiling_checklist.md) | The 9-dimension profiling pass that was run: volume, completeness, uniqueness, validity, consistency, range, referential integrity, cross-field, cross-table. |
| [`profiling/profiling.ipynb`](profiling/profiling.ipynb) | The narrative version — each check with its question, query and result inline. Read-only; it never writes to the database. |
| [`profiling/integrity_checks.sql`](profiling/integrity_checks.sql) | The same checks as a one-shot psql dashboard: one row per check with a count. Runs against `postgres`, `scaled1x` or `scaled3x`. |

**The conclusions live elsewhere, on purpose:** faults are ranked and costed in
[`../04_writeup/data_findings.md`](../04_writeup/data_findings.md), and the timings are in
[`../04_writeup/measurement_report.md`](../04_writeup/measurement_report.md). Raw output is in
[`../evidence/as_is/`](../evidence/as_is/) and [`../evidence/profiling/`](../evidence/profiling/).

> Not everything that looks wrong **is** wrong. `data_findings.md` has a "Looked wrong, is not
> wrong" section for the things ruled out deliberately.
