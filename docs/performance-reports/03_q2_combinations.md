# Fix record 03: What conditions and treatments go together

**Related decision:** [ADR-003 — pairing diagnoses with procedures](../../03_decisions/decisions/ADR-003-dx-proc-bridge.md)

## The problem

Which diagnosis-and-procedure combinations happen together most often, across the whole
network. One visit can have several diagnoses *and* several procedures, so this is a
**many-to-many** relationship — the awkward shape in any reporting design.

## Before

**1.66 seconds** at production scale. Honestly: this one was never broken. It met the
budget before and after.

What it cost, and why:

| Step | What happened |
|---|---|
| Joining diagnoses to procedures per visit | did **not** blow up — there is less than one procedure per visit on average |
| Totalling the pairs | a large sort before the counting |
| `LIMIT 50` | does **not** save time — the database totals everything first, then takes the top 50 |

That last point is worth saying out loud at a presentation. People assume `LIMIT 50`
means "only do 50 rows of work". It doesn't. The work is done, then thrown away.

> Q2 and Q4 mattered to the diagnosis precisely **because they were fine**. An honest
> diagnosis says what is healthy as well as what is broken; "everything is slow" would
> have been the lazy answer, and wrong.

## What we changed

Resolved the many-to-many **once, at load time**, into a bridge table,
`bridge_dx_proc`: one row per (visit, diagnosis code, procedure code) that actually
occurred together, with a count.

The report then totals that bridge into a **555-row** saved answer,
`mart_dx_proc_combos`, instead of re-pairing diagnoses to procedures on every run.

Why a bridge rather than one wide table: pairing is what makes the row count explode.
Doing it once and storing the result means the explosion happens on a schedule, not
while someone is waiting in a meeting.

## After

| Measure | Before | After |
|---|---|---|
| Warm median, production scale | **1.66 s** | **0.19 ms** |
| At 3× the data | 1.90 s | **0.30 ms** |
| Rows read | all diagnoses × all procedures per visit | 555 |
| Budget ≤ 2 s / ≤ 5 s | Met | Yes — about 8,600× inside it |

## How we know it's right

- The bridge is built only from diagnosis and procedure lines that share a **real**
  visit, so a pairing can never be invented.
- The top combinations from the layer match the top combinations the as-is query
  returned on the sample.
- Codes are cleaned once in the lookup tables — one canonical description per ICD code —
  so the same condition isn't split across several spellings and counted twice.

## How to reproduce

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -f 02_reporting_layer/layer_queries.sql
```

## Evidence

[`evidence/as_is/q2_scaled1x.txt`](../../evidence/as_is/q2_scaled1x.txt) ·
[`q2_scaled3x.txt`](../../evidence/as_is/q2_scaled3x.txt) ·
[`evidence/reporting_layer/layer_scaled1x.txt`](../../evidence/reporting_layer/layer_scaled1x.txt)
