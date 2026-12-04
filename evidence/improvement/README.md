# Improvement evidence

Proof that the data-freshness monitor (`05_improvement/refresh_monitor.sql`) works end to end.

- **`monitor_demo.txt`** — one capture showing the full cycle:
  1. a clean refresh → `OK: all 4 marts fresh`
  2. a simulated missed/failed overnight refresh (one mart backdated 2 days) → `ALERT: 1 mart(s)
     not fresh: mart_revenue_specialty_month (STALE)`, with the per-mart `v_data_health` detail
  3. a re-run refresh → back to `OK`

Reading the capture: the `UPDATE 2` line is step 2's deliberate backdating of one mart's log
entries by two days — the simulated missed overnight run. **It is a test-only change, made by hand
for this demo. It is not part of the pipeline**, nothing in the build or the nightly refresh ever
edits `refresh_log` this way, and the next real refresh writes fresh rows that clear it. Nothing
else in the file is edited; it is raw `psql` output.

This is the whole value proposition: the monitor flags a stale report **before** an analyst
presents a wrong number. Reproduce with the command in `05_improvement/` (see the lab README).
