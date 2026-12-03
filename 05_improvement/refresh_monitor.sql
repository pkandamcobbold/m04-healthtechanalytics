-- ============================================================================
-- refresh_monitor.sql — the improvement: a data-freshness monitor (read side).
-- ----------------------------------------------------------------------------
-- The refresh LOG and the self-logging refresh_marts() PROCEDURE now live in
-- the base build (ddl.sql creates `refresh_log`; load_and_refresh.sql defines
-- the logging `refresh_marts()`) -- not only here. That was a deliberate fix:
-- the first version of this improvement kept the logging procedure in THIS
-- file only, so re-running load_and_refresh.sql (an ordinary rebuild) would
-- silently reinstall a non-logging refresh_marts() and quietly stop the
-- monitor with no error. Moving the stateful pieces into the base build means
-- there is no "plain" version left to regress to.
--
-- This file adds the two READ-ONLY, stateless pieces your team actually
-- looks at. Both are safe to re-run any time (they hold no state of their own):
--   1. v_data_health         — one row per mart: last refresh, age, OK/STALE/NEVER.
--   2. data_health_summary() — one line an external scheduler can e-mail:
--                              "OK: all 4 marts fresh" or "ALERT: ... stale".
--
-- Run after ddl.sql + load_and_refresh.sql have been applied:
--   docker compose exec -w /work db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 \
--     -f 05_improvement/refresh_monitor.sql
-- ============================================================================

SET search_path TO reporting, public;

-- 1. Health view — what Dr. Mensah's team can read any time --------------------
-- STALE threshold = 26 hours (a nightly 02:00 refresh + a couple of hours grace).
CREATE OR REPLACE VIEW v_data_health AS
WITH expected(mart_name) AS (
    VALUES ('mart_specialty_month'), ('mart_dx_proc_combos'),
           ('mart_readmission_by_specialty'), ('mart_revenue_specialty_month')
),
last AS (
    SELECT mart_name, max(finished_at) AS last_refresh
    FROM refresh_log
    WHERE status = 'success'
    GROUP BY mart_name
)
SELECT
    e.mart_name,
    l.last_refresh,
    round(extract(epoch FROM now() - l.last_refresh) / 3600.0, 1) AS hours_since_refresh,
    CASE
        WHEN l.last_refresh IS NULL                       THEN 'NEVER REFRESHED'
        WHEN now() - l.last_refresh > INTERVAL '26 hours'  THEN 'STALE'
        ELSE 'OK'
    END AS status
FROM expected e
LEFT JOIN last l USING (mart_name)
ORDER BY (CASE WHEN l.last_refresh IS NULL THEN 0
               WHEN now() - l.last_refresh > INTERVAL '26 hours' THEN 1
               ELSE 2 END), e.mart_name;

-- 2. One-line summary for an alert (e-mail / Slack / pager) --------------------
CREATE OR REPLACE FUNCTION data_health_summary()
RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN count(*) FILTER (WHERE status <> 'OK') = 0
            THEN 'OK: all ' || count(*) || ' marts fresh (max age '
                 || coalesce(max(hours_since_refresh)::text, '0') || 'h)'
        ELSE 'ALERT: ' || count(*) FILTER (WHERE status <> 'OK')
                 || ' mart(s) not fresh: '
                 || string_agg(mart_name || ' (' || status || ')', ', ')
                        FILTER (WHERE status <> 'OK')
    END
    FROM reporting.v_data_health;
$$;

-- ============================================================================
-- Usage:
--   CALL reporting.refresh_marts();            -- refresh + log (base build)
--   SELECT * FROM reporting.v_data_health;     -- per-mart freshness
--   SELECT reporting.data_health_summary();    -- the one line to alert on
-- In production, a scheduler runs refresh_marts() nightly, then checks
-- data_health_summary() and e-mails Dr. Mensah's team if it starts with 'ALERT'.
-- ============================================================================
