# HealthTech Analytics — reporting layer lab (DE04 / M-04)

A separate PostgreSQL reporting layer so hospital leadership's four questions answer in under a
second, without ever touching the clinical database that runs patient care.

**The result, in one line:** the slowest question could not finish at all against the clinical
schema (over 120 seconds, abandoned). All four now answer in **under a millisecond** — warm medians
of 0.05–0.43 ms at default scale and 0.05–0.72 ms at 3× it — against a committed budget of 2 s and
5 s.

> All timings are measured on data produced by my own `tools/scale_up.py`, because the bundle did
> not ship one. See [What the bundle did not ship](#what-the-bundle-did-not-ship).

---

## Start here — where everything is

| # | Deliverable | Read this | Then this |
|---|---|---|---|
| 1 | **Diagnosis** — what's wrong and what it costs | [`04_writeup/data_findings.md`](04_writeup/data_findings.md) — 10 findings ranked by risk | [`04_writeup/measurement_report.md`](04_writeup/measurement_report.md) — before/after timings |
| 2 | **Reporting layer** — the thing that was built | [`02_reporting_layer/how_it_works.md`](02_reporting_layer/how_it_works.md) — plain language, no DB background | [`02_reporting_layer/erd/target_design.md`](02_reporting_layer/erd/target_design.md) — the design + ERD |
| 3 | **Decisions** — every judgement call, defended | [`03_decisions/decisions/`](03_decisions/decisions/) — ADR-001…005 | [`03_decisions/nosql_memo.md`](03_decisions/nosql_memo.md) — why not MongoDB |
| 4 | **Client memo** — one page for Dr. Mensah | [`04_writeup/client_memo.md`](04_writeup/client_memo.md) | — |
| 5 | **Improvement** — beyond the brief, built | [`05_improvement/improvement.md`](05_improvement/improvement.md) — a data-freshness monitor | [`05_improvement/refresh_monitor.sql`](05_improvement/refresh_monitor.sql) |

**For a walk-through of each problem and its fix** — what was wrong, what it cost, what changed,
and the numbers either side — see [`docs/performance-reports/`](docs/performance-reports/). One
short record per fix, written for reading aloud.

Raw proof for every number — query output, plans, timings — is in [`evidence/`](evidence/).
Each numbered folder has its own `README.md` saying what is in it and in what order to read it.

**If you only read two things:** [`04_writeup/client_memo.md`](04_writeup/client_memo.md) for what
it means to the client, and [`04_writeup/measurement_report.md`](04_writeup/measurement_report.md)
for the evidence behind it.

---

## The four questions, before and after

Median of warm runs at default scale (×4). Full method and the 3× figures are in the
[measurement report](04_writeup/measurement_report.md).

| Question | Clinical schema, as-is | Reporting layer | Budget ≤ 2 s |
|---|---|---|---|
| Q1 — how busy is each specialty, by month? | 2.07 s | 0.43 ms | Yes |
| Q2 — what conditions & treatments go together? | 1.66 s | 0.19 ms | Yes |
| Q3 — which specialties keep readmitting? | **did not finish (> 120 s)** | 0.05 ms | Yes |
| Q4 — where does the money come from? | 0.56 s | 0.19 ms | Yes |

The saved answers grow with the **calendar**, not with the number of visits: tripling the visits
inside the same two years left them exactly the same size, which is why they stay instant at 3×.
Each new month adds a few dozen rows — about 39 for Q1 and 13 for Q4. Only the nightly refresh gets
longer with volume: 2.83 s → 5.00 s.

---

## Repository layout

```
.
├── README.md                     you are here — the index
├── templates.md                  house formats the deliverables follow
├── docker-compose.yml            local PostgreSQL 16 (rebuilt — see note below)
├── .env.example                  copy to .env, set the DB password (rebuilt)
├── requirements.txt              Python deps for scale_up.py + the profiling notebook
│
├── source/                       the clinical extract, AS GIVEN — never edited
│   ├── schema.sql                the clinical schema (no FKs, no indexes)
│   ├── load.sql                  \copy loader + ANALYZE + row counts
│   └── data/                     the 8 CSVs (gitignored — large)
├── setup/
│   └── check_setup.sql           confirm PostgreSQL 16 + row counts
├── tools/
│   ├── scale_up.py               grows the sample to default and 3× scale
│   ├── erd_drawio.py             shared ERD layout engine
│   ├── make_erd.py               -> erd/target_design.drawio
│   └── make_source_erd.py        -> erd/source_schema.drawio
│
├── 01_diagnosis/                 Part 1 — prove the pain, find the faults
│   ├── baseline_queries.sql      the four questions against the raw schema
│   └── profiling/                9-dimension data-quality pass
├── 02_reporting_layer/           Part 2 — the layer itself
│   ├── erd/                      source + target ERDs (draw.io, Mermaid, PNG)
│   ├── ddl.sql                   the reporting schema
│   ├── load_and_refresh.sql      load logic, marts, refresh procedure
│   ├── layer_queries.sql         the four questions, re-answered
│   └── how_it_works.md           explained for a non-DBA
├── 03_decisions/                 Part 3 — ADRs + the NoSQL memo
├── 04_writeup/                   Part 4 — findings, client memo, measurements
├── 05_improvement/               Part 5 — the data-freshness monitor
├── docs/performance-reports/     fix records: before -> what changed -> after
└── evidence/                     raw proof: as_is/, profiling/, reporting_layer/, improvement/
```

---

## What the bundle did not ship

The brief describes a bundle containing `docker-compose.yml`, `.env.example`, `README.md` and
`scale_up.py`. **The extract I received contained only `source/` — the schema, the load script and
the CSVs.** The rest is my own work, which matters when reading the timings:

| Expected from the bundle | What I did |
|---|---|
| `docker-compose.yml`, `.env.example`, `README.md` | Rebuilt from the brief's description: PostgreSQL 16, default settings, password from `.env`, repo mounted at `/work`. |
| `scale_up.py` | **Built from scratch** ([`tools/scale_up.py`](tools/scale_up.py)), confirmed with the instructor as my responsibility. It takes a `--factor`, reads `source/data/*.csv`, and writes scaled CSVs with the same structure and the same *kinds* of planted problems, deterministically from a fixed seed. |

Every timing in this repo is measured on data produced by **my** scaler, not a supplied one. The
`scaled1x` database holds 554,752 encounters, which matches the brief's "about half a million
encounters over two years" — so default scale really is production scale. This is recorded again in
the measurement report's caveats.

---

## Reproducing every result

**Platform.** Written and tested on Windows 11 with PowerShell and Docker Desktop. Docker Desktop
must be running. Every command is a single `docker compose` or `python` call, so it runs unchanged
from bash on macOS or Linux, with one exception noted in step 1. Python 3 is needed for
`tools/scale_up.py` (standard library only) and for the profiling notebook (`requirements.txt`).
Run everything from the repo root.

### 1. Start the database and load the clinical extract

Create your local `.env` from the template, then open it and replace `change_me` with a password
of your choice. `.env` is gitignored, so the password never leaves your machine.

```powershell
Copy-Item .env.example .env
```

(On bash: `cp .env.example .env`.)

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

The clinical schema loads into database `postgres`, schema `clinical`. For an interactive session:

```powershell
docker compose exec db psql -U postgres
```

### 2. Build the scaled databases (needed for every timing)

The shipped sample is too small for a slow design to show its slowness, so all timings are reported
at **default scale (factor 4 ≈ production)** and **3× (factor 12)**, each in its own database.

```powershell
python tools/scale_up.py --factor 4  --out source/scaled1x/data
```

```powershell
python tools/scale_up.py --factor 12 --out source/scaled3x/data
```

```powershell
docker compose exec db createdb -U postgres scaled1x
```

```powershell
docker compose exec -w /work/source/scaled1x db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f /work/source/schema.sql
```

```powershell
docker compose exec -w /work/source/scaled1x db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f /work/source/load.sql
```

Then the same three steps for the 3× database:

```powershell
docker compose exec db createdb -U postgres scaled3x
```

```powershell
docker compose exec -w /work/source/scaled3x db psql -U postgres -d scaled3x -v ON_ERROR_STOP=1 -f /work/source/schema.sql
```

```powershell
docker compose exec -w /work/source/scaled3x db psql -U postgres -d scaled3x -v ON_ERROR_STOP=1 -f /work/source/load.sql
```

### 3. Part 1 — the "before"

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -f 01_diagnosis/profiling/integrity_checks.sql
```

The four baseline questions are in [`01_diagnosis/baseline_queries.sql`](01_diagnosis/baseline_queries.sql),
timed one at a time; output is captured in [`evidence/as_is/`](evidence/as_is/). **Q3 does not
finish — that is the finding, not a failure to run it.**

### 4. Part 2 — the "after"

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f 02_reporting_layer/ddl.sql
```

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f 02_reporting_layer/load_and_refresh.sql
```

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -f 02_reporting_layer/layer_queries.sql
```

The saved answers are populated when `load_and_refresh.sql` creates them, so the queries above
work straight away. After the clinical data changes, refresh them before querying, or they will
show the previous answer. The refresh self-logs to `refresh_log`, which the Part 5 monitor reads:

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -c "CALL reporting.refresh_marts();"
```

**Scheduling is out of scope for this lab.** The design calls for one nightly run of that command
at about 02:00, after the day's data arrives. Wiring it to a scheduler belongs to the client's
infrastructure team, and the brief rules out new products. Any scheduler that can run a command will
do: Windows Task Scheduler, or cron on Linux, for example
`0 2 * * * docker compose -f /path/to/docker-compose.yml exec -T db psql -U postgres -d scaled1x -c "CALL reporting.refresh_marts();"`.
No scheduler is configured in this repo. What happens when a refresh fails is described in
[`02_reporting_layer/README.md`](02_reporting_layer/README.md#what-happens-when-a-refresh-fails).

### 5. Part 5 — the improvement

**Prerequisite:** step 4 must have run. Part 5 reads the `refresh_log` table (created by `ddl.sql`)
and the self-logging `refresh_marts()` procedure (created by `load_and_refresh.sql`). It will fail
with "relation does not exist" if run first.

The two stateful pieces — the `refresh_log` table and the self-logging `refresh_marts()` procedure
— are already live after step 4, deliberately part of the base build so a routine rebuild cannot
silently lose them. This adds the two read-only pieces the team actually looks at:

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -v ON_ERROR_STOP=1 -f 05_improvement/refresh_monitor.sql
```

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -c "SELECT * FROM reporting.v_data_health;"
```

```powershell
docker compose exec -w /work db psql -U postgres -d scaled1x -c "SELECT reporting.data_health_summary();"
```

### Regenerating the ERDs

```powershell
python tools/make_erd.py; python tools/make_source_erd.py
```

---

## Troubleshooting

- **OneDrive (or another sync client) slows or locks files.** The scaled CSVs run to hundreds of
  MB and are gitignored, so there is no reason to sync them. Pause sync while running
  `tools/scale_up.py`.
- **"could not resize shared memory segment".** Docker's default `/dev/shm` is 64 MB, too small for
  parallel queries at scale. `docker-compose.yml` sets `shm_size: 1gb`; if you changed it, restore it.
- **Evidence captures look garbled.** Windows PowerShell 5.1 writes `Out-File` and `>` as UTF-16. To
  capture new evidence as clean UTF-8, redirect *inside* the container instead — see
  [`evidence/README.md`](evidence/README.md).

---

## The hard constraints this work respects

1. **PostgreSQL only.** The reporting layer is a separate `reporting` schema on the same server.
2. **The clinical schema is never touched** — only read. No indexes were added to it, nothing was
   altered. Nothing built here can slow patient care.
3. **Provider department history is tracked from now on** (slowly-changing dimension, Type 2), so a
   report about March shows where a provider worked *in March*.
4. **Recoverable history is stated honestly**, with evidence and its limits — see
   [ADR-004](03_decisions/decisions/ADR-004-provider-history-scd2.md).
