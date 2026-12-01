# Stream Deck for Claude Code on macOS

A direct USB control surface for Claude Code terminal sessions. It uses the
community reverse-engineered Stream Deck protocol and a bundled native HIDAPI
backend. **The Elgato application, Elgato SDK, and Elgato plugin store are not
required.**

The plugin ships both classic lifecycle hooks and a real Claude Mod, with
`hooks/hooks.json` loading `hooks/register.js`. The Mod uses Claude's APIs for
session selection, draft insertion, stopping a turn, and a status band above the
prompt. It does not type into the foreground terminal.

## Requirements and offline installation

- macOS 12 or later, Apple Silicon or Intel.
- Claude Code **2.1.287 or later** in the macOS terminal for Mods. Version 2.1.302
  was used for strict validation and the official Mod test runner. The catalog's
  minimum-version annotation is informational; the setup instructions and version
  check are the compatibility gate.
- One supported physical USB Stream Deck. Select a serial number if several
  supported decks are attached.
- Direct access to its USB HID interface. macOS may require Input Monitoring for
  the terminal hosting the bridge. Another controller holding exclusive access
  must release it.

The repository contains the universal executable, all native dependency source,
licenses, protocol snapshots, and checksums. Target machines need no Python,
Node.js, pip, npm, Homebrew, compiler, shared HID library, or dependency download.
Claude Code itself and macOS frameworks are host prerequisites. Claude's model
service has its own connectivity requirements; offline here means the hardware
integration and its dependencies.

From a local copy of this marketplace:

```bash
claude plugin marketplace add ./ --scope local
claude plugin install stream-deck@agile-agentic-analytics
```

For development, load the directory directly:

```bash
claude --plugin-dir ./plugins/stream-deck
```

Run `/reload-plugins` in an existing session after installing. Then:

```text
/deck-connect
/deck-focus
/deck-status
```

The helper starts only on `/deck-connect` or `stream-deck start`. Installing the
plugin does not seize the deck. `/deck-disconnect` stops the shared bridge,
resets the display, and releases USB for all sessions. It does not restore another
controller's prior images or brightness. Nothing is installed into launchd or
configured to start at login.

## Supported hardware

| Model family | USB product IDs | Display protocol | Validation |
| --- | --- | --- | --- |
| Original V2 / MK.2 | `006d`, `0080`, `00a5`, `00b9` | 72px JPEG, 15 keys | Protocol tests and pinned upstream layouts |
| XL | `006c`, `008f`, `00ba` | 96px JPEG, 32 keys | Protocol tests and pinned upstream layouts |
| + | `0084` | 120px JPEG, 8 keys, 4 dials, 800×100 strip | Simulated input and packet tests |
| + XL | `00c6` | 112px JPEG, 36 keys, 6 dials, 1200×100 strip | Real macOS HID feature reads and key/LCD report writes |

Original V1, Mini, Neo, Studio, Pedal, Mobile, and unknown products are enumerated
as unsupported and receive no writes. Their protocols differ. Only the + XL was
available for physical transport validation; a human button press, dial turn,
and display orientation were not observed during development. Other models are
implemented from the pinned protocol sources and need hardware validation.

## Physical controls

Key numbers below are zero-based physical indices in the upstream protocol.

| Control | Effect |
| --- | --- |
| Key 0 | Turn status and project; press to select a session waiting for attention |
| Key 1 | Select the next Claude session |
| Key 2 | Select the next workflow page |
| Key 3 | Stop the selected session's active main turn |
| Keys 4 onward | Fill the labeled workflow prompt as a draft |
| Spare keys after the page's actions | Select the session shown on that tile |
| Dial 0 turn / push | Previous/next session / next session |
| Dial 1 turn / push | Previous/next page / next page |
| Dial 2 turn | Brightness in steps of five percent, bounded to 0–100 |
| Dial 3 and higher turn / push | Select a prompt / fill that prompt |
| Touch strip left / right tap | Next session / next page |
| Touch strip drag | Next page |

On the eight-key +, four workflow prompts fit at once; the prompt dial reaches
every action in the current page. The strip names the dial's current prompt.
Larger decks show additional actions and session tiles. Colors indicate working,
waiting, completed main turn, or failure. The strip shows the selected project's
turn state and context-window percentage; unknown usage stays unknown.

All workflow keys **fill drafts**. Press Enter in Claude to submit. Existing drafts
are preserved; a toast explains when a draft or a dialog prevents insertion.
The stop key uses `$.turn.abort` for the selected session's main turn, even while
subagents run. Controls require a fresh Mod heartbeat and expire after five
seconds. Classic-hook-only sessions can display status but receive no controls.
The session key changes the control target; it does not raise a macOS window.

## Creative workflows included

Four pages contain 26 reusable prompts in [profiles/default.json](profiles/default.json):

- **Build:** plan, test, inspect the diff, continue, explain, checkpoint, reduce
  scope, and prepare a handoff.
- **Challenge:** adversarial review, security review, invariants, edge cases,
  evidence audit, and rollback planning.
- **Think:** teach the mechanism, compare alternatives, challenge assumptions,
  debug competing hypotheses, map architecture, and draft a decision record.
- **Ship:** final review, PR description draft, release readiness, resume a task,
  changelog draft, and context handoff before compaction.

This combines an ambient agent status board, a physical interruption control,
a workflow prompt instrument, and a deliberate permission surface. PR and release
keys prepare reviewable text. They do not publish, merge, or run arbitrary shell
commands. See [research and design sources](references/RESEARCH.md) for the
community examples and official Mods features that informed these choices.

## Optional physical permissions

Enable deliberately when starting the bridge:

```text
/deck-connect --permissions
```

If already running, stop the bridge before changing its flags. For a selected
session's `PermissionRequest`:

- Key 0: **hold for at least 0.7 seconds, then release** to allow this request once.
- Key 1: press and release to deny this request.
- Key 2: press and release to defer to Claude's normal terminal dialog.
- Key 3: tool name and session suffix; following keys and the strip show the
  serialized tool input. If the complete summary exceeds 240 characters, the
  request immediately falls back to the terminal.

An unselected waiting session can be reached from key 0 or the session controls
before its request expires. A pending request owns the first keys of the selected
session until resolved. A release only decides the request/session visible at
key-down; a short tap cannot allow it. Permission keys stay disabled until the
complete matching frame has been transmitted. Old queued input is discarded;
buttons held during repaint must be released before a fresh press can decide.
Changing sessions invalidates an in-progress hold. Other outstanding requests aren't
automatically approved. Only one request per session is offered at a time.

The hook waits at most about 26 seconds, with a 30-second Claude hook timeout.
Timeout, unplug, daemon failure, a closed session, or disabled physical permissions
produces `{}` and preserves Claude's normal permission flow. `PermissionRequest`
doesn't run in noninteractive print mode; use an interactive terminal for this
feature. No persistent allow rules are written. Use the terminal when a displayed
request cannot be read comfortably on your device.

## Hooks, Mods, and data boundaries

Classic hooks track session start/end, prompts, tool activity/failure, permission
requests, attention notifications, stopping, and compaction. Subagent tool events
are ignored for the main session's status. Status means the **main turn's state**;
it is not a claim that all background work has completed.

The Mod adds `/deck-connect`, `/deck-status`, `/deck-focus`, `/deck-disconnect`,
a composable band above the prompt, fresh session heartbeats, context usage,
draft insertion, and main-turn cancellation. It obtains the session id afresh
after `/clear` or `/resume`. It uses the documented `register(on)` interface,
`$.clock.every`, `$.process.run`, `$.session`, `$.prompt`, `$.turn`, and `$.ui`.
It has no Node imports or additional JavaScript dependencies.

The bridge is **one per-user hardware broker**, shared across sessions, plugin
versions, and CLI diagnostics. Its socket/lock/log directory defaults to:

```text
~/Library/Application Support/claude-stream-deck
```

Set `STREAM_DECK_HOME` before launching Claude and the CLI to override it. Keep the
path short enough for a macOS Unix socket and owned by you with mode `0700`.
Unlike ordinary plugin-private caches, this shared broker deliberately does not
use `CLAUDE_PLUGIN_DATA`: Claude injects that variable into classic hooks but not
Mod subprocesses, which would split their state. Both entry points must reach
the same device owner. It doesn't write anything into the installed plugin cache.

The socket is local, mode `0600`, with same-user peer checks; there is no TCP,
HTTP server, network listener, telemetry, credentials, or global keystroke access.
Session state and pending requests are kept in memory. Normal hook bodies aren't
logged: only session id, project basename, and lifecycle state are retained;
permission input is held briefly in memory while displaying that request.
Synthetic button/dial/touch reports are accepted **only** in simulation mode.
Hardware mode never accepts synthetic approval input from an RPC client.

The Codex manifest exposes the setup/diagnostics skill. Claude Mods and classic
Claude hooks are Claude-only; this is not a claim of interactive Codex support.

## Diagnostics, offline rehearsal, and customization

```bash
plugins/stream-deck/bin/stream-deck devices  # enumerate; never write
plugins/stream-deck/bin/stream-deck probe    # read serial/firmware feature reports
plugins/stream-deck/bin/stream-deck status
plugins/stream-deck/bin/stream-deck start --serial YOUR_SERIAL
plugins/stream-deck/bin/stream-deck stop
```

`probe` opens nonexclusively for read-only feature queries. The real bridge opens
exclusively, checks every image write, releases failed connections, and rescans
every two seconds. It refuses to choose arbitrarily between multiple decks. Its
single-owner lock also prevents two plugin versions from writing concurrently.
Disconnecting cancels physical permission responses instead of caching approval.

No-device rehearsal, including image generation, IPC, and the actual input decoder:

```bash
STREAM_DECK_HOME=/tmp/my-deck-demo plugins/stream-deck/bin/stream-deck start --simulate
STREAM_DECK_HOME=/tmp/my-deck-demo plugins/stream-deck/bin/stream-deck status
STREAM_DECK_HOME=/tmp/my-deck-demo plugins/stream-deck/bin/stream-deck stop
```

Simulation always reports `simulation: true` and `connected: false`.
`rpc JSON` is an internal diagnostic interface; a normal installation uses the
commands above and the plugin hooks. It is bounded to 64 sessions, eight queued
controls per session, and 64KiB per request.

To customize, keep a development clone and edit `profiles/default.json`: each
page has a `name` and nonempty `actions` array of `{label,text}`. The bridge reads
it at startup and rejects malformed profiles. Use short labels, 32 characters
maximum, and prompt text up to 4,000 characters. Load that clone using
`--plugin-dir` so edits survive updates to marketplace plugin caches. Restart the
bridge to apply profile changes. No rebuild is needed for prompt-only edits.

## Development and verification

Rebuilding needs Apple's Command Line Tools or Xcode; **running the bundled
executable does not**. The build makes both `arm64` and `x86_64` slices and ad-hoc
signs the universal executable. This repository build is not Apple-notarized.

```bash
bash plugins/stream-deck/scripts-build.sh
bash plugins/stream-deck/scripts-test.sh
claude plugin validate plugins/stream-deck --strict
claude plugin test plugins/stream-deck
npm run render:check
npm run validate
python3 plugins/plugin-manager/skills/plugin-health/scripts/plugin_audit.py --plugin stream-deck --strict-sections --json
./scripts/smoke-claude.sh
./scripts/smoke-codex.sh
```

Native tests check the production packet encoder/decoder, signed dial reports,
touch/rotated LCD headers, session isolation, request expiry, permission output,
state-directory permissions, and a copied plugin cache with spaces. Mod tests run
inside Claude's official offline test kit: no sign-in or model request. Checksums
cover the executable, its source binding, and every vendored file. `otool -L
plugins/stream-deck/bin/stream-deck` should list only Apple system libraries.

See [VALIDATION.md](references/VALIDATION.md) for the measured checks and
remaining hardware-validation limits. All new code is MIT; HIDAPI is used under
its BSD license option. Vendor licenses are included under `vendor/`.
