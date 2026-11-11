---
name: conversation-ingestion
version: 0.2.0
description: >-
  File a conversation transcript or notes from an interview, research discussion, or support exchange. Preserve the raw material, capture decisions and actions, and update participant and company timelines. Trigger on 'process this conversation', 'ingest this conversation', 'file this transcript', or 'conversation notes to KB'. For standalone media use media-ingest. For source routing use ingest.
triggers:
  - "process this conversation"
  - "ingest this conversation"
  - "file this transcript"
  - "conversation notes to kb"
allowed-tools:
  - Read
  - Write
  - Edit
  - Bash
  - Grep
  - Glob
disable-model-invocation: false
mutating: true
---

# Conversation Ingestion

## Contract

- The raw transcript or notes are preserved as provenance and trusted over any AI summary.
- Every participant and notable company/concept is propagated to entity pages.
- The conversation page captures the crux, decisions, changed state, and follow-ups — not a bullet dump.
- Mutating skill: a conversation is incomplete until raw provenance, conversation page, participant/company back-links, and validation are all handled.

## Intake And Modes

- Treat `$ARGUMENTS` as the transcript/notes plus optional title, date, participants, vault root, and write scope.
- Quick mode: extract conversation metadata, decisions, and action items without writing.
- Standard mode: create/update one conversation page and immediate entity timelines.
- Deep mode: ingest a conversation series with entity propagation, task extraction, and checkpoints.
- Use `ask-user` when title/date/participants are ambiguous or when a summary conflicts with the transcript.

## Evidence Requirements

- Prefer the raw transcript over summaries; preserve the source path or redirect pointer.
- Look up the source and title across the vault before creating a page. Reuse the existing page when the evidence matches and preserve its ID and links.

## Workflow

- Route standalone publications and recordings through `media-ingest`.
- Preserve the transcript and conversation metadata as raw source.
- Extract participants, organizations, decisions, action items, dates, and unspoken tensions.
- Write the conversation page with analysis above the raw transcript link.
- Update every participant/company timeline and back-link (a conversation is not ingested until this is done).
- Run `citation-audit`, `graph-audit`, and `raw-source-audit`.

## Operating System Backing

This skill is backed by the shared deterministic KB operations harness. Use these commands for audits, CI fixtures, and repeatable agent runs:

- `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/kb_ops.py" citation-audit`
- `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/kb_ops.py" graph-audit`
- `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/kb_ops.py" raw-source-audit`


## Output Format

- CONVERSATION INGESTED
- Status: `DONE`, `DONE_WITH_CONCERNS`, `BLOCKED`, or `NEEDS_CONTEXT`.
- Page, participants, entities updated, timeline entries, decisions, raw transcript.
- Artifact path for a new page: `conversations/<YYYY-MM-DD>-<slug>.md` plus any updated people/company/task pages.

## Anti-Patterns

- Trusting an AI conversation summary over the transcript source.
- Stopping before entity propagation is complete.
