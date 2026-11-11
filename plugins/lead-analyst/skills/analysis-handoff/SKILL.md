---
name: analysis-handoff
description: >
  Use to make a recurring SQL analysis reproducible, hand it to another analyst,
  or check whether an analysis bundle changed. Capture the exact query, metric
  definitions, inputs, source vintages, checks, and rerun steps in a portable
  folder without requiring a copy of row-level results.
disable-model-invocation: false
---

# Analysis Handoff

## Contract

Capture a portable record of one SQL analysis run or prepared query. The
verifier checks the manifest and file bytes locally. Query execution, database
permissions, snapshot availability, and analytical validity require separate
evidence.

## Workflow

1. Pick the one recurring question and a completed or prepared run. Capture
   the exact metric, parameters, output grain, permitted parameter changes,
   SQL dialect, and execution environment. Use the actual executed SQL for a
   completed run. Record execution evidence and source snapshot IDs when known.
2. Make a new folder under the analysis workspace for this run. Write the five
   required files below. If the SQL comes from a template, capture the final
   rendered query along with the template revision, compiler or macro versions,
   and typed bindings needed to reconstruct it. Avoid copying credentials,
   signed URLs, or row-level data into the handoff.
3. Capture and verify the manifest. Run with Python 3.10 or newer and resolve
   the script path relative to this skill's installed directory.

   ```sh
   python3 /path/to/lead-analyst/scripts/analysis_handoff.py capture ./handoff
   python3 /path/to/lead-analyst/scripts/analysis_handoff.py verify ./handoff
   ```

   Use repeatable `--artifact` flags at capture for additional files, for example
   `--artifact bindings.json --artifact template_manifest.json`. Keep these
   paths relative to the folder. Create a new folder for a revised run so the
   earlier fingerprint remains inspectable.
4. Record what was verified. A receiving analyst should be able to identify
   the required access, run the documented command, compare an expected
   aggregate, and change one approved parameter. If an independent rerun has
   happened, record the operator or role, evidence, and result in the handoff
   before capture. With mutable or unknown inputs, report any limits on
   reproducing the historical values.

## Output Format

| File | Contents |
| --- | --- |
| `analysis.json` | Question, parameters, SQL dialect, dependencies, source states, execution state, and rerun command |
| `query.sql` | Exact SQL with parameter placeholders if used |
| `definitions.json` | Metric versions, units, grain, numerator/denominator, eligibility, and time rules |
| `quality.json` | Observed grain, coverage, freshness and reconciliation checks, unresolved issues, and checks still pending |
| `README.md` | Required access, rerun procedure, expected output, ownership, and limitations |
| `manifest.json` | Generated SHA-256 fingerprints and recorded execution and snapshot states |

Minimal `analysis.json` shape

```json
{
  "question": "How many support requests met the response target last week?",
  "execution_state": "prepared",
  "rerun_command": "Run query.sql with the date range in the approved SQL workspace",
  "sources": [
    {"name": "support request events", "snapshot_state": "mutable"}
  ]
}
```

Use `executed` when you have a traceable run ID or log reference and include
`execution_reference`. Each source is `pinned`, `mutable`, or `unknown`.
A pinned source requires a `snapshot` identifier. Include an observed
watermark or cutoff when useful, even for mutable sources.

## Anti-Patterns

- Treating a successful file check as a database rerun.
- Declaring historical reproducibility when an input is mutable or unverified.
- Substituting a rewritten query for the SQL that produced a published result.
