-- ============================================================================
-- layer_queries.sql — the four leadership questions, answered against the
-- REPORTING LAYER (the "after"). Compare with 01_diagnosis/baseline_queries.sql.
-- ----------------------------------------------------------------------------
-- The hard work was done once, at load/refresh time, into the materialized
-- marts. So each answer is now a tiny read of a pre-computed table — this is
-- where the <= 2s / <= 5s budget is won. Time these with:
--   EXPLAIN (ANALYZE, BUFFERS) <query>
-- ============================================================================

SET search_path TO reporting, public;

-- Q1. How busy is each specialty, month by month? (encounters + distinct patients
--     by visit type). Reads mart_specialty_month.
SELECT specialty_name, year, month, visit_type, encounters, distinct_patients
FROM mart_specialty_month
ORDER BY specialty_name, year, month, visit_type;

-- Q2. What conditions and treatments go together? (top diagnosis+procedure pairs)
--     Reads mart_dx_proc_combos (the many-to-many already resolved in the bridge).
SELECT icd10_code, icd10_description, cpt_code, cpt_description, co_occurrences
FROM mart_dx_proc_combos
ORDER BY co_occurrences DESC
LIMIT 50;

-- Q3. Which specialties keep readmitting patients? (30-day readmission rate)
--     Reads mart_readmission_by_specialty — the flag was precomputed at load, so
--     the O(n^2) scan that could not finish as-is is gone.
SELECT specialty_name, discharged_encounters, readmissions, readmission_rate_pct
FROM mart_readmission_by_specialty
ORDER BY readmission_rate_pct DESC NULLS LAST;

-- Q4. Where does the money come from? (billed + collected revenue by specialty/month)
--     Reads mart_revenue_specialty_month (duplicates excluded, orphans under 'Unknown').
SELECT specialty_name, year, month, billed_revenue, collected_revenue, bills
FROM mart_revenue_specialty_month
ORDER BY specialty_name, year, month;
