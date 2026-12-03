# Part 2 — The reporting layer

A separate `reporting` schema on the same PostgreSQL 16 server. The clinical schema is read, never
written. This is the **"after"** half of the lab.

**If you read one file, read [`how_it_works.md`](how_it_works.md)** — the whole design explained in
plain language, no database background assumed.

| File | What it is |
|---|---|
| [`how_it_works.md`](how_it_works.md) | The design explained for a smart non-DBA: why the old way was slow, what was built, how it stays current, what to be careful about. |
| [`erd/`](erd/) | The diagrams. [`erd/source_schema.md`](erd/source_schema.md) is the clinical system as given; [`erd/target_design.md`](erd/target_design.md) is this design. Both have a `.drawio` file as the version of record. |
| [`ddl.sql`](ddl.sql) | The schema itself: 7 dimensions, 4 facts, 1 bridge, the refresh log, and every index. Runs top to bottom. |
| [`load_and_refresh.sql`](load_and_refresh.sql) | How data gets in and stays current: surrogate keys, the SCD-2 provider history, the pre-computed readmission flag, the four materialized marts, and `refresh_marts()`. |
| [`layer_queries.sql`](layer_queries.sql) | The same four questions, re-answered against this layer. Sub-millisecond at both scales. |

Run order is `ddl.sql` → `load_and_refresh.sql` → `layer_queries.sql`; the exact commands are in the
[root README](../README.md#4-part-2--the-after).

Why each design choice was made is in [`../03_decisions/`](../03_decisions/) — in particular what one
row of the central table means (ADR-001) and what was pre-computed (ADR-005).
