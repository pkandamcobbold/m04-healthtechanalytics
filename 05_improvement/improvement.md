# Improvement — a data-freshness monitor

*One improvement beyond the brief, chosen for **how useful it is to Efua's team**, not how hard it
was. Built and runnable: `05_improvement/refresh_monitor.sql`.*

## The problem it solves

The whole reporting layer rests on one thing: **the nightly update ran.** The reports are saved
answers, refreshed on a schedule — that's why they're fast. But it means there's a silent failure:
if the update breaks one night (a full disk, a late data file, a lock), the reports keep showing
**yesterday's** numbers with no error. An analyst pulls "this month's revenue" in a meeting, it looks
normal, and it's quietly a day old.

For this client that's the worst kind of failure. Dr. Mensah **cancelled the last contract over a
system she couldn't trust**, and she doesn't want to be told things are "fine." A number that's
secretly out of date, shown as current, is exactly the trust-breaker we were hired to avoid. The
course guidance says it plainly: *a check that tells her the update failed before an analyst does is
worth more than a second star schema.*

## What I built

A small data-freshness monitor, in four parts. The first two are stateful, so they live in the base
build (`02_reporting_layer/ddl.sql` and `load_and_refresh.sql`) rather than only in this folder — that
way a routine rebuild of the layer can never silently lose them. The last two are the read-only pieces
this improvement actually adds (`05_improvement/refresh_monitor.sql`):

1. **A log** (`refresh_log`, in `ddl.sql`) — a record of every update: which report, when, how long,
   how many rows.
2. **The update routine, self-logging** (`refresh_marts()`, in `load_and_refresh.sql`) — it records
   each refresh and saves progress after each one, so if the update dies halfway, you can see exactly
   which report is behind.
3. **A health view** (`v_data_health`) — one line per report in plain words: last updated, how many
   hours ago, and a status of **OK / STALE / NEVER UPDATED** (stale = more than 26 hours, i.e. a
   missed nightly run plus a few hours' grace).
4. **A one-line summary** (`data_health_summary()`) — made for an alert:
   `OK: all 4 marts fresh` or `ALERT: 1 mart(s) not fresh: mart_revenue_specialty_month (STALE)`.

A scheduler runs the update each night, then checks that one line and emails the team if it says
`ALERT`. No database expert needed to read it; no dashboard to build.

**Proven:** the demo in `evidence/improvement/monitor_demo.txt` shows the full cycle — a healthy
`OK`, then a simulated missed update producing the `ALERT`, then a re-run clearing it back to `OK`.

## What it's worth to Efua

- **Trust, in practice.** The team learns a report is out of date **from the monitor, before** a
  leader sees a wrong number. That's the difference between "we caught it and fixed it by 7am" and
  "we showed bad numbers and found out later" — and the second is what ended the last engagement.
- **A plain health check she can read herself** — `OK` or `ALERT` — without asking a database
  person. That directly answers her "don't make me trust a black box" requirement.
- **Cheap to run, costly to lack.** It's a log table and two small read-only objects; going without
  it risks a credibility hit she has already paid once.

## What it cost

- **To build:** one small table, a rewritten update routine, one view, one function — a few dozen
  lines, no new tools.
- **To run:** one tiny row per report per night, and one extra one-line check after the update. No
  measurable effect on report or update speed.
- **Honest limit:** the monitor proves the update *ran and filled in rows*. It does not check the
  numbers are *correct* — that's what the integrity checks and findings cover. It answers "is the
  data fresh?", which is the failure the nightly design actually introduces.
