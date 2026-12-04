# Evidence

Raw, re-runnable proof behind every claim in the write-ups. These files are **committed**
(small text) — they're the evidence the rubric asks for ("measurement shown").

## Layout

```
evidence/
├── as_is/            Part 1a — the 4 questions timed against the RAW clinical schema
│                     (the "before" numbers). Naming: q<N>_<database>.txt
│                     e.g. q1_scaled1x.txt, q1_scaled3x.txt
├── profiling/        Part 1b — integrity_checks.sql runs, notebook exports
│                     e.g. integrity_checks_scaled1x.txt
└── reporting_layer/  Part 2/3 — the 4 questions re-timed against the reporting layer
                      (the "after" numbers)
```

## Naming convention

`<question-or-check>_<database>.txt` — database is `sample` (db `postgres`),
`scaled1x` (×4), or `scaled3x` (×12).

## Encoding: every file here is plain UTF-8

Windows PowerShell 5.1 writes `Out-File` and `>` as **UTF-16**, and `Out-File -Encoding utf8` adds
a byte-order mark. Both read as garbage outside Windows. Every capture in this folder has been
converted to plain UTF-8 without a byte-order mark; the conversion changes the bytes, never the text.

To capture **new** evidence cleanly — and to catch error messages, which go to a separate stream
that `Out-File` silently drops — redirect **inside** the container instead. The repo is mounted at
`/work`, so the file lands in the repo:

```powershell
docker compose exec -T db sh -c "psql -U postgres -d scaled1x -f /work/01_diagnosis/baseline_queries.sql > /work/evidence/as_is/example.txt 2>&1"
```

## How to capture evidence (PowerShell)

`Tee-Object` shows output on screen *and* writes it to a file. **It overwrites by
default**, so to keep several warm runs in one file, loop and let the whole stream flow
into a single `Tee-Object`:

**Warm runs** (3 labelled runs → one file):
```powershell
1..3 | % { "=== warm run $_ ==="; docker compose exec -w /work db psql -U postgres -d scaled1x -c "EXPLAIN (ANALYZE, BUFFERS) <query>" } | Tee-Object -FilePath evidence/as_is/q1_scaled1x.txt
```

**Cold run** (restart first, then one run → a separate `_cold` file):
```powershell
docker compose restart db
docker compose exec -w /work db psql -U postgres -d scaled1x -c "EXPLAIN (ANALYZE, BUFFERS) <query>" | Tee-Object -FilePath evidence/as_is/q1_scaled1x_cold.txt
```

The bottom `Execution Time` line of each run is the headline number; the plan above it
(Seq Scan? Sort spilling to disk? HashAggregate?) is the *why*. Report the **median** of
the warm runs plus the single cold run.
