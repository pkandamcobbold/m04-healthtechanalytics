# Fix record 05: Where a provider worked, in the month being reported

**Related decision:** [ADR-004 — tracking provider department history](../../03_decisions/decisions/ADR-004-provider-history-scd2.md)

## The problem

Compliance flagged it: a report about March must show where a provider worked **in
March**, not where they work today.

This is not a speed problem. It is a question the clinical system **cannot answer at
all**, at any speed.

## Before

`providers.department_id` holds one value: the provider's **current** department. When
someone moves from Cardiology to the ICU, the old value is overwritten. The previous
department is gone — not slow to find, *gone*.

So a report about last March, run today, silently credits March's work to the
provider's **present** department. It looks right. It is wrong, and nothing on the row
reveals it.

| What the source stores | What a March report needs |
|---|---|
| one row per provider, today's department | the department that provider was in during March |

## What we changed

A **slowly changing dimension, Type 2** (`dim_provider_history`). Instead of overwriting
the department when it changes, we add a **new dated row**:

| provider | department | valid from | valid to | current? |
|---|---|---|---|---|
| Dr. X | Cardiology | 2024-01-01 | 2024-06-14 | no |
| Dr. X | ICU | 2024-06-15 | 9999-12-31 | yes |

Each visit then links to the provider version **whose date range contains the admission
date** — not to "the provider". A March report picks up March's row automatically.

This also fixes something else: the specialty a visit is credited to is read from the
provider's version at that time, rather than the hand-copied value on the visit
(finding F-01).

## After

| Measure | Before | After |
|---|---|---|
| "Where did this provider work in March?" | unanswerable | answered from the dated row |
| Department history kept | current value only | every change, from go-live onward |
| Specialty credited to a visit | hand-copied, wrong ~1% of the time | derived from the provider's version at that date |

## How we know it's right

- Joining a visit to its provider now carries a **date condition**, so exactly one
  version can match. Without that condition the load would have produced duplicate
  visits the moment a provider's department actually changed — this was caught in review
  and fixed before it could bite.
- After the fix, 960 visits at scaled1x still have no identifiable provider. That is
  exactly the known orphan rate (finding F-07, 240 × 4) — so the date matching didn't
  invent new unknowns. The totals are unchanged.

## The honest part: how much of the past is recoverable

The brief asks for this plainly, with evidence, not a comfortable guess. The answer has
three parts:

| Period | Can we tell where a provider worked? | Confidence |
|---|---|---|
| **From go-live onward** | **Yes.** Every change is captured as it happens. | High — it's recorded, not inferred |
| **Back to the mid-window system upgrade** | **Partly.** `encounters.department_id` was added in an upgrade partway through the extract, so for visits after it we can infer the department from where the work actually happened. | Medium — an inference from activity, not a record of assignment |
| **Before that upgrade** | **No.** 41% of `department_id` values are empty before it. There is nothing to infer from. | None — and we say so rather than estimate |

**So: reliable going forward, partly inferable back to the upgrade, unknown before it.**
I would not build a compliance report on the period before the upgrade, and the memo
says that to Dr. Mensah directly.

A confident wrong answer here would be worse than an honest partial one, because
someone would build a compliance report on it.

## How to reproduce

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -c "SELECT provider_id, full_name, effective_from, effective_to, is_current FROM reporting.dim_provider_history ORDER BY provider_id, effective_from LIMIT 20;"
```

## Evidence

[`02_reporting_layer/ddl.sql`](../../02_reporting_layer/ddl.sql) (the dimension) ·
[`02_reporting_layer/load_and_refresh.sql`](../../02_reporting_layer/load_and_refresh.sql) (the dated join) ·
[`evidence/profiling/integrity_checks_scaled1x.txt`](../../evidence/profiling/integrity_checks_scaled1x.txt) (the pre-upgrade gap)
