# Floating assistant ("Wisp"): design
## Research: what similar products do
Read on 2026-11-30. Product details change often; check the sources before copying a behavior.
| Product | Surface | Screen context | Voice | Acting on the computer | Notes for BOB |
|---|---|---|---|---|---|
| ChatGPT for Mac | Compact floating chat bar (companion window) opened with a global shortcut (Option+Space by default, changeable in Settings) or the menu bar icon | "Work with Apps": reads the active app's text for supported apps; screenshot of a window, file or photo attach from the bar ([OpenAI help](https://help.openai.com/en/articles/10119604-work-with-apps-on-macos)) | Voice conversation from the bar | Reviewable edits in supported editors; no free control of the Mac | Option+Space is BOB's dictation key, so the Wisp shortcut must differ. Per-app text reading through Accessibility is what BOB already has |
| Claude Desktop (Mac) | "Quick entry": a small box over any app, opened by a shortcut (double-tap Option); screenshot of a region or a window, voice dictation ([Anthropic help](https://support.claude.com/en/articles/12626668-use-quick-entry-with-claude-desktop-on-mac)) | Window or region screenshot the user picks | Dictation shortcut | Separate "computer use" research preview that clicks and types ([docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool)); long agentic work lives in the main app | The user picks the context for each request. Computer use is a separate, opt-in, permissioned mode |
| Meta AI app (Mac) | App with screen sharing and system-wide dictation ([overview](https://blogs.truescho.com/en/meta-ai-mac-app-guide/)); I could not find a documented floating widget for Muse on the desktop | Screen sharing | Dictation | Meta's own macOS computer-use cookbook warns that its agent acts without confirmation and without a sandbox ([Meta docs](https://dev.meta.ai/docs/cookbook/computer-use-macos)) | A cautionary example for the "agent" part: confirm every side effect |
| Typical overlay apps | Non-activating `NSPanel` with `canJoinAllSpaces` and `fullScreenAuxiliary`, usually an Accessory app so it can sit over full-screen apps ([Apple forum](https://developer.apple.com/forums/thread/826308)) | n/a | n/a | n/a | BOB's orb and chip already use this recipe |
Common pattern: a one-key summon, a tiny surface, context that the user attaches on purpose, voice as a side
door, and acting on the computer as a separate and clearly permissioned step. BOB's differences are the free
choice of brain, on-device recognition and the privacy rules, so the plan keeps those first.
## Decisions
1. **Native panel in the Swift helper, not a Tauri window.** A Tauri window activates the app and takes focus
   from the app being typed in, which breaks insertion and the focus checks. The helper already owns non-activating
   panels (`OrbPanel`, `ChipPanel`, `ActionMenuPanel`) with the right Space and full-screen behavior. The
   expanded panel is an `NSPanel` (non-activating style) that becomes key only while the user is in its text field,
   as Spotlight does. The Wisp shortcut is a normal BOB shortcut (Settings > Shortcuts), default
   Control+Option+Space, since Option+Space is dictation.
2. **AppKit for the ghost, SwiftUI hosted in the panel for the content.** The ghost reuses the orb layers. The
   panel (chat list, switches, selector) is simpler in SwiftUI (`NSHostingView`, macOS 14). Logic stays in pure
   Swift types so it is testable without the OS (snapping, per-display positions, state mapping).
3. **The core owns the assistant.** A new Rust module `assistant` (sessions, tool loop, limits, audit). The helper
   is a thin UI and capture layer. React gets a Settings section only (no business logic).
4. **The voice function selector decides where a transcript goes.** The dictation engine already produces the
   transcript. A `VoiceFunction` setting (`dictate`, `ask`, `edit_selection`) routes it: `dictate` inserts as today,
   `edit_selection` is today's voice edit, `ask` sends it to the assistant. Hold, latch, discard and error rules
   are unchanged, so the existing state machine tests still apply.
5. **The ghost replaces the orb.** While the Wisp is on, `Orb` commands go to the ghost's states instead of
   `OrbPanel` (one code path in the helper: `StatusSurface`, chosen by a flag). Off: nothing changes.
6. **Tools only on capable brains, behind confirmation.** Phase 1 has no tools: the context is assembled by BOB
   and sent in one request. Tool use needs a brain that follows a tool format. The default Qwen2.5-1.5B does not do
   that reliably. Phase 2 adds a `tools` capability flag per brain, native tool calls for OpenAI-compatible
   cloud and Ollama brains that support them, and a constrained JSON format (llama.cpp `json_schema`) for local
   models. Without the flag, the assistant stays in phase 1 mode.
7. **No pointer or keyboard control in other apps.** Claude and Meta show it is possible; Meta's cookbook also
   shows how unsafe an unconfirmed loop is. BOB's value is private, reviewable help. Computer control, if ever,
   is a separate spec.
## Components
Native (`native/bob-native`):
- `WispPanel` (ghost: drag, edge snap, states, Reduce Motion) and `WispPanelContent` (SwiftUI).
- `WispLayout` (pure): snap to edge, clamp to visible frames, per-display position keys.
- `HelperRuntime`: owns the ghost, forwards clicks, menu choices and submitted text, and answers capture requests.
- `ScreenContext` (existing): one-shot capture and OCR for the active window or all screens, with the existing
  exclusions. New `capture_now` entry point that does not depend on the typing-driven `CapturePolicy`.
- `WindowList` (new, small): visible apps and windows (names, bundle ids, titles) via `NSWorkspace` and
  `CGWindowListCopyWindowInfo`. Titles only, no content.
Core (`src-tauri/src`):
- `assistant/` (`mod.rs` handle and settings, `session.rs` messages, `context.rs` assembly and redaction,
  `tools.rs` definitions and confirmation policy, `jobs.rs` background tasks, `watch.rs` watch tasks).
- `wisp.rs`: settings (`enabled`, `voice_function`, `position`, `hide_for_sharing`, `auto_hide`), commands
  `companion_get`, `companion_set`, and the ghost state mapping from dictation and assistant events.
- Uses existing parts: `BrainService::resolve_role` (new role `Assistant`, falling back to the selection brain),
  `context::chat_system_opts`, `ghost::redact`, `audit`, `usage`, `pause`, `shortcuts`.
## Protocol (version 7)
Core to helper: `set_companion {enabled, hide_for_sharing, position}`, `companion_state {state, text, level,
items}`, `companion_stream {id, text, done}` (answer text), `companion_confirm {id, title, preview}`,
`capture_request {id, scope}`, `window_list_request {id}`.
Helper to core: `companion_moved {display, x, y}`, `companion_action {kind: toggle|open_panel|voice_function|…}`,
`companion_submit {text, attach: {selection, field, window, screen}}`, `companion_confirmed {id, ok}`,
`companion_stop {id}`, `capture_result {id, text, truncated}`, `window_list {id, windows}`.
Same JSON-lines transport, same peer checks. Texts never go to logs.
## Safety model for the agent part
- **Context is chosen per request.** Chips in the input show what is attached (selection, field, window title,
  screen text) and the user can remove each. No standing background screen reading for the assistant.
- **Untrusted text is data.** Screen text, clipboard and window titles are put in a fenced block labeled as
  untrusted and the system prompt says to ignore instructions inside it. Code review SEC-16 showed fencing alone
  is not enough on a small model (it made things worse), so enforcement does not depend on the model:
  - phase 1 has no side effects except showing text;
  - from phase 2, every side-effecting tool call needs a click on an exact preview (FA-17), and after any tool
    result from the screen, no auto-approval of any kind exists (FA-18).
- **Limits.** At most 8 tool calls per request, 25 per job, 10 minutes per job, 15 s minimum watch interval, one
  job at a time in v1.
- **Redaction and cloud labels** follow the existing rules (SA-9, VD-02): a request that contains
  credential-like text is not sent to a cloud brain.
- **Screen sharing.** The panel can set `sharingType = .none` so it is not captured by screen recorders.
- **Quiet apps and secure fields** are never read, and the ghost shows nothing but the idle state there.
## Phases
| Phase | Delivers | Brain needs | Estimate |
|---|---|---|---|
| 1. Widget | Ghost, panel with switches and shortcuts, voice function selector, orb replacement, Settings section | none | 4 to 5 days |
| 2. Ask | Input, streaming answers, attach chips (selection, field, window, screen), insert/copy, activity trail | chat | 3 to 4 days |
| 3. Tools | `tools` capability, tool loop, confirmations, taint rule, window list, BOB settings tools | tool use (cloud, Ollama or Qwen3 4B with constrained JSON) | 5 to 7 days |
| 4. Jobs | Background tasks, watch tasks, progress and stop, notifications | as phase 3 | 4 to 5 days |
Each phase ships behind the Wisp switch and can stop there. Phase 1 and 2 are safe to demo; 3 and 4 need
an evaluation run (below) before they are allowed on by default.
## Measurement before tool use ships
Process rule: measure, change one thing, re-measure, record in `docs/PERFORMANCE.md`.
- Tool-call validity and injection tests on the default local models: 50 scripted tasks, 20 with planted
  instructions on the screen (as `injection_rate` for rewrites). Gate: zero side-effecting calls without
  confirmation (guaranteed by the code), and at least 90% valid calls on the models offered for tools.
- Idle CPU with the ghost shown, panel open latency, first-token latency (budgets FA-23).
## Risks
| Risk | Mitigation |
|---|---|
| Focus stolen from the app being typed in | Non-activating panel, key only inside the text field; focus checks stay in `InsertGuard` |
| Ghost hidden behind full-screen apps or on the wrong Space | Same collection behavior as the orb, tested on a second display and in full screen |
| Prompt injection from the screen | Per-request context, confirmation on every side effect, taint rule, no pointer or key control |
| Small local model cannot use tools | Capability flag; phase 1 mode without tools; recommended brains listed in the UI |
| Scope against the Kiroween deadline (Dec 4, 2026, 2:00 PM PT) | This is post-submission work. Only phase 1 could fit, and only if the submission video does not depend on it |
| Always-on animation costs CPU or battery | No timers while idle; animate only while listening or working; Reduce Motion |
## Owner decisions (2026-11-30)
1. **Name: Wisp** (a will-o'-the-wisp: a small ghostly light). Files, settings and UI use "Wisp"; the protocol keeps
   neutral `companion_*` message names so that a later rename costs nothing.
2. **Default shortcut:** Control+Option+Space.
3. **Dictation key:** the voice function selector decides, including when text is selected. The current "speak over
   a selection" behavior becomes the `edit_selection` function. Dictate stays the default function.
4. **Cloud brains and screen text:** off by default. A per-brain option ("Let the assistant read text on my screen")
   turns it on for that brain. It is separate from the Ghost Text and Selection Actions context switch, is shown on
   the brain card with a cloud label, and still applies redaction and the secure-field and quiet-app exclusions.
