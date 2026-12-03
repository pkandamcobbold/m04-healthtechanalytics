#!/usr/bin/env python3
"""
make_erd.py — generate the TARGET reporting-layer ERD as a draw.io file.

Run:  python tools/make_erd.py
Out:  02_reporting_layer/erd/target_design.drawio

This file is only the data: the tables, their columns, and the relationships.
The channel layout, the geometry and the crow's-foot notation live in
tools/erd_drawio.py — read that for how the diagram is built and why.
"""

import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from erd_drawio import build  # noqa: E402

C_FACT = ("#dae8fc", "#6c8ebf")
C_DIM = ("#d5e8d4", "#82b366")
C_SCD = ("#fff2cc", "#d6b656")
C_BRIDGE = ("#ffe6cc", "#d79b00")

# id: (title, subtitle, colour, [(key marker, "name : type"), ...])
T = {
    "fe": ("fact_encounter", "grain: one encounter (ADR-001)", C_FACT, [
        ("PK", "encounter_key : integer"),
        ("FK", "patient_key : bigint"),
        ("FK", "provider_key : bigint"),
        ("FK", "specialty_key : integer (derived)"),
        ("FK", "department_key : integer"),
        ("FK", "admission_date_key : integer"),
        ("FK", "discharge_date_key : integer NULL"),
        ("", "visit_type : text"),
        ("", "length_of_stay_days : integer"),
        ("", "readmitted_30d : boolean (precomputed)"),
        ("", "days_to_next_admission : integer"),
        ("", "encounter_count : integer"),
    ]),
    "fb": ("fact_billing", "grain: one bill line", C_FACT, [
        ("PK", "billing_key : integer"),
        ("FK", "encounter_key : integer"),
        ("FK", "patient_key : bigint"),
        ("FK", "specialty_key : integer"),
        ("FK", "billed_date_key : integer"),
        ("", "payer_type : text"),
        ("", "charge_amount : numeric(12,2)"),
        ("", "paid_amount : numeric(12,2)"),
        ("", "is_duplicate : boolean"),
    ]),
    "fdx": ("fact_diagnosis", "grain: one diagnosis line", C_FACT, [
        ("PK", "diagnosis_key : integer"),
        ("FK", "encounter_key : integer"),
        ("FK", "icd_key : integer"),
        ("FK", "diagnosed_date_key : integer"),
        ("", "is_primary : boolean"),
    ]),
    "fpr": ("fact_procedure", "grain: one procedure line", C_FACT, [
        ("PK", "procedure_key : integer"),
        ("FK", "encounter_key : integer"),
        ("FK", "cpt_key : integer"),
        ("FK", "provider_key : bigint"),
        ("FK", "performed_date_key : integer"),
    ]),
    "bdp": ("bridge_dx_proc", "grain: one dx+proc pair per encounter", C_BRIDGE, [
        ("PK", "bridge_key : bigint"),
        ("FK", "encounter_key : integer"),
        ("FK", "icd_key : integer"),
        ("FK", "cpt_key : integer"),
        ("", "pair_count : integer"),
    ]),
    "dp": ("dim_patient", None, C_DIM, [
        ("PK", "patient_key : bigint"),
        ("", "patient_id : integer NOT NULL"),
        ("", "master_patient_key : bigint → patient_key (F-05, not enforced)"),
        ("", "first_name : text"),
        ("", "last_name : text"),
        ("", "date_of_birth : date"),
        ("", "sex : char(1)  M / F / U"),
        ("", "city : text"),
        ("", "region : text"),
    ]),
    "dph": ("dim_provider_history", "SCD Type 2 — one row per time span", C_SCD, [
        ("PK", "provider_key : bigint"),
        ("", "provider_id : integer NOT NULL"),
        ("", "full_name : text"),
        ("", "npi : text"),
        ("FK", "specialty_key : integer NOT NULL"),
        ("FK", "department_key : integer NOT NULL"),
        ("", "effective_from : date NOT NULL"),
        ("", "effective_to : date NOT NULL"),
        ("", "is_current : boolean NOT NULL"),
    ]),
    "dsp": ("dim_specialty", None, C_DIM, [
        ("PK", "specialty_key : integer"),
        ("", "specialty_id : integer NOT NULL"),
        ("", "specialty_name : text"),
    ]),
    "ddep": ("dim_department", None, C_DIM, [
        ("PK", "department_key : integer"),
        ("", "department_id : integer NOT NULL"),
        ("", "department_name : text"),
        ("", "hospital_id : integer"),
        ("", "hospital_name : text"),
    ]),
    "dd": ("dim_date", None, C_DIM, [
        ("PK", "date_key : integer (YYYYMMDD)"),
        ("", "full_date : date NOT NULL"),
        ("", "year : integer NOT NULL"),
        ("", "month : integer NOT NULL"),
        ("", "month_name : text"),
        ("", "quarter : integer"),
    ]),
    "dicd": ("dim_icd", None, C_DIM, [
        ("PK", "icd_key : integer"),
        ("", "icd10_code : text NOT NULL"),
        ("", "icd10_description : text"),
    ]),
    "dcpt": ("dim_cpt", None, C_DIM, [
        ("PK", "cpt_key : integer"),
        ("", "cpt_code : text NOT NULL"),
        ("", "cpt_description : text"),
    ]),
}

FACTS = ["fe", "fb", "fdx", "fpr", "bdp"]
DIMS = ["dp", "dph", "dsp", "ddep", "dd", "dicd", "dcpt"]

# (src table, src row, dst table, dst row, label, channel, parent end, dashed?)
# Every foreign key is NOT NULL -> ERmandOne ("exactly one"), except the one
# nullable key, discharge_date_key, which is ERzeroToOne and drawn dashed.
M, Z = "ERmandOne", "ERzeroToOne"
REL = [
    ("fe", 2, "dp", 1, "", "mid", M, False),
    ("fe", 3, "dph", 1, "version at admission", "mid", M, False),
    ("fe", 4, "dsp", 1, "derived (ADR-002)", "mid", M, False),
    ("fe", 5, "ddep", 1, "", "mid", M, False),
    ("fe", 6, "dd", 1, "admission", "mid", M, False),
    ("fe", 7, "dd", 1, "discharge", "mid", Z, True),
    ("fb", 3, "dp", 1, "", "mid", M, False),
    ("fb", 4, "dsp", 1, "", "mid", M, False),
    ("fb", 5, "dd", 1, "billed", "mid", M, False),
    ("fdx", 3, "dicd", 1, "", "mid", M, False),
    ("fdx", 4, "dd", 1, "diagnosed", "mid", M, False),
    ("fpr", 3, "dcpt", 1, "", "mid", M, False),
    ("fpr", 4, "dph", 1, "", "mid", M, False),
    ("fpr", 5, "dd", 1, "performed", "mid", M, False),
    ("bdp", 3, "dicd", 1, "", "mid", M, False),
    ("bdp", 4, "dcpt", 1, "", "mid", M, False),
    ("fb", 2, "fe", 1, "unknown member if orphan (F-03)", "left", M, False),
    ("fdx", 2, "fe", 1, "", "left", M, False),
    ("fpr", 2, "fe", 1, "", "left", M, False),
    ("bdp", 2, "fe", 1, "", "left", M, False),
    ("dph", 5, "dsp", 1, "", "right", M, False),
    ("dph", 6, "ddep", 1, "", "right", M, False),
]

NOTE = (
    "Reading a line, from the many end to the one end:&#xa;"
    "&#8226; circle + crow&#39;s foot = ZERO or many &#8212; a dimension row may have no facts at all "
    "(a date with no encounters, a code never used).&#xa;"
    "&#8226; double bar = EXACTLY one &#8212; the foreign key is NOT NULL, so every fact row has one, "
    "and only one, parent.&#xa;"
    "&#8226; bar + circle, dashed = ZERO or one &#8212; the foreign key is nullable "
    "(only discharge_date_key: an encounter may still be open).&#xa;"
    "Lines run only in the empty channels between the columns, so none crosses a table."
)

build(
    out="02_reporting_layer/erd/target_design.drawio",
    agent="make_erd.py",
    diagram_id="target-design",
    diagram_name="Target reporting layer",
    title="HealthTech — target reporting layer",
    subtitle="Separate `reporting` schema on PostgreSQL 16. Central fact grain = one encounter "
             "(ADR-001). The clinical schema is read-only to this layer.",
    tables=T, col_a=FACTS, col_b=DIMS,
    head_a=("FACTS", "#6c8ebf"), head_b=("DIMENSIONS", "#82b366"),
    rels=REL,
    legend=[(C_FACT, "Fact — a business event (one row = one of them)"),
            (C_DIM, "Dimension — descriptive lookup, shared across facts"),
            (C_SCD, "SCD Type 2 — keeps dated history instead of overwriting"),
            (C_BRIDGE, "Bridge — resolves the diagnosis-to-procedure many-to-many")],
    legend_note=NOTE,
    left_x=260, right_x=1300,
    left_lanes=[80, 122, 164, 206], mid_lane_0=620, mid_lane_step=42,
    right_lanes=[1690, 1732],
    page_w=1900, page_h=2000,
    emphasise="fe",
)
