# Stream Deck implementation checkpoint

Objective: a marketplace plugin for direct USB Stream Deck integration with macOS Claude Code terminal, classic hooks and real Claude Mods.

Constraints: no Elgato app; no installation downloads or unbundled nonstandard modules; retain both marketplace harness surfaces; marketplace.yaml is canonical; preserve preexisting local changes.

Candidates: Python plus HIDAPI needs portable Python and image dependencies; native Objective-C plus bundled HIDAPI uses only macOS frameworks. Choose native, universal prebuilt binary and rebuildable source.

Verified: current Mods docs use hooks.modules and register(on); macOS HIDAPI supports IOHID directly; host has + XL PID 0x00c6; local Claude 2.1.198 predates stable Mods. Validate on isolated 2.1.302.

Resolved: pinned protocol sources and production packet tests match; real + XL feature reports returned 32 bytes; 40 image output reports succeeded without USB error. Both universal slices built and source checksums verified. Official Mods tests run on isolated 2.1.302.

Remaining limits: physical button/dial operation and image orientation were not observed; other device families, Intel execution, oldest supported macOS, and a signed-in interactive Claude session were not exercised. No claims of manual button tests without observation.

Plan and completion criteria:
1. Research protocol, native transport, hooks and Mods: primary links and pinned sources.
2. Implement native bridge, profiles, hooks and Mod: universal binary, all deps local; direct USB, session-targeted API controls, safe failure.
3. Verify: native packet/IPC tests, Mod behavior tests, CLI strict validation, marketplace gates, hardware probe.

Tripwires: APIs checked against official types; no arbitrary terminal injection; unknown devices rejected; hooks do not stall when daemon absent; permission decisions expire and bind to one request.

Independent critique repaired: use a shared broker path across hook/Mod environments; measure permission text before enabling approval; guard session changes during IPC; bind stop to the heartbeat turn; use append to preserve concurrent typing. Regression tests cover those cases.

Requirements recheck: plugin registered for both harnesses; Claude-specific hooks and real Mods shipped; native HIDAPI bundled with licenses and source; no Elgato host or target dependency downloads; 26 researched workflow prompts, physical controls, and explicit hardware validation limits documented. Existing unrelated local changes preserved.
