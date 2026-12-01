# Wisp: implementation plan
Turns requirements.md, design.md and tasks.md into an order of work. Phases 1 and 2 are planned in detail;
phases 3 and 4 get a detailed plan after the phase 2 numbers are in. Written 2026-11-30 against BOB 0.5.0-beta.4
(protocol 6).
## Principles
- One thing per commit, conventional commits naming the FA ids, tests and docs in the same commit.
- Wisp off means no change in behavior. Every phase starts with a test that proves it.
- Measure before and after anything on a hot path (rule in `docs/PERFORMANCE.md`). The Wisp adds no work to the
  keystroke path and must not touch the event tap callback.
- Real apps are never typed into by agents. Routing is tested with the simulator and the Test Bench's own fake
  targets; the owner does the manual checks listed at the end of each phase.
## Timing
Start after the Kiroween submission (Dec 4, 2026, 2:00 PM PT). The submitted build and video stay as they are.
Targets (working days, one person): phase 1 in 5, phase 2 in 4, then the phase 3 and 4 plan. Releases:
0.6.0-beta.1 after phase 1, beta.2 after phase 2. The update check offers them like any other release.
## Existing code the work attaches to
| Need | Where it lives today | Change |
|---|---|---|
| Floating non-activating panels | `OrbPanel.swift` (statusBar level, all Spaces, full-screen auxiliary), `ChipPanel.swift`, `ActionMenuPanel.swift` | New `WispPanel.swift` with the same panel recipe, plus a click-through-off ghost |
| Dictation state on screen | `CoreCommand::Orb` handled at `HelperRuntime.swift` (`orb.show`, `orb.setLevel`) | A `StatusSurface` protocol with two implementations: `OrbPanel` and `WispPanel`; the Wisp flag picks one |
| Dictation transcript handling | `dictation/engine.rs` (`Output::Insert`, `pending_selection`, voice edit via `SelectionHandle::voice_edit`) | A `VoiceFunction` check at the one place where an insert becomes either a typed insert or a voice edit |
| Shortcuts | `shortcuts.rs` (`ShortcutId`, `Stores`, `validate`, `set`, `reset`, `Push`), `HotkeyCenter.swift` slots | New id `wisp.open` and a hotkey slot |
| Settings files | `app_settings.rs` (general), per-feature files with `fsutil` (0600, atomic, `set_aside_corrupt`) | New `wisp.rs` with its own `wisp-settings.json` |
| Roles and brains | `brain/registry.rs` (`Role`, `Capabilities`) | Phase 2: `Role::Assistant`, per-brain `assistant_screen` flag |
| Context assembly and redaction | `context/mod.rs` (`chat_system_opts`), `ghost/redact.rs` | Phase 2: `assistant/context.rs` reuses them |
| Screen text | `ScreenContext.swift` (ScreenCaptureKit, Vision, exclusions) | Phase 2: `captureNow` entry point |
| UI | `SettingsPanel.tsx`, `ShortcutsCard.tsx`, `BrainPanel.tsx`; Vitest | New `WispCard.tsx`; rows added to the existing cards |
## Phase 1: the Wisp widget (FA-1 to FA-10, FA-21 skeleton)
Voice functions offered in phase 1: Dictate and Edit selection. Ask appears with phase 2.
### Step 1. Protocol 7 (Task 1)
- `protocol.rs` and `Protocol.swift`: `PROTOCOL_VERSION = 7`. Core to helper `set_wisp {enabled, hide_for_sharing,
  voice_function, positions, switches}` (switches: ghost, dictation, selection, paused, for the panel's toggles).
  Helper to core `wisp_moved {display, x, y}` and `wisp_action {kind, value}` with kinds `toggle_feature`,
  `pause`, `open_panel`, `voice_function`.
- Redacting `Debug` for any message that could carry text (Q-11 rule). Phase 1 messages carry none.
- Shared fixtures and the codec tests on both sides; a handshake test that a version 6 helper is refused.
- Done when: both codec test suites pass and `check_version` tests are updated.
### Step 2. Core settings and commands (Task 2)
- `wisp.rs`: `WispSettings {enabled: false, voice_function: Dictate, hide_for_sharing: false, auto_hide_when_paused:
  false, positions: Vec<{display, x, y}>}`, `load` (set aside corrupt), `save` (atomic, 0600), bounded and
  sanitized (at most 8 display entries, coordinates clamped).
- Commands `wisp_get`, `wisp_set`, `wisp_reset_position`; register in `lib.rs` (the existing guard test lists UI
  `invoke` names, so add `src/lib/wisp.ts` to it).
- `Supervisor`: push `set_wisp` after every handshake and after every change, as `SetDictation` is pushed today.
- Audit: `settings.wisp` with the changed keys only.
- Done when: round-trip, corrupt-file, bounds and push-on-handshake tests pass; Wisp off is the default.
### Step 3. Layout logic (Task 3)
- `WispLayout.swift` (pure): `snap(point, size, screens) -> point` to the nearest edge with a margin,
  `clamp` into a visible frame, `restore(display, saved, screens)` falling back to the main display's bottom-right
  edge when the saved display is gone, `panelOrigin(ghost, panelSize, frame)` so the panel opens toward the screen
  center.
- Done when: Swift tests cover single and multi display, a disconnected display, and the Dock and menu bar insets.
### Step 4. The ghost panel (Task 4)
- `WispPanel`: borderless non-activating panel, level `.statusBar`, collection behavior `.canJoinAllSpaces`,
  `.fullScreenAuxiliary`, `.stationary`, `.ignoresCycle`; `ignoresMouseEvents = false` only over the ghost itself
  (a small hit area, the rest click-through); drag with snap on release; `sharingType = .none` when
  `hide_for_sharing`.
- States from the orb's `OrbState` plus `idle`; the level meter feeds a glow. Animations run only while listening or
  thinking and stop with Reduce Motion; no timers while idle.
- `StatusSurface` protocol (`show(state,text)`, `setLevel`, `hide`) implemented by `OrbPanel` and `WispPanel`;
  `HelperRuntime` holds `var surface: StatusSurface` and switches on `set_wisp`.
- Never reads or captures itself: add the Wisp's window number to the `ScreenContext` exclusion.
- Done when: idle CPU and panel open latency are measured and recorded in `docs/PERFORMANCE.md` (budgets FA-23),
  and the owner check "ghost over a full-screen app and on a second display" passes.
### Step 5. The panel content (Task 5)
- `WispPanelContent` in SwiftUI hosted by `NSHostingView`: switches (Ghost Text, Selection Actions, Voice
  Dictation, Pause), the voice function selector, buttons that open the main window panels, a footer with state.
  Esc closes. The panel is a second non-activating panel that becomes key only for text fields (phase 2).
- Switch changes go out as `wisp_action`; the core applies them with the same code paths as the Settings cards, so
  the cards and the panel can never disagree (the core pushes the new state back to both).
- Done when: Swift tests cover the view model (state in, actions out); a manual check confirms focus never moves
  from the app being typed in.
### Step 6. Dictation routing (Task 6)
- In `dictation/engine.rs`, where `Output::Insert` becomes either `sel.voice_edit` or `InsertText`:
  - Wisp off: unchanged (speaking over a selection edits it, as today).
  - Wisp on, `Dictate`: always insert, even when text is selected (the typed text replaces the selection, as
    normal dictation does).
  - Wisp on, `EditSelection`: voice edit; with no selection, show "Select some text first" and type nothing.
- The orb command is sent as today; the helper decides which surface draws it.
- Tests: engine tests for the three cases; extend the dictation simulator (`sim::dictation`) with a Wisp mode and a
  property that no text is ever inserted in `EditSelection` mode without a selection.
- Done when: all existing dictation tests still pass unchanged (Wisp off) and the new ones pass.
### Step 7. Shortcut (Task 7)
- `ShortcutId::WispOpen` ("wisp.open"), default Control+Option+Space, in `list`, `validate` (conflicts with the
  other BOB shortcuts and the reserved list), `set`, `reset`, and a `Push` to the helper's new hotkey slot.
- Helper: `HotkeyCenter` slot `.wisp` opens or closes the panel.
- Done when: `ShortcutsCard` shows the row and the conflict tests pass.
### Step 8. Settings UI (Task 8)
- `WispCard.tsx` in Settings: switch (off by default), "Hide from screen sharing", "Hide while BOB is paused",
  "Reset position", and a one-paragraph explanation of what the Wisp does. `src/lib/wisp.ts` wraps the commands.
- Vitest: renders from the core's state, sends the right commands, shows a refusal message.
### Step 9. Test Bench and simulator (Task 9)
- Add a Wisp scenario to `native/test-bench` using its own fake text target: with the Wisp on, typing continues
  without lost characters while the panel opens and closes; the ghost never becomes key. Fixes any findings.
### Step 10. Docs and release (Task 10)
- ARCHITECTURE (components, protocol 7), PRIVACY (the Wisp reads nothing in phase 1), COMPATIBILITY (full screen,
  Spaces, second display), README feature section and screenshot, CHANGELOG, `docs/PERFORMANCE.md` numbers.
- Release `0.6.0-beta.1`, notarized, owner tests, then publish.
### Phase 1 acceptance
1. Wisp off: all current tests unchanged and passing; no new panel exists.
2. Wisp on: the ghost shows on all Spaces and over full-screen apps; dragging snaps and remembers the position.
3. The dictation orb is not shown; the ghost shows listening, thinking, done and error.
4. The dictation key follows the selector; Edit selection without a selection types nothing.
5. Idle CPU under 1% with the ghost shown; panel opens in under 100 ms (numbers in `docs/PERFORMANCE.md`).
6. Every check in the standard list passes (below).
### Owner checks after phase 1 (10 minutes)
Ghost over a full-screen app; second display and unplug; sleep and wake; Reduce Motion; typing in TextEdit while
opening the panel (no lost characters, focus stays); dictate with each function; turn the Wisp off and confirm the
orb returns.
## Phase 2: Ask (FA-11 to FA-15, FA-21)
### Step 11. Assistant core (Tasks 11, 16)
- `Role::Assistant` (resolution falls back to the selection brain), `assistant/mod.rs` (handle, request, streaming
  to `companion_stream`, 8000-character answer cap, cancel), `assistant/session.rs` (in-memory messages, cleared on
  quit, at most 20 turns).
- Audit `assistant.request`: brain, cloud, chars, which attachments (booleans), no text. Usage counters.
### Step 12. Capture on demand (Task 12)
- Helper: `ScreenContext.captureNow(scope)` for the active window or all screens with the existing exclusions;
  protocol `capture_request` and `capture_result` (this is the first message that carries screen text, so its
  `Debug` is redacting and the log never shows it).
- Lazy Screen Recording request, with the explanation text, only when the user first attaches screen text.
### Step 13. Context assembly (Task 13)
- `assistant/context.rs`: builds the request from the chips the user left on: selection, focused field text,
  window title, screen text. Untrusted text goes into a fenced, labeled block. Reuses `ghost::redact`; a request with
  credential-like text is not sent to a cloud brain. Per-brain flag `assistant_screen` in the registry (default on
  for local brains, off for cloud), shown on the brain card with a cloud label (FA-13a).
- Property tests: redaction, the flag, secure fields and quiet apps never captured, the Wisp window excluded.
### Step 14. Panel input and answers (Task 14)
- SwiftUI input field (panel becomes key on click), attach chips, streaming answer view, Insert and Copy buttons;
  Insert goes through `InsertGuard` and the existing replace path. Esc closes, Stop cancels.
### Step 15. The Ask voice function (Task 15)
- Selector gains Ask. In the engine, the third routing case sends the transcript to `assistant::ask` and the panel
  opens with the answer. Simulator property: in Ask mode nothing is ever typed into an app without a click.
### Step 17. Injection benchmark (Task 17)
- Extend the existing injection harness: 30 scripted questions with 15 planted instructions in the screen text.
  Record the hijack rate on the default model and on Qwen3 4B in `docs/PERFORMANCE.md`. If the default model fails
  badly, the attach chip shows a hint to use a larger brain; there are no side effects in phase 2 either way.
### Phase 2 acceptance
Ask by typing and by voice; answers stream; Insert and Copy work; the activity trail shows metadata only; screen
text never reaches a cloud brain with the flag off; injection numbers recorded; all checks pass. Release
`0.6.0-beta.2`.
## Phase 2 follow-up (2026-12-01): what changed after the first test
The first owner test found: Stop and the answer never worked (the router dropped `assistant_ask` and
`assistant_action`; fixed with a `wisp` route flag and a test), the close button left the page's switch on (the
page now follows the shell-changed event), closing the panel killed the question (it now keeps running and the
ghost shows it), and the panel was cluttered. The panel is now two tabs (Ask, Controls) with a conversation, one
attachment menu and a visible "Thinking… N s" with a spinner; Wisp has its own side menu page.
Groundwork for the next phases that is already in place:
- the chat keeps the last six turns by id on both sides (panel and core), each with its own Stop, Insert and Copy;
- the ghost has task states (`WispTask`: none, working, ready, failed) and a dot for an unseen result, which the
  phase 4 jobs reuse;
- the tab control takes a third tab without other changes (`WispMenuModel.Tab`);
- the router sends every Wisp event to `wisp::on_native`, so new message kinds need one match arm.
## Phases 3 and 4 (plan after the owner reviews phase 2 in use)
Gate before phase 3: the owner has used the panel for a few days and the injection numbers are reviewed.
### Phase 3: tools (confirm before every side effect)
1. **Brain capability** `tools` (registry flag, Brains UI, test button). Recommended models listed in the UI.
2. **Tool definitions** in `assistant/tools.rs`: `read_selection`, `read_field`, `read_window_title`,
   `list_windows` (titles and apps), `read_screen` (needs the screen option), `open_panel` (a BOB panel),
   `set_feature` (Ghost Text, Selection, Dictation, pause), `copy_text`, `insert_text`. Each has a JSON schema, a
   `side_effect: bool` and a plain-language preview. Reads never change anything; the last four do.
3. **Loop** (`assistant/agent.rs`): the model answers with a tool call (native `tool_calls` for cloud and Ollama
   brains, llama.cpp `json_schema` for the built-in brain); at most 8 calls per question; results are fenced as
   untrusted.
4. **Confirmation card in the panel**: a tool call with a side effect shows what it will do, exactly, with Allow
   and Deny. Nothing runs before a click. After any result from the screen, windows or clipboard, even a
   read-only tool's output marks the task as tainted and every later side effect shows a warning line.
5. **Tests that fail if a side effect can run unconfirmed**: a property test over random tool call sequences with
   a scripted brain; the simulator gets an "assistant" scenario.
6. **Benchmark** (50 tasks, 20 with planted instructions): valid-call rate and hijack rate per model, recorded in
   PERFORMANCE; the gate is zero unconfirmed side effects and at least 90% valid calls on models offered for tools.
7. **UI**: tool steps appear as small lines under the answer ("Read the selection", "Asked to copy: ..."), with
   the confirmation card inline.
### Phase 4: tasks that keep running
1. **Task runner** (`assistant/jobs.rs`): a task is a question plus its tool loop with a step limit (25), a time
   limit (10 minutes) and a Stop button. One at a time. Ends when BOB quits.
2. **Tasks tab** (third tab): running and finished tasks with their steps and result; the ghost shows the ring
   while one runs, the dot when one needs attention (a confirmation or a finished result).
3. **Watch tasks** ("tell me when this window shows ..."): check at most every 15 seconds, only while the window is
   visible and BOB is not paused, compare recognized text locally, call the brain only when it changed.
4. **Notifications**: a macOS notification when a task needs a confirmation or finishes while the panel is closed
   (opt-in, off by default).
5. **Soak test**: a 10-minute task and a watch task with sleep and wake; idle CPU with the ghost shown stays under
   1%.
## Standard checks before every commit and release
- Rust: `cd src-tauri && cargo fmt && cargo clippy --all-targets --all-features -- -D warnings && cargo test`.
- Swift: `cd native/bob-native && swift test`; Test Bench: `cd native/test-bench && swift test`;
  `swiftlint lint --strict --quiet`.
- UI: `npx vitest --run`, `npx tsc --noEmit -p .`, `npm run lint`.
- Repo: `cargo deny --manifest-path src-tauri/Cargo.toml check`, `bash scripts/check-kiro.sh`, CI green.
- Soak and Test Bench runs for any change that touches routing or panels (commands in the project notes).
## Risks and how the plan handles them
| Risk | Plan |
|---|---|
| Panel takes focus and breaks insertion | Step 5 and 9 tests; the panel is key only for text fields; the owner check watches for it |
| Orb replacement leaves two surfaces or none | `StatusSurface` has one owner; a unit test switches the flag in every state |
| Voice routing changes the current "speak over a selection" behavior | Only with the Wisp on; Wisp off is covered by the existing tests, unchanged |
| Protocol 7 breaks helper and core pairing | The version check refuses a mismatch with a plain message; the app bundle always ships both |
| SwiftUI inside a Swift 6 strict-concurrency helper | `@MainActor` view models, no shared mutable state; build in CI |
| Scope creep into computer control | Out of scope in requirements.md; needs its own spec |
| Time | Each phase ships alone; stop after any phase |
## Rollback
Everything sits behind the Wisp switch. A bad release is fixed by turning the switch off in Settings; the settings
file is separate (`wisp-settings.json`), so removing it restores the previous state completely.
