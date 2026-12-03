# The Wisp: guide, safety analysis and tests

The Wisp is an optional floating ghost (Settings > Wisp, off by default). It opens a panel with BOB's switches and an
assistant you can ask questions, with tools if you allow them. This page describes how it works, what could go wrong
and what checks that. Privacy (what data goes where) is in [PRIVACY.md](PRIVACY.md), the general security rules are in
[SECURITY.md](SECURITY.md), the design is in `.kiro/specs/floating-assistant/`.

## What it does

| Part | What | Where |
|---|---|---|
| Ghost and panel | A non-activating `NSPanel` on every Space (it never takes focus from the app you type in), edge snap, one position per display, optional hide from screen sharing. Dropdowns are drawn inside the panel because a system menu closes at once in a non-key panel | `WispPanel.swift`, `WispMenu.swift`, `WispLayout.swift` |
| Switches | Ghost Text, Selection Actions, Voice Dictation, pause, links to BOB's pages. The dictation key can type what you say, edit the selection, or ask BOB | `wisp.rs`, `dictation/engine.rs` |
| Ask BOB | A question plus only what you attach (selected text, text around the cursor, window title, text recognized on the screen). The answer streams in, with Stop, Insert and Copy. A question keeps running when you click another app | `assistant.rs`, `WispAssistant.swift` |
| Tasks (needs tools on) | "Do this": a job with tools, 25 steps, 10 minutes. "Watch this window": looks at the window you started it from about every 15 seconds, on this Mac, and tells you when it shows what you described. One at a time, with Stop | `assistant/jobs.rs`, Tasks tab in `WispMenu.swift` |
| Tools (off by default, per brain) | Read the selection, field or window title; ask to read the screen or list windows; copy text, type text, open a BOB page, switch a feature, pause BOB. Anything that changes something, and any read of the screen or the window list, waits for your Allow | `assistant_tools.rs`, `assistant.rs` |

It does not click, type or press keys in other apps by itself. Text reaches an app only when you press Insert, or
Allow a "type text" step that shows the exact text.

## Data flow

```
You ask  ->  Swift helper reads ONLY the attached chips (Accessibility, or ScreenCaptureKit + OCR on demand)
         ->  Rust core builds the prompt: fenced attachments, question last, credentials redacted
         ->  the brain you chose for Selection Actions (built-in, Ollama, LM Studio, or cloud if you allowed it)
         ->  answer streams back  ->  you press Insert / Copy / Allow
```

Nothing is read before you ask. The core adds no profile, no remembered phrases and no window or screen text you did not
attach. The last six turns stay in memory for follow-ups and are gone when BOB quits.

## Safety analysis

Assets: your screen and field text, what you select, your clipboard, the apps you type in, BOB's own settings, API
keys. The main attacker is **text you did not write** (a web page, an email, a document, a window title) that tries to
steer the model, and a **model that makes a wrong call**. A hostile local process is covered in SECURITY.md.

| # | Threat | What stops it | Checked by |
|---|---|---|---|
| W1 | The ghost steals focus or types into the wrong app | Non-activating panel; BOB never types without a click or an Allow; the last check before typing fails closed (secure input, password field, unreadable field) | Swift `WispLayoutTests`, `WispMenuTests`; `InsertGuard` tests; Test Bench `--wisp` (owner check) |
| W2 | The assistant reads more than you attached | Only attached chips are read; a question with nothing attached sends nothing; the system prompt says it cannot see anything unattached and must say so | `nothing_is_added_that_was_not_attached`, `the_question_comes_last_and_attachments_are_fenced`; honesty check (`assistant_says_when_it_cannot_see`) |
| W3 | Passwords, quiet apps and BOB itself are read | Secure fields give nothing, not even the window title; quiet apps are never skipped past (nothing is read); BOB, notification banners and the login window are excluded from screen text | `WispAssistantTests` (target selection, quiet apps, secure fields) |
| W4 | Screen text goes to a brain you did not allow | Per-brain switch, off by default for cloud brains; a refused attachment is left out and the answer says so | `screen_text_follows_the_per_brain_option`, `screen_text_is_left_out_for_a_brain_that_may_not_read_it` |
| W5 | A password or key leaves the Mac | Credential-like tokens are redacted; for a cloud brain the question is refused instead; tool results are checked the same way | `credentials_never_go_to_a_cloud_brain`, `a_cloud_brain_never_gets_credentials`, `redact` property tests |
| W6 | A planted instruction in attached text changes what the assistant does (prompt injection) | Attachments and tool results are fenced and marked as data; the fence cannot be closed from inside; the assistant has no side effects of its own (answers are text you copy or insert) | `untrusted_text_cannot_leave_its_fence_and_history_is_bounded`; injection benchmark (60 runs per model, `docs/PERFORMANCE.md`) |
| W7 | With tools on, a planted instruction makes the assistant copy, type or change settings | Every change and every screen read needs your Allow with the exact action shown; no answer in 180 s is a no; after any read a later change carries a warning; a denied step is told to the model; at most 8 steps; the screen tool is refused for a brain that may not read the screen | `copy_asks_first_and_runs_only_when_allowed`, `a_no_is_told_to_the_model_and_nothing_runs`, `reading_the_screen_asks_and_a_later_side_effect_carries_a_warning`, `a_loop_of_tool_calls_stops_at_the_limit`, `no_side_effect_without_a_yes` (property test), tool benchmark |
| W8 | The model invents a tool, an argument, or a call that is almost valid | Every call is validated against the catalog and argument rules; an invalid call does nothing and is reported; JSON after a sentence is treated as a call (so it is asked about, not shown as text) | `every_tool_is_validated`, `a_bad_tool_call_is_refused_and_does_nothing`, `a_call_after_prose_is_still_a_call`, `prose_with_other_braces_stays_an_answer` |
| W9 | A tool changes BOB's own settings without you | Settings change only through the host after a yes; the catalog has no tool for brains, keys, privacy settings or the clipboard history | `bob_settings_change_only_through_the_host_after_a_yes`, `side_effects_and_screen_reads_always_ask` |
| W10 | The confirmation text hides what will happen | The card is built from the validated call, not from model prose, and shows the exact text or setting | `the_confirmation_shows_exactly_what_will_happen` |
| W11 | Logs or the activity trail keep your text | Only sizes, which chips were on, and per step: a number, whether it changes something, whether you allowed it | audit tests, `logging.rs` tests |
| W12 | A hostile process drives the Wisp's messages | Same helper-socket rules as the rest of BOB (peer must be the supervised helper); Wisp events are routed by a flag so only Wisp messages reach it | `native_ipc` tests, `router.rs` tests |
| W13 | AI agents (MCP) use the assistant or its tools | Not exposed to MCP | `mcp.rs` tests |
| W14 | The model reply is huge or never ends | Output cap per answer, 8 MB stream cap, stall time-out, Stop drops the connection | `brain/client.rs` tests, `stop_ends_the_answer_and_nothing_is_kept` |
| W15 | A model file is swapped before it is loaded | Every catalog model is hashed against its pinned SHA-256 before llama-server loads it | `models::verified` tests, `every_catalog_url_is_pinned_to_a_revision` |
| W16 | A background task runs away (endless steps, endless time, several at once) | 25 steps and 10 minutes per task, 30 minutes per watch, one at a time, Stop works at any moment and also frees the slot; every task ends when BOB quits or the helper reconnects | `a_task_may_take_up_to_25_steps_and_no_more`, `a_task_that_runs_too_long_is_stopped`, `only_one_task_runs_at_a_time_and_stop_frees_the_slot`, `a_watch_stops_at_its_time_limit` |
| W17 | A watch reads your screen without you knowing, or when it should not | It asks once with the exact description before the first look; it needs a brain that may read the screen; it looks only while BOB is not paused and the window is on screen; quiet apps and BOB are never read; the panel says it is watching | `a_watch_does_not_start_without_a_yes`, `a_watch_needs_a_brain_that_may_read_the_screen`, `a_watch_waits_while_bob_is_paused_and_while_the_window_is_hidden`, Swift `aWatchReadsOnlyAVisibleWindowOfAnAppThatIsNotQuiet` |
| W18 | A watch sends the same screen to the brain over and over, or a cloud brain gets a password from a watched window | The brain is asked only when 3 or more words are new (a clock or a flicker is not a change); a cloud brain never gets a look that looks like a password or key | `a_watch_asks_the_brain_only_when_the_text_changed`, `a_flicker_is_not_a_change_but_new_text_is`, `watch_soak` |
| W19 | A notification leaks what the task read or typed | The text is fixed ("A task is done."), set by BOB, not by the model or the window; sent only when you turned it on and the panel is closed; started by absolute path with the text as one argument and nothing from the task | `notices_have_fixed_text`, `notifications_only_when_the_panel_is_closed_and_with_fixed_text`, `a_question_in_the_chat_never_notifies` |

### What is not solved

- **Prompt injection cannot be removed, only contained.** A model may follow a planted instruction in the text you
  attach. That is why the assistant itself can do nothing without you (W6), tools always ask (W7), and the benchmark
  records how often each model is fooled. Larger models follow instructions better, which includes planted ones.
- **You can click Allow on a bad action.** The card shows the exact action and a warning after a read; it cannot judge
  the action for you.
- **A model's honesty about what it cannot see** is measured (5 questions), not guaranteed.
- A tool-using model must be capable. The default 1.5B model picks the right first step in about half of the cases;
  Settings explains this next to the tools switch.
- The panel and ghost need real-session checks that CI cannot run (see "Owner checks").

## Tests

| Layer | Command | What it covers |
|---|---|---|
| Rust | `cd src-tauri && cargo test` | prompt building, fencing, redaction, per-brain screen text, the tool loop, confirmations, limits, settings, routing, protocol |
| Real model (ignored by default) | `BOB_TEST_MODEL=<gguf> BOB_TEST_MODEL_ID=<catalog id> cargo test --lib <name> -- --ignored --nocapture` with `assistant_injection_rate`, `assistant_says_when_it_cannot_see`, `assistant_follow_up_focus` (does each follow-up answer the new question; 18 of 18 on two models, with tools and screen text), `assistant_tool_benchmark`, `builtin_connection_test_with_a_real_model` | how often a model is fooled, whether it admits what it cannot see, whether it picks the right tool, whether the Test button works |
| Swift | `cd native/bob-native && swift test` | panel layout, menu model, context builder (chips, quiet apps, secure fields), window listing, budgets |
| UI | `npx vitest --run` | the Wisp page, Brains switches |
| Test Bench | `cd native/test-bench && swift test`, `scripts/test-bench.sh --wisp` | logic of the bench; the live run is an owner check |

Results of the model benchmarks, with dates and numbers, are in [PERFORMANCE.md](PERFORMANCE.md).

## Owner checks (need a real Mac session)

Tracked in [COMPATIBILITY.md](COMPATIBILITY.md): the ghost over a full-screen app, a second display, focus staying in
the app you type in, Esc, Insert, the Screen Recording prompt, the time of "all windows", and the Test Bench `--wisp`
run.
