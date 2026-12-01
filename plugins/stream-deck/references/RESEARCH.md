# Research and protocol provenance

Research performed 2026-10-17. The repository packages a native integration,
not an Elgato `.streamDeckPlugin` that requires the unavailable Elgato host.

## Direct device access

- [python-elgato-streamdeck](https://github.com/abcminiuser/python-elgato-streamdeck)
  documents the community implementation of the hardware protocol. The exact
  product IDs, report framing, JPEG chunk sizes, key orientation, signed dial
  deltas, and touch-strip geometry were inspected in commit
  `064f6cf7a83146316b76cf84c946952302182091`. The inspected model files and MIT
  license are bundled under `vendor/protocol/`. They are reference snapshots;
  Python and their imports are not used at runtime.
- [HIDAPI](https://github.com/libusb/hidapi/tree/hidapi-0.15.0), release 0.15.0,
  tag commit `dbff4ea89f55a572aeb0c53a7b32ea70853ec260`, supplies the macOS
  IOHID transport compiled directly into the executable. Required C source and
  headers, plus its alternative licenses, are bundled under `vendor/hidapi/`.
  This plugin chooses the BSD license option. It does not need a separately
  installed libusb, hidapi dylib, Node native addon, or Python wrapper.

The new implementation reconstructs the USB reports from these public sources;
it does not patch or reverse engineer the installed Claude binary. Modern key
reports are 1,024 bytes with an 8-byte header and at most 1,016 JPEG bytes.
Touch-strip reports use a 16-byte header and at most 1,008 JPEG bytes. The + XL
rotates the rendered image 90 degrees and swaps touch-region width and height.
Those constants and transformations have production-code packet tests.

## Claude interfaces

- [Mods overview](https://code.claude.com/docs/en/plugins/mods/overview): stable
  terminal Mods start at 2.1.287. The plugin uses the supported hooks module
  loader; the obsolete early-access environment flag is not needed.
- [Mods reference](https://code.claude.com/docs/en/plugins/mods/reference) and
  [official declarations](https://github.com/anthropics/claude-code/blob/main/mods/types/claude-code.d.ts):
  verified `$.plugin.root` is a property, `turn.complete` is the end-of-turn event,
  `cost.usd` is the cost field, and subagents have distinct `agentId` values.
- [Mods API](https://code.claude.com/docs/en/plugins/mods/api): session-targeted
  prompt filling and cancellation, local process argv, timers, and usage reads.
- [Interface composition](https://code.claude.com/docs/en/plugins/mods/interface):
  the above-prompt band preserves the next Mod's tree rather than hiding it.
- [Classic hooks](https://code.claude.com/docs/en/hooks): lifecycle JSON input,
  `PermissionRequest` one-request decisions, normal terminal fallback on `{}`,
  and `SessionEnd` timing. No `updatedPermissions` rules are emitted.
- [Official Mod tests](https://code.claude.com/docs/en/plugins/mods/test): the
  plugin's tests execute in the CLI's test kit with stubbed host APIs, a mock
  clock, and rendered-tree assertions. They use no model calls or network.

An isolated official 2.1.302 CLI was downloaded for development validation. It is
not included in or required by the hardware runtime, and did not replace the
user's installed CLI.

## Creative-use research and resulting implementation

| Primary source | Useful idea | This plugin's adaptation |
| --- | --- | --- |
| [Agentic Hooks](https://github.com/nshopik/agentichooks) | Deck notifications for turn completion, permission requests, and agent activity | Direct USB turn-state colors and a waiting-session selector, without the Elgato application |
| [Anthropic Mods examples described in the overview](https://code.claude.com/docs/en/plugins/mods/overview#try-a-sample-mod) | Context-window weather, review of risky actions, and replay/handoff interfaces | Context telemetry on the strip, physical one-request permission response, and checkpoint/evidence/review workflow drafts |
| [Mods API examples](https://code.claude.com/docs/en/plugins/mods/api) | Commands that run without a model turn, background status polling, and draft filling | Immediate connection/focus/status commands and explicit user-submitted workflow drafts |
| [Community direct Stream Deck protocol](https://github.com/abcminiuser/python-elgato-streamdeck) | Buttons, signed dials, and touch events as a rich local control surface | Session and page scrubbers, brightness dial, prompt instrument, and touch navigation |

The workflow page texts are new prompts authored for this plugin. Existing
community plugins inspired interaction patterns; their Elgato-hosted software
was not copied or made an installation prerequisite. Speculative extensions
(remote session tunneling, model/effort knobs, native diff replay, quota forecast)
are not presented as implemented features.
