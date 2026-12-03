# HealthTech Analytics — reporting layer lab (DE04 / M-04)

Build a separate PostgreSQL reporting layer so leadership's four questions answer in
seconds, without ever touching the clinical database. See `CLAUDE.md` for the full
context and `PLAN.md` for the step-by-step plan.

## Repository layout

```
.
├── CLAUDE.md               project brief + working notes (source of truth)
├── PLAN.md                 the implementation plan, phase by phase
├── templates.md            house formats the deliverables are graded against
├── docker-compose.yml      local PostgreSQL 16 (recreated — not in the bundle)
├── .env.example            copy to .env, set the DB password
├── source/                 the clinical extract, AS GIVEN — never edited
│   ├── schema.sql          the clinical system's schema (no FKs, no indexes)
│   ├── load.sql            \copy loader + ANALYZE + row counts
│   └── data/               the 8 CSVs (the sample; gitignored)
├── tools/
│   └── scale_up.py         grows the sample to default & 3× scale (we build this)
├── setup/
│   └── check_setup.sql     Phase 0: confirm PG16 + row counts
├── 01_diagnosis/           Part 1: as-is timings + profiling + findings
│   └── profiling/          the data-quality checks (see profiling_checklist.md)
├── 02_reporting_layer/     Part 2: ERD, DDL, load/refresh, re-answers
│   └── erd/
├── 03_decisions/           Part 3: ADRs + NoSQL memo
│   └── decisions/
├── 04_writeup/             data_findings.md, client_memo.md, measurement_report.md
└── 05_improvement/         Part 5: the one improvement, built
```

## How to run (Phase 0)

From the repo root, in PowerShell:

```powershell
Set-Content -Path .env -Value "POSTGRES_PASSWORD=healthtech" -Encoding utf8
```
```powershell
docker compose up -d
```
```powershell
docker compose exec -w /work/source db psql -U postgres -v ON_ERROR_STOP=1 -f schema.sql
```
```powershell
docker compose exec -w /work/source db psql -U postgres -v ON_ERROR_STOP=1 -f load.sql
```
```powershell
docker compose exec -w /work db psql -U postgres -f setup/check_setup.sql
```

Open an interactive psql session with:

```powershell
docker compose exec db psql -U postgres
```

The clinical schema loads into database `postgres`, schema `clinical`.

## Scaled data (for the timings)

The sample is too small for a slow design to show. `tools/scale_up.py` grows it, keeping
the same structure and the same kinds of planted problems. We time the four questions at
**default scale (factor 4 ≈ production)** and **3× (factor 12)**, each in its own database.

> **Pause OneDrive sync first** — the scaled CSVs are hundreds of MB and are gitignored;
> there's no reason to upload them.

Generate (writes CSVs under `source/scaled1x/data` and `source/scaled3x/data`):
```powershell
python tools/scale_up.py --factor 4  --out source/scaled1x/data
python tools/scale_up.py --factor 12 --out source/scaled3x/data
```

Load each into its own database (reuses the same `schema.sql` + `load.sql`; `\copy` reads
the `data/` folder next to the `-w` directory):
```powershell
docker compose exec db createdb -U postgres scaled1x
docker compose exec -w /work/source/scaled1x db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f /work/source/schema.sql
docker compose exec -w /work/source/scaled1x db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f /work/source/load.sql
```
Repeat with `scaled3x` for the 3× database.

## Full run order (reproduce every result)

After Phase 0 and the scaled databases exist, everything else runs against `scaled1x` (default
scale) and `scaled3x` (3×). Replace `-d scaled1x` with `-d scaled3x` to reproduce the 3× numbers.

**Part 1 — Diagnose (the "before").** Prove the pain and find the data faults.
```powershell
# profiling dashboard (one row per data-quality check)
docker compose exec -w /work db psql -U postgres -d scaled1x -f 01_diagnosis/profiling/integrity_checks.sql
# time the four questions against the RAW clinical schema (see as_is_queries.sql for each)
#   -> captured in evidence/as_is/ ; Q3 does not finish (that is the point)
```
Findings are written up in `04_writeup/data_findings.md`; timings in `04_writeup/measurement_report.md`.

**Part 2 — Build (the "after").** Create the reporting layer, load it, answer the four questions fast.
```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f 02_reporting_layer/ddl.sql
docker compose exec -w /work db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f 02_reporting_layer/load_and_refresh.sql
# re-answer + time the four questions (now sub-millisecond):
docker compose exec -w /work db psql -U postgres -d scaled1x -f 02_reporting_layer/layer_queries.sql
# refresh the saved answers on demand (runs nightly in production; self-logs to
# refresh_log, which ddl.sql creates -- so the Part 5 monitor below always has data):
docker compose exec -w /work db psql -U postgres -d scaled1x -c "CALL reporting.refresh_marts();"
```
The layer is explained for a non-DBA in `02_reporting_layer/how_it_works.md`; the design is in
`02_reporting_layer/erd/` (Lucidchart PNGs + Mermaid). Design rationale is in `03_decisions/`.

**Part 5 — Improvement.** The two stateful pieces (the `refresh_log` table and the self-logging
`refresh_marts()` procedure) are already live after Part 2 above — they're part of the base build on
purpose, so a normal rebuild can never silently lose them. This step adds the two read-only pieces
your team actually looks at:
```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f 05_improvement/refresh_monitor.sql
docker compose exec -w /work db psql -U postgres -d scaled1x -c "SELECT * FROM reporting.v_data_health;"
docker compose exec -w /work db psql -U postgres -d scaled1x -c "SELECT reporting.data_health_summary();"
```

## The deliverables (what to read)

1. **Diagnosis** — `04_writeup/data_findings.md` (ranked faults), `04_writeup/measurement_report.md`
   (before/after timings), `01_diagnosis/` (queries + profiling).
2. **Reporting layer** — `02_reporting_layer/` (ERDs, DDL, load/refresh, queries, how-it-works).
3. **Decisions** — `03_decisions/decisions/ADR-00*.md` + `03_decisions/nosql_memo.md`.
4. **Client memo** — `04_writeup/client_memo.md` (one page, for Dr. Mensah).
5. **Improvement** — `05_improvement/` (data-freshness monitor + write-up).

All raw proof is in `evidence/`.
