# Floating assistant: tasks
Tick a box in the same commit as the code. The order of work, files and acceptance checks are in plan.md. Phases ship behind the Wisp switch (FA-1). Owner decisions are recorded in
design.md ("Owner decisions").
- [x] 0. Owner decisions: name Wisp, shortcut Control+Option+Space, selector decides the voice function, cloud screen text off by default with a per-brain option (design.md)
## Phase 1: Widget
- [x] 1. Protocol v7 (companion messages) with shared fixtures and Swift and Rust codec tests (_FA-2, FA-5_)
- [x] 2. Core: `wisp.rs` settings (off by default, persisted, sanitized), commands, `VoiceFunction`; tests (_FA-1, FA-8_)
- [x] 3. Helper: `WispLayout` pure logic (edge snap, per-display positions, clamp) with Swift tests (_FA-3_)
- [x] 4. Helper: `WispPanel` ghost (non-activating, all Spaces, full screen, drag, states, Reduce Motion, hide for sharing) (_FA-2, FA-5, FA-6, FA-7_)
  - [ ] 4.1 Measure idle CPU and panel open latency; record in docs/PERFORMANCE.md (_FA-23_)
- [x] 5. Helper: SwiftUI panel (switches, voice function selector, panel shortcuts, Esc to close) (_FA-4_)
- [x] 6. Route dictation: `StatusSurface` replaces `OrbPanel` while the Wisp is on; transcript routing by `VoiceFunction` (`dictate`, `edit_selection`) with simulator and engine tests (_FA-9, FA-10_)
- [x] 7. Shortcuts: add "Open the Wisp" to Settings > Shortcuts (conflict checks) (_FA-4_)
- [x] 8. UI: Settings > Wisp section (switch, position reset, hide options) with Vitest tests (_FA-1, FA-6_)
- [x] 9. Test Bench `--wisp` run: the test BOB runs with the Wisp on and typing findings stay as without it (_FA-2_). Full-screen, second display and focus checks are owner checks in docs/COMPATIBILITY.md
- [x] 10. Docs: ARCHITECTURE, PRIVACY, COMPATIBILITY, README, CHANGELOG
## Phase 2: Ask
- [x] 11. Core: `assistant` role (falls back to the selection brain), session, streaming, limits (_FA-11, FA-13_)
- [x] 12. Helper: `capture_now` (active window or all screens, existing exclusions), lazy Screen Recording request (_FA-12_)
- [x] 13. Context assembly with untrusted fencing, redaction, cloud checks; per-brain screen text option (default off for cloud) in the registry and Brains UI; property tests (_FA-13, FA-13a, FA-15_)
- [x] 14. Panel: input, attach chips, streaming answer, insert and copy through `InsertGuard` (_FA-4, FA-11, FA-14_)
- [x] 15. `ask` voice function: transcript to the assistant; spoken questions end to end (_FA-8, FA-9_)
- [x] 16. Activity trail entries (metadata only) and usage stats (_FA-21_)
- [x] 17. Injection benchmark for answers (screen text with planted instructions), numbers in docs/PERFORMANCE.md (_FA-15_)
## Phase 2 follow-up (done 2026-12-01)
- [x] F1. Router sends assistant events to the Wisp code (questions and Stop worked never before), with a test
- [x] F2. Wisp side menu page; the page follows the ghost's close button
- [x] F3. A question keeps running when the panel closes; ghost working ring and result dot; chat of the last six turns
- [x] F4. Panel redesign (Ask and Controls tabs, attachment menu, visible progress with a time-out)
## Phase 3: Tools (after the owner reviews the phase 2 numbers)
- [x] 18. `tools` brain capability, UI flag and recommended models (_FA-16_)
- [x] 19. Tool definitions, schema validation, constrained JSON for local models, native tool calls for others (_FA-16_)
- [x] 20. Confirmation flow with exact previews, taint rule, limits; tests prove no side effect without a click (_FA-17, FA-18_)
- [x] 21. `WindowList` in the helper and the read-only tools (_FA-16_)
- [x] 22. Tool benchmark: 50 tasks including 20 injections; gate and results in docs/PERFORMANCE.md
## Phase 4: Jobs
- [x] 23. Background job runner with step and time limits and Stop (_FA-19_) (`assistant/jobs.rs`, Tasks tab)
- [x] 24. Watch tasks: local text diff, 15 s minimum interval, pause-aware (_FA-20_)
- [x] 25. Ghost progress and attention states, notifications on completion (_FA-5, FA-19_)
- [~] 26. Soak test: a 10-minute watch with a pause, no leaks (`watch_soak`, numbers in docs/PERFORMANCE.md); sleep and wake and idle CPU stay owner checks (_FA-19, FA-20, FA-23_)
