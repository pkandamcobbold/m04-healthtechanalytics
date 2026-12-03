# Part 5 — The improvement

One improvement beyond the brief, chosen for **how useful it is to the client's team**, not how
hard it was to build.

**A data-freshness monitor.** The reports are fast because they are saved answers refreshed on a
schedule — which introduces one silent failure: if the nightly update breaks, the reports keep
showing yesterday's numbers with no error at all. This catches that before an analyst does.

| File | What it is |
|---|---|
| [`improvement.md`](improvement.md) | The write-up: the problem it solves, what was built, what it's worth to the client, what it cost, and its honest limit. |
| [`refresh_monitor.sql`](refresh_monitor.sql) | The two read-only pieces: `v_data_health` (OK / STALE / NEVER UPDATED per report) and `data_health_summary()` (a single line made for an alert). |

The two **stateful** pieces it depends on — the `refresh_log` table and the self-logging
`refresh_marts()` procedure — live in [`../02_reporting_layer/ddl.sql`](../02_reporting_layer/ddl.sql)
and [`../02_reporting_layer/load_and_refresh.sql`](../02_reporting_layer/load_and_refresh.sql) on
purpose, so a routine rebuild of the layer can never silently disable the monitor.

A demonstration of the full cycle — healthy, then a simulated missed update raising the alert, then
a re-run clearing it — is in [`../evidence/improvement/`](../evidence/improvement/).
