#!/usr/bin/env python3
"""Compare two metric extracts at a declared grain without imputing missing values."""

from __future__ import annotations

import argparse
import csv
import json
from collections import Counter
from decimal import Decimal, DecimalException, localcontext
from fractions import Fraction
from pathlib import Path

SCOPE_FIELDS = (
    "metric",
    "definition_version",
    "unit",
    "grain",
    "population",
    "coverage",
    "calendar",
    "time_basis",
    "measurement_basis",
    "attribution_policy",
    "observation_window",
    "segment_basis",
)
AVAILABILITY = {
    "available",
    "provisional",
    "immature",
    "unavailable",
    "not_applicable",
    "failed",
}


def required_text(record, fields, label):
    if not isinstance(record, dict):
        raise TypeError(f"{label} must be an object")
    for field in fields:
        value = record.get(field)
        if not isinstance(value, str) or not value.strip():
            raise ValueError(f"{label}.{field} must be nonempty text")
    return {field: record[field].strip() for field in fields}


def finite_decimal(raw, label):
    try:
        value = Decimal(raw)
    except (DecimalException, TypeError):
        raise ValueError(f"{label} must be a finite decimal") from None
    if not value.is_finite():
        raise ValueError(f"{label} must be a finite decimal")
    return value


def compare_values(left, right, kind, tolerance):
    if kind == "rate":
        left_rate = Fraction(left["numerator"]) / Fraction(left["denominator"])
        right_rate = Fraction(right["numerator"]) / Fraction(right["denominator"])
        delta = left_rate - right_rate
        return abs(delta) <= tolerance, Decimal(delta.numerator) / Decimal(delta.denominator)
    # Use enough precision to retain the input scale for subtraction.
    left_value, right_value = left["value"], right["value"]
    with localcontext() as context:
        context.prec = (
            max(left_value.adjusted(), right_value.adjusted())
            - min(left_value.as_tuple().exponent, right_value.as_tuple().exponent)
            + 2
        )
        delta = left_value - right_value
        return delta.copy_abs() <= tolerance, delta


def load_extract(path, keys, kind):
    value_columns = ("value",) if kind == "value" else ("numerator", "denominator")
    required = {*keys, "status", *value_columns}
    rows = {}
    with path.open(encoding="utf-8-sig", newline="") as handle:
        reader = csv.DictReader(handle, strict=True)
        fields = reader.fieldnames or []
        if len(fields) != len(set(fields)) or not required.issubset(fields):
            raise ValueError(f"{path.name} requires unique headers including {sorted(required)}")
        for row in reader:
            label = f"{path.name}:{reader.line_num}"
            if None in row or None in row.values():
                raise ValueError(f"{label} does not match the header width")
            key = tuple(row[column].strip() for column in keys)
            if not all(key) or key in rows:
                raise ValueError(f"{label} has a blank or duplicate comparison key")
            status = row["status"].strip()
            if status not in AVAILABILITY:
                raise ValueError(f"{label} has unknown availability status {status!r}")

            result = {"status": status, "value": None}
            if status == "available":
                numbers = {column: finite_decimal(row[column], f"{label}.{column}") for column in value_columns}
                if kind == "rate":
                    if numbers["denominator"] <= 0:
                        raise ValueError(f"{label} requires a positive denominator for an available rate")
                    result["value"] = numbers["numerator"] / numbers["denominator"]
                    result.update(numbers)
                else:
                    result["value"] = numbers["value"]
            elif any(row[column].strip() for column in value_columns):
                raise ValueError(f"{label} must leave values blank for status {status!r}")
            rows[key] = result
    return rows


def reconcile(spec, left_path, right_path):
    if not isinstance(spec, dict):
        raise TypeError("comparison specification must be an object")
    keys = spec.get("keys")
    reserved = {"status", "value", "numerator", "denominator"}
    if (
        not isinstance(keys, list)
        or not keys
        or any(not isinstance(key, str) or not key.strip() or key in reserved for key in keys)
        or len(keys) != len(set(keys))
    ):
        raise ValueError("keys must be a nonempty list of unique comparison column names")
    kind = spec.get("kind")
    if kind not in ("value", "rate"):
        raise ValueError("kind must be value or rate")
    tolerance = spec.get("absolute_tolerance")
    if not isinstance(tolerance, str):
        raise TypeError("absolute_tolerance must be a decimal string")
    tolerance = finite_decimal(tolerance, "absolute_tolerance")
    if tolerance < 0:
        raise ValueError("absolute_tolerance cannot be negative")

    sides = {}
    for side in ("left", "right"):
        metadata = spec.get(side)
        source = required_text(metadata, ("source", "vintage"), side)
        scope = required_text(metadata.get("scope"), SCOPE_FIELDS, f"{side}.scope")
        if kind == "rate" and scope["unit"] != "fraction":
            raise ValueError(f"{side}.scope.unit must be fraction for rates")
        sides[side] = {**source, "scope": scope}

    left_scope, right_scope = (sides[side]["scope"] for side in ("left", "right"))
    differences = {
        field: {"left": left_scope[field], "right": right_scope[field]}
        for field in SCOPE_FIELDS
        if left_scope[field] != right_scope[field]
    }
    left = load_extract(left_path, keys, kind)
    right = load_extract(right_path, keys, kind)
    missing = {"status": "missing_row", "value": None}
    rows = []
    for key in sorted(left.keys() | right.keys()):
        left_row = left.get(key, missing)
        right_row = right.get(key, missing)
        delta = None
        if differences:
            status = "incompatible_scope"
        elif left_row["value"] is None or right_row["value"] is None:
            status = "insufficient_data"
        else:
            within_tolerance, delta = compare_values(left_row, right_row, kind, tolerance)
            status = "within_tolerance" if within_tolerance else "outside_tolerance"
        rows.append(
            {
                "key": dict(zip(keys, key)),
                "status": status,
                "left": left_row,
                "right": right_row,
                "left_minus_right": delta,
            }
        )
    counts = Counter(row["status"] for row in rows)
    if differences:
        status = "incompatible_scope"
    elif counts["outside_tolerance"]:
        status = "outside_tolerance"
    elif not rows or counts["insufficient_data"]:
        status = "insufficient_data"
    else:
        status = "within_tolerance"
    return {
        "schema_version": 1,
        "status": status,
        "kind": kind,
        "absolute_tolerance": tolerance,
        **sides,
        "scope_differences": differences,
        "counts": dict(sorted(counts.items())),
        "rows": rows,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--spec", type=Path, required=True)
    parser.add_argument("--left", type=Path, required=True)
    parser.add_argument("--right", type=Path, required=True)
    args = parser.parse_args()
    try:
        spec = json.loads(args.spec.read_text(encoding="utf-8"))
        report = reconcile(spec, args.left, args.right)
    except (OSError, TypeError, ValueError, csv.Error, DecimalException) as error:
        parser.exit(1, f"reconciliation error: {error}\n")
    print(json.dumps(report, indent=2, default=str))


if __name__ == "__main__":
    main()
