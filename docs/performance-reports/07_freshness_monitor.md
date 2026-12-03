# Fix record 07: Knowing the overnight update actually ran

**Full write-up:** [`05_improvement/improvement.md`](../../05_improvement/improvement.md)

## The problem

This one is a problem **we created**, and that is exactly why it needed fixing.

The reports are fast because they are **saved answers**, refreshed overnight. That
introduces a failure the old slow system never had: if the nightly update breaks — a
full disk, a late file, a lock — the reports keep working and keep showing **yesterday's
numbers**, with no error anywhere.

An analyst pulls "this month's revenue" in a meeting. It returns instantly. It looks
normal. It is a day old, and nobody can tell.

For this client that is the worst possible failure. Dr. Mensah cancelled a contract
over a system she couldn't trust and does not want to be told things are "fine". A
number that is secretly out of date, presented as current, is precisely the
trust-breaker we were hired to avoid.

## Before

| Question | Could anyone answer it? |
|---|---|
| Did last night's update run? | No |
| Which report is out of date? | No |
| How would we find out? | When someone noticed a number looked wrong |

## What we changed

Four small pieces. The first two live in the **base build** on purpose, so a routine
rebuild of the layer can never silently remove the monitoring:

1. **A log** (`refresh_log`, in `ddl.sql`) — every refresh: which report, when, how long,
   how many rows.
2. **A self-logging refresh** (`refresh_marts()`, in `load_and_refresh.sql`) — records
   each report as it finishes and saves progress after each one, so if the update dies
   halfway you can see exactly which report is behind.
3. **A health view** (`v_data_health`) — one line per report in plain words: last
   updated, hours ago, and **OK / STALE / NEVER UPDATED**. Stale means over 26 hours: a
   missed nightly run plus a few hours' grace.
4. **A one-line summary** (`data_health_summary()`) — built for an alert:
   `OK: all 4 marts fresh` or `ALERT: 1 mart(s) not fresh: …`.

A scheduler runs the update, then reads that one line and emails the team if it says
`ALERT`. No dashboard to build, no database expert needed to read it.

## After

Proven end to end — the real captured output is in the evidence file:

| Stage | What the monitor said |
|---|---|
| 1. Normal refresh | `OK: all 4 marts fresh (max age 0.0h)` |
| 2. Simulated missed overnight run (one report backdated 2 days) | `mart_revenue_specialty_month` at `48.0` hours → `STALE`, and `ALERT: 1 mart(s) not fresh` |
| 3. Refresh re-run | `OK: all 4 marts fresh (max age 0.0h)` |

## How we know it's right

- The alert was **provoked deliberately**, not waited for. A monitor that has never
  fired is not a monitor that works — it's a monitor that has never been tested.
- It then cleared on its own once the refresh re-ran, so it reports the current state
  rather than latching on the first problem.
- Cost is negligible: one small row per report per night, and one extra one-line check
  after the update. No measurable effect on report or refresh speed.

## The honest limit

The monitor proves the update **ran and filled in rows**. It does **not** check that the
numbers are *correct* — that is what the integrity checks and the findings cover. It
answers "is the data fresh?", which is the specific failure the nightly design
introduces. Worth saying plainly rather than letting anyone assume it is a correctness
check.

## How to reproduce

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f 05_improvement/refresh_monitor.sql
```

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -c "SELECT reporting.data_health_summary();"
```

To provoke the alert, backdate one report's log entries and ask again:

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -c "UPDATE reporting.refresh_log SET finished_at = finished_at - interval '2 days' WHERE mart_name = 'mart_revenue_specialty_month';" -c "SELECT reporting.data_health_summary();"
```

## Evidence

[`evidence/improvement/monitor_demo.txt`](../../evidence/improvement/monitor_demo.txt) — the full
three-stage cycle, raw `psql` output.
