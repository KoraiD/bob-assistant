# Ghost Text: tasks

Plan tasks 4 to 6. Tick a box in the same commit as the code.

- [x] 1. Pure core (Rust): `redact`, `chip` (polish, type_through, accept_word), `prompt` window, `memory` lexicon
  - [x] 1.1 Unit tests for each module (_GT-15, GT-16, GT-17, GT-18_)
  - [x] 1.2 Property tests P1 to P5; P6 (memory stays bounded, unique, most recent first) added in Task 6; secrets are never stored (unit test)
- [x] 2. Engine: debounce, cancel on keystroke, streaming from Brain, state machine (_GT-1, GT-2, GT-5, GT-6_)
  - [x] 2.1 Mock-brain integration tests (cancellation, streaming, backoff)
- [x] 3. Native: chip NSPanel, conditional event tap, insertion (_GT-5, GT-10 to GT-14_)
  - [x] 3.1 Swift tests for chip geometry and key-swallow decision logic
- [x] 4. Wire native <-> engine end to end in TextEdit and Notes (_GT-1 to GT-12_): wired, and checked by the owner in real apps with the Test Bench (code review)
- [x] 5. Quiet zones: secure fields, no caret, active selection (_GT-3_, GT-4); per-app quiet list (terminals, password managers, BOB; user switches in the Ghost card, persisted in `ghost-settings.json`)
- [x] 6. Robustness and personalization (_GT-4, GT-9, GT-17_)
  - [x] 6.1 Chromium/Electron caret via text markers (done in native-bridge Task 2); missing caret bounds stay quiet
  - [x] 6.2 Accepted-phrase memory: bounded, persisted, viewable and clearable in the Ghost card
  - [x] 6.3 Personalization context stack (base prompt, settings, profile file, visible context, memory in prompts): built (see docs/PRIVACY.md)
- [x] 7. Benchmark harness and tuning; record results in `docs/PERFORMANCE.md` (_GT-19, GT-20_): `ghost-bench`, oracle CI test, model and settings sweep, prompt-cache evidence
- [x] 8. Docs: ARCHITECTURE, PRIVACY, COMPATIBILITY updated; journal entry

## Additions (2026-11-25)
- [x] Typo fixes from the macOS spell checker (`typo` event, `replace_before_caret`; Swift and engine tests)
- [x] Suggestions inside a sentence with the gap prompt (engine test; style-bench part D)
- [x] Leave Tab to the app's own completion (`chip::in_app_autocomplete`; engine test)
- [x] No frozen chips: watch the field while a chip is visible, window-change notifications, 300 ms limit for a
      caret moving without new text (engine test; e2e)
- [x] Screen text as an opt-in Ghost layer (benchmark: 34% to 53% right word)
- [x] Per-app chip nudge (proposal 9): `GhostSettings::chip_offsets`, applied where the chip is sent (settings, engine and UI tests)
- [x] Warm-up after wake from sleep: helper `woke` event, built-in brain `n_predict: 0`, speech model warmed on silence (Swift test)
- [x] Runaway output is never shown: chips stop before a word with a character repeated eight times (chip test; found while recording the README GIFs)
- [x] Remappable Ghost keys (protocol 6): `GhostSettings.keys`, `set_ghost_keys`, exact-match key tap bindings, each key can be turned off (`shortcuts.rs`, Rust and Swift tests)
- [x] Typing never waits for BOB: key tap on its own thread, 0.4 s Accessibility timeout (stress test, docs/PERFORMANCE.md)
