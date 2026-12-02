#!/usr/bin/env python3
"""
scale_up.py  -  grow the HealthTech clinical sample to a larger, realistic size.

WHY THIS EXISTS
---------------
The sample CSVs are too small for a slow design to show its slowness. This script
multiplies the data by a --factor, keeping the SAME STRUCTURE and the SAME KINDS of
planted problems (orphans, duplicates, inconsistent codes, impossible values), so the
timings we report at scale are honest. It is deterministic: same input -> same output.

HOW IT WORKS
------------
The data is replicated `factor` times ("copies"). Each copy gets its own ID range so
nothing collides, and links are shifted consistently so the data's internal structure
is preserved:

  * Dimension tables (specialties, departments, providers) are written ONCE, unchanged.
    A hospital network's roster does not multiply just because there are more visits.

  * Transactional tables + patients (encounters, diagnoses, procedures, billing,
    patients) are written `factor` times. In copy c, every ID in a replicated "space"
    (patient / encounter / diagnosis / procedure / billing) is shifted by c * OFFSET.

  * A foreign key pointing at a REPLICATED table is shifted by the same offset as that
    table -> valid links stay valid, and ORPHANS STAY ORPHANS (a pointer to a patient
    that never existed, shifted, still points at nothing).

  * A foreign key pointing at a DIMENSION (provider_id, department_id, specialty_id) is
    left unchanged -> it still resolves to the same real provider/department/specialty,
    so faults like the encounter-vs-provider specialty mismatch, and the pre-upgrade
    empty department_id, survive untouched.

  * patients.last_name is suffixed per copy (e.g. "Mensah-1") so we do NOT manufacture
    millions of fake "same person twice" duplicates across copies. The duplicates that
    were PLANTED inside the sample still match within each copy, so that fault's rate is
    preserved.

Everything else is copied byte-for-byte, so value-level faults (sex = Female/F/2,
ICD "N18.3" vs "D571", negative charges, future dates) recur at the same rate.

USAGE
-----
    python tools/scale_up.py --factor 4
    python tools/scale_up.py --factor 12 --out source/data_scaled_3x

Then load the scaled CSVs the same way as the sample (schema.sql + a load that \\copy's
from the scaled folder) into a separate database for timing.
"""

import argparse
import csv
import pathlib
import shutil
import sys

# --- table shapes -----------------------------------------------------------------

# Dimension tables: written once, unchanged.
DIMENSIONS = ["specialties", "departments", "providers"]

# Replicated tables: {table: {column_index: id_space}}.
# Only the listed columns are ID columns to be shifted; everything else is copied as-is.
# (Columns not listed - provider_id, department_id, specialty_id - point at dimensions
#  and are intentionally left unchanged.)
REPLICATED = {
    "patients":   {0: "patient"},                      # patient_id
    "encounters": {0: "encounter", 1: "patient"},      # encounter_id, patient_id
    "diagnoses":  {0: "diagnosis", 1: "encounter"},    # diagnosis_id, encounter_id
    "procedures": {0: "procedure", 1: "encounter"},    # procedure_id, encounter_id
    "billing":    {0: "billing",   1: "encounter"},    # billing_id,   encounter_id
}

# Every column (table, index) that holds a value from a given ID space. Used to find the
# true maximum id per space so copy offsets never collide (even with out-of-range orphans).
SPACE_SOURCES = {
    "patient":   [("patients", 0),   ("encounters", 1)],
    "encounter": [("encounters", 0), ("diagnoses", 1), ("procedures", 1), ("billing", 1)],
    "diagnosis": [("diagnoses", 0)],
    "procedure": [("procedures", 0)],
    "billing":   [("billing", 0)],
}

PATIENTS_LASTNAME_IDX = 2  # patient_id, first_name, last_name, ...


def read_rows(path):
    """Yield (header, row_iterator) for a CSV, as lists of strings."""
    f = path.open(newline="", encoding="utf-8")
    reader = csv.reader(f)
    header = next(reader)
    return f, header, reader


def global_max_per_space(src):
    """One pass per space: the largest id seen in any column drawn from that space."""
    maxes = {}
    for space, sources in SPACE_SOURCES.items():
        m = 0
        for table, idx in sources:
            f, _, reader = read_rows(src / f"{table}.csv")
            try:
                for row in reader:
                    cell = row[idx]
                    if cell:  # skip empty (NULL) ids
                        v = int(cell)
                        if v > m:
                            m = v
            finally:
                f.close()
        maxes[space] = m
    return maxes


def offsets_from(maxes):
    """OFFSET per space = the next power of ten above the max id (keeps ids readable
    and guarantees copy ranges never overlap)."""
    return {space: 10 ** len(str(m)) for space, m in maxes.items()}


def shift(cell, delta):
    """Shift one id cell by delta; leave empty (NULL) cells empty."""
    if not cell:
        return cell
    return str(int(cell) + delta)


def write_dimension(src, out, table):
    shutil.copyfile(src / f"{table}.csv", out / f"{table}.csv")


def write_replicated(src, out, table, factor, offsets):
    id_cols = REPLICATED[table]
    is_patients = (table == "patients")
    src_path = src / f"{table}.csv"
    rows_out = 0

    with (out / f"{table}.csv").open("w", newline="", encoding="utf-8") as fout:
        writer = csv.writer(fout, lineterminator="\n")
        # header once
        f, header, _ = read_rows(src_path)
        f.close()
        writer.writerow(header)

        for c in range(factor):
            deltas = {idx: c * offsets[space] for idx, space in id_cols.items()}
            f, _, reader = read_rows(src_path)
            try:
                for row in reader:
                    for idx, delta in deltas.items():
                        if delta:
                            row[idx] = shift(row[idx], delta)
                    # keep each copy's patients distinct so we don't invent duplicates
                    if is_patients and c > 0 and row[PATIENTS_LASTNAME_IDX]:
                        row[PATIENTS_LASTNAME_IDX] = f"{row[PATIENTS_LASTNAME_IDX]}-{c}"
                    writer.writerow(row)
                    rows_out += 1
            finally:
                f.close()
    return rows_out


def main():
    ap = argparse.ArgumentParser(description="Grow the HealthTech clinical sample by a factor.")
    ap.add_argument("--factor", type=int, default=4,
                    help="number of copies (default 4 ~ production scale; use 12 for 3x).")
    ap.add_argument("--src", default="source/data", help="folder with the sample CSVs.")
    ap.add_argument("--out", default="source/data_scaled", help="folder to write scaled CSVs.")
    ap.add_argument("--seed", type=int, default=42,
                    help="reserved for future jitter; the current logic is deterministic.")
    args = ap.parse_args()

    src = pathlib.Path(args.src)
    out = pathlib.Path(args.out)
    if args.factor < 1:
        sys.exit("factor must be >= 1")
    if out.resolve() == src.resolve():
        sys.exit("refusing to write over the source data; choose a different --out")
    out.mkdir(parents=True, exist_ok=True)

    print(f"Scaling '{src}' x{args.factor} -> '{out}'")
    maxes = global_max_per_space(src)
    offsets = offsets_from(maxes)
    print("  id spaces (max -> per-copy offset):")
    for space in SPACE_SOURCES:
        print(f"    {space:10} max={maxes[space]:>10}  offset={offsets[space]:>12}")

    for table in DIMENSIONS:
        write_dimension(src, out, table)
        print(f"  {table:12} (dimension, copied once)")

    for table in REPLICATED:
        n = write_replicated(src, out, table, args.factor, offsets)
        print(f"  {table:12} {n:>10,} rows")

    print("Done.")


if __name__ == "__main__":
    main()
