-- ============================================================================
-- refresh_monitor.sql — the improvement: a data-freshness monitor.
-- ----------------------------------------------------------------------------
-- The whole reporting layer depends on the nightly refresh. If it silently
-- fails, analysts read STALE numbers and nobody knows until someone notices a
-- wrong figure in a meeting. This adds:
--   1. refresh_log       — a durable record of every mart refresh (when, how
--                          long, how many rows).
--   2. refresh_marts()   — rewritten to LOG each refresh (and COMMIT per mart,
--                          so partial progress survives a mid-run failure).
--   3. v_data_health     — one row per mart: last refresh, age, OK/STALE/NEVER.
--   4. data_health_summary() — a single line an external scheduler can e-mail:
--                          "OK: all 4 marts fresh" or "ALERT: ... stale".
--
-- Run order: ddl.sql -> load_and_refresh.sql -> this file. (refresh_log lives
-- in the reporting schema and is recreated whenever the schema is rebuilt.)
--
--   docker compose exec -w /work db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 \
--     -f 05_improvement/refresh_monitor.sql
-- ============================================================================

SET search_path TO reporting, public;

-- 1. The log -----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS refresh_log (
    log_id       bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    mart_name    text        NOT NULL,
    started_at   timestamptz NOT NULL,
    finished_at  timestamptz,
    duration_ms  numeric(12,1),
    row_count    bigint,
    status       text        NOT NULL,   -- 'success' | 'failed'
    message      text
);
CREATE INDEX IF NOT EXISTS ix_refresh_log_mart_time
    ON refresh_log (mart_name, finished_at DESC);

-- 2. Refresh, now self-logging ------------------------------------------------
-- No EXCEPTION block around the refresh (REFRESH ... CONCURRENTLY cannot run in
-- a subtransaction). Instead we COMMIT after each mart, so if mart k fails, marts
-- 1..k-1 are already logged fresh and mart k simply shows STALE in v_data_health
-- — which is exactly the alert we want.
CREATE OR REPLACE PROCEDURE refresh_marts()
LANGUAGE plpgsql AS $$
DECLARE
    r       text;
    v_start timestamptz;
    v_rows  bigint;
    marts   text[] := ARRAY['mart_specialty_month',
                            'mart_dx_proc_combos',
                            'mart_readmission_by_specialty',
                            'mart_revenue_specialty_month'];
BEGIN
    FOREACH r IN ARRAY marts LOOP
        v_start := clock_timestamp();
        EXECUTE format('REFRESH MATERIALIZED VIEW CONCURRENTLY reporting.%I', r);
        EXECUTE format('SELECT count(*) FROM reporting.%I', r) INTO v_rows;
        INSERT INTO reporting.refresh_log
            (mart_name, started_at, finished_at, duration_ms, row_count, status, message)
        VALUES (r, v_start, clock_timestamp(),
                extract(epoch FROM clock_timestamp() - v_start) * 1000,
                v_rows, 'success', NULL);
        COMMIT;   -- make each mart's progress durable independently
    END LOOP;
END;
$$;

-- 3. Health view — what Dr. Mensah's team can read any time --------------------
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

-- 4. One-line summary for an alert (e-mail / Slack / pager) --------------------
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
--   CALL reporting.refresh_marts();            -- refresh + log
--   SELECT * FROM reporting.v_data_health;     -- per-mart freshness
--   SELECT reporting.data_health_summary();    -- the one line to alert on
-- In production, a scheduler runs refresh_marts() nightly, then checks
-- data_health_summary() and e-mails Dr. Mensah's team if it starts with 'ALERT'.
-- ============================================================================
