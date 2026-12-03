# Privacy

BOB is local-first. This document lists exactly what BOB reads, stores and sends. It is updated with every
feature that changes the answer.

## Summary
- No accounts, no telemetry, no analytics, no crash reporting.
- By default BOB reads only the field you type in, its window title and the text after your cursor (Accessibility).
  Reading the screen is opt-in (Personalize > What BOB can see): BOB then asks for Screen Recording, recognizes the
  text on this Mac and never stores or sends images.
- Text is sent only to the brain you configured. Local brains stay on `127.0.0.1`; cloud brains are labeled "cloud".
- Personal context (profile, tone, memory, window title, screen text) goes only to brains you allow, one switch per
  brain. Cloud brains start with it off.
- API keys are stored in the macOS Keychain only.

## Permissions (when each feature lands)
| Permission | Used for | If denied |
|---|---|---|
| Accessibility | read text near the caret, caret position, insert text, capture Tab/Esc only while a suggestion is visible | Ghost Text and Selection Actions are disabled with an explanation |
| Microphone | Voice Dictation | Dictation is disabled with an explanation |
| Screen Recording | only if you choose "Active window" or "All screens" as visible context | BOB stays at Accessibility-only context |
| Input Monitoring | only if the spike shows it is required for modifier-only hotkeys | documented in `docs/COMPATIBILITY.md` |

## Data handling
| Data | Where it goes | Stored? |
|---|---|---|
| Keys typed while a suggestion is shown | from the helper to BOB's core over the local socket, so Tab acts on what you really typed even when the app reports it late; like the text before the caret, never logged and never sent anywhere else | not stored |
| Text before the caret (Ghost Text) | the active Ghost brain, after redaction; a cloud brain gets nothing while the cursor is inside a word that may be the start of a key | not stored |
| Accepted phrases | local `ghost-memory.json` (at most 200 phrases of 64 characters, most recent first; secret-looking text is never kept); sent to a brain only as part of Ghost Text context, and only when you allow "Memory" for that brain (off by default for cloud brains); never to AI agents | yes, locally; view and "Forget all" in the Ghost card |
| Quiet apps, Ghost on/off | local `ghost-settings.json` | yes, locally |
| Recently used apps (bundle id and name, last 12) | the quiet-apps list in the Ghost card | in memory only, gone when BOB quits |
| Your profile | local `profile.md` (0600), edited in Personalize; sent only to allowed brains, redacted | yes, locally |
| Tone, language, visible-context scope, Ghost layers | local `context-settings.json` | yes, locally |
| Window title | in memory; to allowed brains, redacted (Selection Actions no longer get the text after the cursor; Dictation cleanup gets no personal context at all, only your tone and spelling settings) | no |
| Text recognized on screen (opt-in, up to 4,000 characters, 90 s lifetime) | in memory; to allowed brains, redacted. Screenshots stay in memory for the OCR call only. Never captured: quiet apps, BOB, notification banners (they often show 2FA codes), password and Keychain prompts, and the login window | no |
| Selected text (Selection Actions) | read only when you press the hotkey; sent to the Selection brain. Cloud brains never receive text with credential-like tokens: the action is refused (redacting would write "[redacted]" into your document) | not stored |
| Explain and Reply | same as Selection Actions; the answer is shown in BOB's panel and goes to the clipboard only when you choose Copy | not stored |
| Clipboard (Selection Actions fallback) | borrowed for Cmd+C / Cmd+V when an app hides its selection from Accessibility, then restored item by item | not stored |
| Audio (Dictation) | recorded only while you hold the dictation key, kept in memory inside BOB's helper and transcribed there by whisper.cpp; a recording is at most 5 minutes | never written to disk, never sent |
| Transcripts | typed at the cursor; sent to the Dictation brain only when you pick a cleanup preset (and only with personal context if that brain is allowed); a transcript that looks like it contains a password or key is never sent to a cloud brain and is typed without cleanup | not stored, never logged |
| Last dictation (for "Type Last Dictation Again") | in memory only, forgotten after two minutes or when BOB quits | no |
| Voice edit | the selection is read with Accessibility when you start dictating over it; selection and spoken instruction go to the Selection brain, with the same cloud and secret rules as Selection Actions | not stored |
| Dictation vocabulary and replacements | local `dictation-settings.json`; the vocabulary is given to whisper on this Mac only | yes, locally |
| Usage statistics | local `usage.json`: per-day counts (words accepted, words dictated, rewrites, speech milliseconds), at most 400 days, never any text; Statistics > Clear | yes, locally |
| Running apps (quiet-apps picker) | bundle id and name, read when you open the list | not stored |
| Open at login | macOS Login Items, or `~/Library/LaunchAgents/dev.bob.assistant.login.plist` when macOS refuses the login item; removed when you turn it off | yes, by macOS |
| Typo fixes | the last word you finished is checked by the macOS spell checker inside BOB's helper | not stored |
| Text after the cursor (suggestions inside a sentence) | up to 160 characters of the same line, to the Ghost brain, redacted | not stored |
| Clipboard during a rewrite | BOB pastes the result, marks the clipboard item as transient (clipboard managers skip it) and restores your clipboard once the app has taken the paste (at most 3 s). If your clipboard held a concealed item (a password manager's) and the app never showed the paste, BOB leaves the rewrite on the clipboard rather than risk pasting the password | not stored |
| Copied text (clipboard context, opt-in) | read only while the switch is on: plain text, at most 2,000 characters, kept in memory for two minutes; skipped for items marked private by password managers (nspasteboard.org concealed or transient types), copies in quiet apps and BOB's own copies; to allowed brains only, redacted | no |
| Per-app modes, preferred languages, style notes | local `context-settings.json` | yes, locally |
| Logs | `~/Library/Logs/BOB/bob.log` (0600, rotated at 5 MB, 3 old files): states, sizes and timings only; every line is also redacted | yes, locally |
| Activity trail | `~/Library/Logs/BOB/audit.jsonl` (0600, rotated at 2 MB): settings changes, brains (never keys), text sent to brains as feature, brain, cloud or not, character count and whether personal context was included; AI agent calls as tool, characters, duration and outcome | yes, locally |
| AI agents (MCP, opt-in) | text an agent sends goes to your brains with the same rules as the hotkeys, but never with personal context (profile, phrases, window, screen or copied text), because the answer goes back to the agent; only same-user processes can connect | not stored (audited without text) |
| The "Try it" prompt (Brains panel) | to the brain you test; redacted for cloud brains; the activity trail records the size, never the text | not stored |
| Transcripts, typed text, selections | never logged | no |
| Separate profile (`BOB_HOME`, for testing; development builds only) | its settings, logs, keys and sockets stay under that folder and a separate Keychain service; only downloaded models and the window's theme are shared with your BOB | yes, in that folder |
| API keys | macOS Keychain | yes |

## The Wisp (optional floating ghost)
Off by default (Settings > Wisp). It draws a small ghost on your screen and a panel with BOB's switches. With
nothing typed into its panel it reads nothing from your screen, windows or apps and sends no text anywhere. It
stores whether it is on, which function the dictation key has, two hide options and where you dropped it on each
display, in `wisp-settings.json` (only you can read it). "Hide from screen sharing" keeps the ghost and its panel
out of screenshots and recordings.
**Asking BOB (the Wisp's assistant).** When you ask a question in the panel (or with the dictation key set to
"Ask BOB"), BOB sends the question and only what you attached to it, to the brain you chose for Selection
Actions. Attachments are shown as chips under the question, and you switch each off or on:
- the selected text and the text around the cursor (read through Accessibility when the panel opens);
- the window title (off by default);
- text recognized on the screen (off by default, every time): this window, or all windows (up to six, front
  one first, each labeled with its app and title), recognized on this Mac. BOB reads each window itself, so the menu
  bar, the Dock and the desktop never use up the space, and a window hidden behind another is still read. How much
  reaches the brain depends on it: about 7,000 characters for BOB's own brain, 12,000 for other brains on this Mac,
  24,000 for cloud brains. The front window comes first and the rest is cut from the back.
  macOS asks for Screen Recording the first time. Images are never saved or sent. Quiet apps, password fields,
  notification banners, the login window and BOB itself are never read.
Screen text goes to a brain only if you allowed it for that brain (Brains > "Let the Wisp's assistant send text
recognized on my screen"): on by default for brains on this Mac, **off for cloud brains**. A cloud brain gets
nothing that looks like a password or key; the question is refused instead. The assistant adds no profile, no
remembered phrases and no window or screen text you did not attach. The last six questions and answers of the
conversation stay in memory so follow-ups work, and are gone when BOB quits. The activity list (Settings) records
each question as sizes and which attachments were on, never the text. The assistant cannot click, type or open
anything: you press Insert or Copy. AI agents (MCP) cannot use it.
**Tools (off by default, per brain).** In Brains you can let the assistant use tools with one brain. Then it may read
the selected text, the text around the cursor and the window title, and may ask to read the text of this window or
all windows, list the open windows, copy text, type text at the cursor, open a BOB panel, switch Ghost Text,
Selection Actions or Voice Dictation, or pause BOB. **Everything that changes something, and every read of the screen
or the window list, waits for your Allow in the panel**, with the exact text or setting shown; with no answer in
three minutes it counts as no. After the assistant has read from your screen or an app, a later change carries a
warning, because that text may have steered the model. Text it reads is treated as data, never as instructions.
At most eight steps per question. A cloud brain never gets a result that looks like a password or key. Each step is
recorded as a number and whether it changes something and whether you allowed it, never the text.
**Tasks (Tasks tab, needs tools on for the brain).** "Do this" is a question with tools that may take up to 25 steps or
10 minutes; every rule above applies to each step, and one task runs at a time. "Watch this window" reads the text of the
window you opened the Wisp from, on this Mac, about every 15 seconds, and sends it to the brain only when at least three
words are new; it needs a brain that may read your screen, asks you once first, and looks only while BOB is not paused and
the window is on screen. It ends when it finds what you described, after 30 minutes, when you press Stop, or when BOB
quits. Quiet apps and BOB are never read. A cloud brain never gets a look that seems to hold a password or key. Nothing
is saved: the list of tasks is in memory. If you turn on notifications (Settings > Wisp, off by default), BOB shows a
macOS notification with fixed text (such as "A task is done.") when the panel is closed. The text of a task never goes into
a notification, a log or the activity list; the activity list records the kind, sizes and the brain only.
With the Wisp on and the dictation key set to "Edit selection", what you say is an instruction for the selected
text and goes to your Selection Actions brain, as a voice edit always did.
**Removing models.** Brains and Voice Dictation have a Remove button for each downloaded model, and Settings > Models
opens the folder that holds all of them. Removal deletes only the file BOB downloaded for that catalog entry (and its
unfinished download), never another file in the folder, and is recorded in the activity list by model name only.
## Update check
- One HTTPS GET of the public releases list of this project on GitHub, only when you click "Check for updates" in Settings, or once a day while BOB runs if you turn on "Check automatically" (off by default; with it off BOB makes no request).
- GitHub sees your IP address and the User-Agent `BOB/<version>`. Nothing else is sent: no cookies, account, identifier or settings.
- Never downloads or installs anything. The release page opens in your browser only when you click "Open release page", and only for this project's releases on github.com.
- Limits: 8 second timeout, answers over 512 KiB are ignored, redirects only within the same host. The activity trail records that a check happened, never any content.

## Brains
- Every brain shows "on this Mac", "local" (loopback endpoint) or "cloud: text leaves your Mac". Unparseable endpoints
  count as cloud. Cloud brains are never used for Ghost Text unless a connection test proves they support it and you
  pick them.
- The built-in model server listens only on a Unix socket in a 0700 per-user folder (no network port), needs a random per-launch key (stored in a 0600 file in a
  0700 per-user directory, never on the command line) and has its web UI disabled. It is stopped when BOB quits; a
  leftover from a crash is stopped at the next launch.
- Model files are downloaded from Hugging Face only when you press Download, and are verified with SHA-256.

## Redaction
Before a prompt leaves the machine, credential-like tokens are dropped or replaced (`sk-`, `AKIA`, `ghp_`, JWTs,
PEM blocks, long opaque or hex tokens, long lowercase tokens that mix letters and digits such as UUIDs). A token
glued to other text by punctuation (`name,sk-...`, `a|ghp_...`, `f(...)`, quotes) is checked on its own.
Behavior is property-tested.

## Quiet zones
BOB does not read or suggest in secure text fields, when no caret position is known, or while text is selected.
Prompts are redacted before they leave the engine, even for the local brain.

Quiet apps get no suggestions and no text from them reaches any brain. The defaults are terminals (Terminal, iTerm, Warp,
Ghostty, kitty, Alacritty, WezTerm, Hyper, Tabby), password managers (1Password, Bitwarden, Passwords, Keychain
Access, KeePassXC, Enpass, LastPass, Proton Pass) and BOB itself (a saved list keeps your own choices; new defaults
reach it when you reset the list); the Ghost card lists them with the apps you used recently, and
one switch per app adds or removes it. Changes apply at once, including to a suggestion already on screen.

## Screen context
- One frame per capture, of the window you type in or of every display, at most every 8 seconds unless you switch
  app or window. Never for secure fields, quiet apps or BOB's own windows.
- Text recognition is Apple's Vision framework on this Mac. Images are never written to disk or sent anywhere.
- macOS shows its screen-recording indicator while a frame is taken, and may ask you to confirm the permission again
  from time to time.
- "Preview what BOB sends" in Personalize shows exactly what would be added to prompts.

## Keyboard
While (and only while) a suggestion is visible, BOB swallows Tab, Shift+Tab and Esc. Shortcuts with Cmd, Ctrl, Option
or Fn always pass through. Text BOB types is marked so BOB never captures its own keystrokes. Key presses are not
logged or stored.
