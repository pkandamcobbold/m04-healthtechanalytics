# Improvement — a data-freshness monitor

*One improvement beyond the brief, chosen for **worth to Efua's team**, not effort. Built and
runnable: `05_improvement/refresh_monitor.sql`.*

## The problem it solves

The entire reporting layer is built on one assumption: **the nightly refresh ran.** The reports are
saved answers, refreshed on a schedule — fast precisely because they're pre-computed. But that means
there's a silent failure mode: if the refresh breaks one night (a disk fills, the extract is late, a
lock times out), the marts keep returning **yesterday's** numbers with no error. An analyst pulls
"this month's revenue" in a meeting, it looks normal, and it's quietly stale.

For this client that's the worst kind of failure. Dr. Mensah **cancelled the last contract over a
system she couldn't trust**, and she explicitly distrusts being told things are "fine." A number
that's silently a day (or a week) old, presented as current, is exactly the trust-breaker we were
hired to avoid. The course's own guidance names this: *"a monitoring query that tells her the refresh
failed before an analyst does is worth more than a second star schema."*

## What I built

A small, self-contained freshness monitor (`refresh_monitor.sql`), four parts:

1. **`refresh_log`** — a durable record of every mart refresh: which mart, when, how long, how many
   rows.
2. **`refresh_marts()` rewritten to log** each refresh and **commit per mart**, so if the refresh
   dies halfway, the marts that *did* refresh are recorded and the one that failed stands out.
3. **`v_data_health`** — a plain-language view anyone can read: one row per mart with its last
   refresh time, its age in hours, and a status of **OK / STALE / NEVER REFRESHED** (stale =
   older than 26 hours, i.e. a missed nightly run plus grace).
4. **`data_health_summary()`** — a single line designed for an alert channel:
   `OK: all 4 marts fresh (max age 0.1h)` or
   `ALERT: 2 mart(s) not fresh: mart_revenue_specialty_month (STALE), ...`.

A scheduler runs the refresh nightly, then checks that one line and e-mails the team if it starts
with `ALERT`. No DBA needed to read it; no dashboard to build.

## What it's worth to Efua

- **Trust, concretely.** The team learns a report is stale **from the monitor, before** a leader
  sees a wrong number in a meeting. That's the difference between "the system told us and we fixed it
  by 7am" and "we presented bad numbers and found out afterward" — the second is what ended the last
  engagement.
- **A plain-language health check she can read herself** — `OK` or `ALERT` — without asking a
  database person. That directly answers her "don't make me trust a black box" requirement.
- **Cheap to run, high to lose.** It's a log table and two read-only objects; the cost of *not*
  having it is a credibility hit she's already paid once.

## What it cost

- **To build:** one small table, a rewritten refresh procedure, one view, one function — a few
  dozen lines, no new tools.
- **To run:** a negligible row appended per mart per night, and one extra one-line check after the
  refresh. No measurable impact on query or refresh time.
- **Honest limit:** the monitor proves the refresh *ran and populated rows*; it does not by itself
  verify the numbers are *correct* (that's what the integrity checks and findings cover). It answers
  "is the data fresh?", which is the failure mode the scheduled design actually introduces.
