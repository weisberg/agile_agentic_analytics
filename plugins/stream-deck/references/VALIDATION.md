# Validation record

Development host: macOS arm64, 2026-10-17. Stable Mods verification used an
isolated official Claude Code 2.1.302 binary. The installed 2.1.198 CLI was left
unchanged. Re-run commands in the README on a release candidate; this file
records development evidence rather than promising future test results.

| Check | Evidence |
| --- | --- |
| Native build | Universal `arm64` + `x86_64` Mach-O, macOS 12 minimum deployment target, ad-hoc signature verified |
| Runtime dependencies | `otool -L` contains only Foundation, AppKit, IOKit, CoreFoundation, libobjc, and libSystem |
| Dependency completeness | Bundled HIDAPI macOS source/headers/licenses and pinned protocol snapshots; SHA-256 inventory verified |
| Source binding | `bin/SOURCES.sha256` binds the delivered native executable to its input source and build script |
| Production packet encoder/decoder | Key/LCD chunk headers and payload lengths, rotated touch dimensions, model allowlist, truncated inputs, signed dial deltas, touch coordinates |
| Permission display layout | Actual AppKit text metrics reject summaries whose complete text would clip on both keys and strip, including wide-character input |
| Native integration | 16 standard-library Python tests: session and turn targeting, no held-key repeat, classic-only behavior, request-bound hold/deny/expiry, session closure, malformed input/flags, offline hooks, state privacy, shared data path, cache portability |
| Offline installation rehearsal | Copied plugin directory with spaces, restricted PATH, and macOS sandbox denying outbound IP networking; bundled helper starts simulation and shuts down using only copied files and system frameworks |
| Claude Mod behavior | 11 official `claude plugin test` cases: draft insertion/preservation, wrong-session rejection, main-turn targeting, session changes, stale-stop rejection, offline reporting, flag validation, and composition with another Mod's status band |
| Strict plugin validation | Current CLI accepts the manifest, classic hooks, actual Mods module registration, and its statically enumerated API calls |

## Physical transport evidence

A connected **Stream Deck + XL**, vendor `0x0fd9`, product `0x00c6`, was enumerated
and opened without the Elgato application API. Read-only serial and firmware
feature queries each returned 32 bytes.

A short real bridge run then opened it exclusively, sent **40 successful HID
output reports** covering the key and touch-strip images, rejected synthetic
input RPCs, and stopped with its socket removed. It reported `connected: true`,
`simulation: false`, and no USB error. No permission request or Claude model turn
was initiated by this hardware check.

Physical button/dial operation and visual orientation were **not observed**.
The other allowlisted models were verified against pinned protocol sources and
packet tests rather than real hardware. Intel binary execution, macOS 12 runtime
behavior, and an interactive signed-in Claude session were not exercised.

## Independent review and repairs

A critique-only review identified and prompted regression coverage for:

1. Different hook/Mod environments splitting the broker socket: use one explicit
   per-user broker directory instead of hook-injected `CLAUDE_PLUGIN_DATA`.
2. Permission summaries clipping on small LCD keys: measure actual rendered text
   and defer unreadable requests to the terminal.
3. Session changes while an action RPC is pending: invalidate the generation on
   session end and recheck session identity before side effects.
4. A stale stop action cancelling a later turn: bind the queued action to the
   turn id present in the session heartbeat and reject mismatches.
5. Typing between draft read and insertion: preserve nonempty drafts, including
   whitespace, and append instead of replacing so concurrent typing isn't erased.

## Marketplace checks

The required release gates are `npm run render:check`, `npm run validate`,
`./scripts/smoke-claude.sh`, and `./scripts/smoke-codex.sh`. The plugin health audit additionally
checks packaging and skill conventions. Generated marketplace files and both
manifests are rendered from `marketplace.yaml`; the Codex manifest exposes the
shared setup skill without claiming Claude's Mods APIs work in Codex.

The generic skill-creator `quick_validate.py` rejects this repository's required
`disable-model-invocation` frontmatter key because its allowlist is narrower.
The required shared key was retained; the repository validator and official
Claude strict validator both accept it. `references/gates.json` uses those
authoritative validators. From the marketplace root, run the fable-thinking gate
runner with `CLAUDE_MODS_CLI` pointing to a compatible CLI, or run its listed
commands directly.

## Release revalidation — 2026-12-01

The release is isolated on a branch from current `origin/main`; unrelated local
document and analyst edits are excluded. The installed Claude Code is now
2.1.333, and the native and official Mods tests are rerun against the release
checkout. The release gate uses the packaging audit available on the target
branch, rather than npm test/check scripts from unrelated local work. Vendored
Python protocol snapshots are excluded from Ruff to preserve their exact hashes;
the plugin's own Python tests follow the repository formatter. A dedicated macOS
workflow runs the delivered binary's native tests and the pinned Claude Mods
checks on GitHub.

Release review additionally verified that permission key edges are bound to a
fully transmitted request/session frame, queued pre-frame input cannot dispatch
controls, held keys must return up before rearming, and changing sessions clears
held permission decisions. Production-code tests reproduce pre-frame denial,
pre-frame approval holds, and switching away and back during a hold. A successful
PostToolUse hook clears waiting status; duplicate HID usage entries are selected
by distinct device path. The universal helper and its source/binary checksums
were rebuilt after these repairs.

Second-pass regressions also check that ordinary STOP and workflow controls cannot
act on a selected session/page before that frame is displayed. Queued dial push
and release reports preserve control levels without replaying navigation or
prompt actions, so the next fresh dial press remains usable.
