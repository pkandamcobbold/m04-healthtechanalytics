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
