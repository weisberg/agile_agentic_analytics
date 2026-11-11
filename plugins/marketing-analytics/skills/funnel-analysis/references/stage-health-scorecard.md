# Stage Health Scorecard

Use this path for recurring monitoring when counts come from separate
platforms or represent different populations. An aggregate feed can support
its own stage metric when its definition and coverage are known.

1. **Start with the operating decision.** Record the audience, cadence, and
   growth or retention lever the review can change. Define the stage metrics
   against that objective. For a campaign to existing users, repeat use or
   renewal may be the intended outcome.
2. **Inventory each metric.** Record source and version, reporting period,
   unit, grain, eligible population, coverage, metric definition, and
   observation cutoff. Identify whether the figure is observed or credited
   under an attribution rule. Name the reviewer and the evidence needed to
   add any unavailable stage.
3. **Assess availability.** Distinguish `available`, `provisional`, `immature`,
   `unavailable`, `not_applicable`, and `failed`. A zero requires a complete
   measurement that returned zero. Report aggregate source limitations,
   such as channels without identity-level data. Keep unavailable values
   blank and label any provisional estimates.
4. **Compare within each stage.** Report period changes only when the period
   duration, coverage, definition, population, and maturity support the
   comparison. If those changed, restate on a common basis when supported or
   show both values with a methodology note. Derive a stage's own rate only
   from its verified numerator and eligible denominator. Recompute distinct
   counts over the requested period; adding counts from overlapping sources
   can duplicate the same people or outcomes.
5. **Hand off the review.** Record the metric change, plausible drivers, the
   next check, and its owner. Treat movements across adjacent stages as leads
   for investigation. Conversion, drop-off, bottleneck ranks, and revenue
   scenarios from the linked journey scripts require linked event data.

Write `workspace/analysis/funnel_health_scorecard.csv` with one row per
stage metric and period. Include `stage`, `metric`, `period`, `value`,
`unit`, `status`, `source`, `definition_version`, `population`, `coverage`,
`grain`, `time_basis`, `measurement_basis`, `attribution_policy`, and
`observation_cutoff`. Include `numerator` and `denominator`
for rates. Save the decision, comparison scope and gaps, and follow-ups
in `workspace/reports/funnel_health_scorecard.md`.

## Synthetic example

| Stage | Metric | Unit | Value | Status | Population and source |
| --- | --- | --- | --- | --- | --- |
| Awareness | Impressions | events | 8,400 | available | Ad delivery platform, all recorded placements |
| Interest | Site visits | sessions | 630 | available | Site analytics, tracked sessions across sources |
| Activation | Activated signups | users | | immature | Product events, eligible signups still inside their observation window |

Compare this month's impressions with last month's like-for-like impressions.
The impression and visit counts use different units and populations, so the
table carries no impressions-to-visits conversion rate. Revisit the activation
metric after the cohort matures.
