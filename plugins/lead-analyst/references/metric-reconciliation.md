# Metric reconciliation input format

Run with Python 3.10 or newer. Resolve the script path from the installed skill.

```sh
python3 /path/to/lead-analyst/scripts/reconcile_metrics.py \
  --spec comparison.json --left actual.csv --right plan.csv > reconciliation.json
```

Use one spec for one metric and comparison grain. Both sides need a source
reference, vintage, and scope. Fill the scope from the two source definitions.
Use an explicit value such as `none` when a field genuinely does not apply.

```json
{
  "keys": ["month", "region"],
  "kind": "rate",
  "absolute_tolerance": "0.005",
  "left": {
    "source": "Monthly activation export",
    "vintage": "2025-05-08",
    "scope": {
      "metric": "activation_within_7_days",
      "definition_version": "1",
      "unit": "fraction",
      "grain": "one row per signup month and region",
      "population": "eligible new users",
      "coverage": "all signup channels",
      "calendar": "UTC Gregorian",
      "time_basis": "signup month",
      "measurement_basis": "observed outcome definition",
      "attribution_policy": "none",
      "observation_window": "7 days after signup, fully observed",
      "segment_basis": "region at signup"
    }
  },
  "right": {
    "source": "Approved activation plan",
    "vintage": "2025-03-15",
    "scope": {
      "metric": "activation_within_7_days",
      "definition_version": "1",
      "unit": "fraction",
      "grain": "one row per signup month and region",
      "population": "eligible new users",
      "coverage": "all signup channels",
      "calendar": "UTC Gregorian",
      "time_basis": "signup month",
      "measurement_basis": "observed outcome definition",
      "attribution_policy": "none",
      "observation_window": "7 days after signup, fully observed",
      "segment_basis": "region at signup"
    }
  }
}
```

For a plan, document whether the planned outcome uses the same measurement
definition as the actual. Include each source's role in its label and record its
vintage separately.
Credited outcomes and experimental effects use distinct measurement bases.

`actual.csv`

```csv
month,region,status,numerator,denominator
2025-04,North,available,30,100
2025-04,South,unavailable,,
```

`plan.csv`

```csv
month,region,status,numerator,denominator
2025-04,North,available,32,100
2025-04,South,available,18,60
```

North has a gap of `-0.02` (minus two percentage points). South has an unavailable
actual and an empty gap. If the plan covered only one signup channel, both gaps
would be suppressed and the coverage difference would appear in the report.

For `"kind": "value"`, supply a `value` column and set the unit to the shared
unit, such as `users` or `USD`. A rate uses a positive denominator and fraction
units. Set the absolute tolerance in the declared unit and use a decimal
string. For example, `0.005` in fraction units is half a percentage point.

Supported input statuses are `available`, `provisional`, `immature`,
`unavailable`, `not_applicable`, and `failed`. Leave numeric fields empty
for any status other than `available`. The comparison retains all keys and
marks absent rows as `missing_row`. It rejects blank and duplicate keys.

The JSON contains side-by-side values, scope differences, and per-row statuses.
Numbers are serialized as decimal strings. Repeating decimals are rounded for
display, and rate tolerances are checked against the exact ratios. Deltas are left minus right and
are computed only for rows with compatible scopes and two available values.
The command exits 0 when a report is produced. Inspect its `status` and
`counts` for the analytical outcome. Input errors exit 1. The report compares
at the supplied grain, so prepare any portfolio total as its own reconciliation.
