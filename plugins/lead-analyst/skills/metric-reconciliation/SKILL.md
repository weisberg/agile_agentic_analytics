---
name: metric-reconciliation
description: >
  Use when two reports disagree, a KPI needs reconciliation across sources, or
  actuals need to be compared with a plan, forecast vintage, or prior methodology.
  Align population, coverage, calendar, attribution, and observation windows
  before computing gaps. Identify missing slices and preserve unresolved residuals.
disable-model-invocation: false
---

# Metric Reconciliation

## Contract

Reconcile two extracts of a single metric at a declared grain. Use each source's
definition and as-of date to establish whether the comparison is valid.

## Workflow

1. Identify the decision, intended comparison grain, and reference source. Trace
   each extract back to its query, export, or report and record its version or
   as-of date. Use `metric-contract` or `metric-lineage` to resolve unclear fields.
2. Write down both measurement scopes. Distinguish the reporting period,
   attribution lookback, and outcome observation horizon. Use the same canonical
   wording for verified equivalents and record the mapping. A scope label is a
   claim to substantiate. If a material field is unknown, obtain the definition
   or report the comparison as unresolved.
3. Export one row per comparison key per side. Before aggregating, check join
   fanout and confirm whether channel or segment memberships overlap. Recompute
   distinct counts at the requested grain and carry numerator and denominator
   for rates. Label unavailable or immature rows explicitly.
4. Run `../../scripts/reconcile_metrics.py` with the two CSVs and a comparison
   specification. See [input format and example](../../references/metric-reconciliation.md).
   Review scope differences and row status before using a delta. Record the
   output as `metric-reconciliation.json` in the analysis workspace.
5. For a known scope change, rerun one side on a verified common basis. If a
   bridge is needed, start from the old published value and change one documented
   rule at a time using intermediate reruns. Show each signed adjustment, its
   source, and the unexplained residual. State the adjustment order because
   interacting rules can change individual contributions. Keep unmatched slices
   and unverified bridge components visible.

## Output Format

Return the JSON comparison and report the decision, scope and vintages,
comparable gaps, suppressed comparisons, and each material discrepancy's owner
and next check.

## Anti-Patterns

- Filling a missing observation with zero or reporting an immature cohort as complete.
- Comparing different attribution methods without a common-basis rerun.
- Treating numerical agreement as source certification or evidence of causality.
