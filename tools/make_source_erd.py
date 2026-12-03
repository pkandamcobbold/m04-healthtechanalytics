#!/usr/bin/env python3
"""
make_source_erd.py — generate the SOURCE clinical-schema ERD as a draw.io file.

Run:  python tools/make_source_erd.py
Out:  02_reporting_layer/erd/source_schema.drawio

The clinical schema exactly as extracted (source/schema.sql), which is never
edited. Two things the diagram has to make obvious, because they are the whole
reason a reporting layer exists:

  * NO FOREIGN KEYS. Every relationship is intended but unenforced, so the
    parent end is ZERO-or-one, not "exactly one" -- orphans are counted, not
    hypothetical (F-03: 311 orphan bills; F-07: 95 + 240 orphan encounters).
    Every line is therefore dashed, and referencing columns are marked "ref"
    rather than "FK", because no foreign key exists to call them that.
  * NO INDEXES beyond the primary keys, so every analytical question is a full
    table scan -- which is why Q3 never finished.

Layout and notation live in tools/erd_drawio.py.
"""

import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from erd_drawio import build  # noqa: E402

C_TXN = ("#f8cecc", "#b85450")   # event tables: grow with activity, get scanned
C_REF = ("#fff2cc", "#d6b656")   # reference tables: small lookups

# id: (title, subtitle, colour, [(key marker, "name : type"), ...])
T = {
    "enc": ("encounters", "one row = one patient visit", C_TXN, [
        ("PK", "encounter_id : integer"),
        ("ref", "patient_id : integer"),
        ("ref", "provider_id : integer"),
        ("ref", "department_id : integer — added mid-window"),
        ("", "visit_type : text — outpatient|inpatient|emergency"),
        ("", "admission_date : date"),
        ("", "discharge_date : date — NULL if never closed (F-04)"),
        ("", "admission_source : text"),
        ("", "discharge_disposition : text"),
        ("ref", "specialty_id : integer — denormalised copy (F-01)"),
    ]),
    "dx": ("diagnoses", "one row = one diagnosis line", C_TXN, [
        ("PK", "diagnosis_id : integer"),
        ("ref", "encounter_id : integer"),
        ("", "icd10_code : text — hand-entered in >1 system"),
        ("", "icd10_description : text"),
        ("", "is_primary : boolean — >1 primary on 1,515 enc (F-09)"),
        ("", "diagnosed_at : date"),
    ]),
    "pr": ("procedures", "one row = one procedure line", C_TXN, [
        ("PK", "procedure_id : integer"),
        ("ref", "encounter_id : integer"),
        ("", "cpt_code : text"),
        ("", "cpt_description : text"),
        ("", "performed_at : date"),
        ("ref", "provider_id : integer"),
    ]),
    "bil": ("billing", "one row = one bill line", C_TXN, [
        ("PK", "billing_id : integer"),
        ("ref", "encounter_id : integer"),
        ("", "charge_amount : numeric(12,2) — 141 negative (F-06)"),
        ("", "payer_type : text"),
        ("", "billed_at : date"),
        ("", "paid_amount : numeric(12,2) — 577 > charge (F-08)"),
        ("", "payment_status : text"),
    ]),
    "pat": ("patients", None, C_REF, [
        ("PK", "patient_id : integer"),
        ("", "first_name : text"),
        ("", "last_name : text"),
        ("", "date_of_birth : date — 24 future / 70 pre-1900 (F-10)"),
        ("", "sex : text — free text, 9 spellings"),
        ("", "city : text"),
        ("", "region : text"),
        ("", "registered_at : date"),
    ]),
    "prov": ("providers", "CURRENT department only — no history kept", C_REF, [
        ("PK", "provider_id : integer"),
        ("", "full_name : text"),
        ("ref", "specialty_id : integer"),
        ("ref", "department_id : integer — overwritten on change"),
        ("", "npi : text"),
        ("", "active : boolean"),
        ("", "hired_at : date"),
    ]),
    "spec": ("specialties", None, C_REF, [
        ("PK", "specialty_id : integer"),
        ("", "specialty_name : text"),
    ]),
    "dept": ("departments", None, C_REF, [
        ("PK", "department_id : integer"),
        ("", "department_name : text"),
        ("", "hospital_id : integer"),
        ("", "hospital_name : text — repeated on every row"),
    ]),
}

TXN = ["enc", "dx", "pr", "bil"]
REF = ["pat", "prov", "spec", "dept"]

# (src, src row, dst, dst row, label, channel, parent end, dashed?)
# Parent end is ZERO-or-one for EVERY relationship: with no foreign key, a child
# may reference a parent that does not exist, and in this data it does.
Z = "ERzeroToOne"
REL = [
    ("enc", 2, "pat", 1, "no FK — 95 orphans (F-07)", "mid", Z, True),
    ("enc", 3, "prov", 1, "no FK — 240 orphans (F-07)", "mid", Z, True),
    ("enc", 4, "dept", 1, "no FK — 41% NULL before the upgrade", "mid", Z, True),
    ("enc", 10, "spec", 1, "no FK — disagrees with provider 1,397× (F-01)", "mid", Z, True),
    ("pr", 6, "prov", 1, "no FK", "mid", Z, True),
    ("dx", 2, "enc", 1, "no FK", "left", Z, True),
    ("pr", 2, "enc", 1, "no FK", "left", Z, True),
    ("bil", 2, "enc", 1, "no FK — 311 orphans, $636k (F-03)", "left", Z, True),
    ("prov", 3, "spec", 1, "no FK", "right", Z, True),
    ("prov", 4, "dept", 1, "no FK — current value only (ADR-004)", "right", Z, True),
]

NOTE = (
    "Nothing on this diagram is enforced. Every line is dashed because the schema declares "
    "NO foreign keys and NO indexes beyond the primary keys.&#xa;"
    "&#8226; ref = an INTENDED reference. The column holds a parent&#39;s id by convention only; "
    "nothing stops it pointing at a row that is not there.&#xa;"
    "&#8226; bar + circle = ZERO or one parent &#8212; not &#8220;exactly one&#8221;, because the "
    "orphans are counted, not hypothetical (F-03, F-07).&#xa;"
    "&#8226; circle + crow&#39;s foot = ZERO or many children.&#xa;"
    "&#8226; PK = primary key, the only thing this database actually guarantees.&#xa;"
    "Every analytical question must stitch these tables together at query time with no index to "
    "help, which is the slowness."
)

build(
    out="02_reporting_layer/erd/source_schema.drawio",
    agent="make_source_erd.py",
    diagram_id="source-schema",
    diagram_name="Source clinical schema (as given)",
    title="HealthTech — source clinical schema, as given",
    subtitle="source/schema.sql, never edited. No foreign keys, no indexes beyond the primary "
             "keys. This is the “before” picture the reporting layer is built to replace.",
    tables=T, col_a=TXN, col_b=REF,
    head_a=("TRANSACTION TABLES", "#b85450"), head_b=("REFERENCE TABLES", "#d6b656"),
    rels=REL,
    legend=[(C_TXN, "Transaction table — grows with activity; every report full-scans it"),
            (C_REF, "Reference table — small lookup, also unindexed beyond its primary key")],
    legend_note=NOTE,
    left_x=260, right_x=1150,
    left_lanes=[80, 122, 164], mid_lane_0=620, mid_lane_step=42,
    right_lanes=[1510, 1552],
    page_w=1900, page_h=1700,
    emphasise="enc",
    legend_h=200, note_h=110,
)
