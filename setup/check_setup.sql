-- Phase 0 setup check.
-- Proves (1) the server is PostgreSQL 16 and (2) every table loaded with rows.
-- Run after schema.sql + load.sql.

\echo '=== server version (expect PostgreSQL 16.x) ==='
SELECT version();
SHOW server_version;

\echo ''
\echo '=== a couple of default settings (for the measurement report later) ==='
SHOW max_connections;
SHOW shared_buffers;

\echo ''
\echo '=== row counts per clinical table ==='
SET search_path TO clinical, public;
SELECT 'specialties' AS table_name, count(*) FROM specialties
UNION ALL SELECT 'departments', count(*) FROM departments
UNION ALL SELECT 'providers',   count(*) FROM providers
UNION ALL SELECT 'patients',    count(*) FROM patients
UNION ALL SELECT 'encounters',  count(*) FROM encounters
UNION ALL SELECT 'diagnoses',   count(*) FROM diagnoses
UNION ALL SELECT 'procedures',  count(*) FROM procedures
UNION ALL SELECT 'billing',     count(*) FROM billing
ORDER BY 1;
