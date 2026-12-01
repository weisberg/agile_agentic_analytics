---
name: stream-deck
description: Set up, diagnose, or customize direct USB Elgato Stream Deck controls for Claude Code terminal sessions on macOS, without Elgato software.
disable-model-invocation: false
---

## Contract

Use this plugin's bundled `bin/stream-deck` native executable. Resolve paths from
the installed plugin root; it needs no Python, Node packages, Homebrew, or Elgato
application. Read [the plugin README](../../README.md) for supported USB models,
commands, permission behavior, layouts, and offline verification.

## Workflow

First run `bin/stream-deck devices`, `bin/stream-deck probe` (read-only feature
reports), and `bin/stream-deck status`. Check `claude --version`: interactive
Mods require terminal Claude Code 2.1.287+. Never silently update the user's CLI.
In Claude use `/deck-connect`, then `/deck-focus` to select that session. Use
`/deck-status` for diagnostics and `/deck-disconnect` to release the USB device.
The helper does not start merely because this skill or its hooks load.

`start --simulate` exercises the same bridge and input decoder without opening
hardware. A synthetic input RPC is rejected by a real hardware bridge. Don't
describe simulation as physical verification. An enumerated device, a successful
feature read, a transmitted image, and an observed button press are distinct
levels of evidence.

Workflow keys fill a draft and preserve an existing draft. The user submits it
with Enter. A live Mod heartbeat is required to route controls to a session;
classic hook-only sessions display status but do not receive prompt/stop actions.
Codex can inspect and configure the shared helper, but Claude Mods and the
interactive session APIs do not run inside Codex.

For custom workflows edit `profiles/default.json` inside a development checkout,
keep each page's actions as `{label,text}` objects, validate and rebuild as
described in the README, then restart the bridge. Avoid shipping persistent
customizations only in the disposable plugin cache. Never add arbitrary shell
execution or foreground-window keystroke injection as a button action.

Physical permission handling is explicit via `/deck-connect --permissions`.
One selected request may be allowed by a deliberate hold, denied, or deferred to
the terminal. Timeout, unplug, or bridge failure returns control to Claude's
normal permission flow. Do not add blanket allow rules to make setup easier.

## Output Format

Report the detected device and Claude version, whether the bridge is connected
or simulated, the selected session, checks performed, and any remaining physical
verification. Distinguish successful USB writes from observed button/dial input.

## Anti-Patterns

- Describing simulated input or an enumerated device as complete hardware proof.
- Replacing the user's draft or routing commands through the foreground terminal.
- Installing external runtimes or HID libraries when the bundled helper suffices.
- Enabling persistent permission rules to bypass the request-bound physical flow.
