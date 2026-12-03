# Changelog

All notable changes to BOB. The format follows [Keep a Changelog](https://keepachangelog.com/), and versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]
## [0.5.0-beta.6] - 2026-12-03
A beta that lets you remove downloaded models and fixes Wisp questions that could stay stuck.
### Added
- Remove a downloaded model: a Remove button (with a short confirmation) on every downloaded model in Brains and on the
  speech models in Voice Dictation. Removing the model that is in use says what stops (BOB's own brain, or dictation)
  and does it; the model can be downloaded again. An unfinished download of it goes too. Settings > Models has
  "Open models folder", which shows the one folder that holds every downloaded model in Finder.
### Fixed
- A question in the Wisp's panel could stay on "Thinking" for good when a newer question replaced it (for example a
  spoken one), which also kept you from asking again. The panel is now told the question was stopped.
- Asking in the chat, or starting a new chat, while a background task waited for your Allow dropped that answer,
  which counted as "no". A task's questions are now kept apart from the chat's.
## [0.5.0-beta.5] - 2026-12-02
A beta with the Wisp: an optional floating ghost with a panel, an assistant, tools and background tasks. It is off until you turn it on in Settings > Wisp.
### Added
- The Wisp, an optional floating ghost (Settings > Wisp, off by default). It stays above your apps on every
  Space, can be dragged to a screen edge, and opens a panel with switches for Ghost Text, Selection Actions and
  Voice Dictation, a pause button and links to BOB's panels. While it is on it shows dictation instead of the
  orb, and you choose what the dictation key does: type what you say, or use it as an instruction for the
  selected text. It reads nothing from your screen. Its shortcut is Control+Option+Space (Settings > Shortcuts). A close
  button on the ghost (it appears when the pointer is over it) and a menu item in its panel turn it off at once.
  The Wisp has its own page in the side menu.
  The panel's dropdowns are drawn inside it, so they stay open. A question about the screen with nothing attached
  offers to attach the text of this window, and each answer says what was used. BOB says when it cannot see
  something instead of guessing.
- Tools for the assistant (off by default, per brain: Brains > "Let the Wisp's assistant use tools"). With a capable
  model it can read your selection or window, copy or type text, open a BOB panel, switch Ghost Text, Selection
  Actions or Voice Dictation, or pause BOB. Every step that changes something, and every read of the screen or the
  window list, waits for your Allow in the panel, with the exact action shown. The default small model uses tools
  in about half of the cases; a larger one (Qwen3 4B) in about 8 of 10.
- Ask BOB: the Wisp's panel has a question field. Choose what to attach (the selected text, the text around the
  cursor, the window title, text recognized on your screen) and the answer streams into the panel, with Stop,
  Insert and Copy, and the last questions stay in the panel. A question keeps running when you click another app:
  the ghost shows a turning ring while it works and a dot when the answer is ready. Nothing is typed without your click. Screen text is off unless you attach it, and a cloud
  brain only gets it if you allow that for the brain (Brains). With the dictation key set to "Ask BOB" you can
  ask by voice. A cloud brain never gets anything that looks like a password or key.
- Tasks that keep running, in the new Tasks tab of the Wisp's panel (needs tools on for the brain). "Do this" works on a job
  with tools for up to 25 steps or 10 minutes; "Watch this window" reads the window you started it from about every
  15 seconds on this Mac and asks the brain only when the text changed, until it shows what you described (it stops after
  30 minutes). One runs at a time, with Stop. A watch asks once before it starts, skips looks while BOB is paused or the
  window is hidden, and never reads a quiet app. The ghost shows the ring while it works and a dot when it needs you or
  is done. An optional macOS notification (Settings > Wisp, off by default) says so with fixed text when the panel is
  closed.
- Two optional models in Brains > Built-in models (marked experimental, Apache-2.0, SHA-256 verified): Qwen3.5 4B and
  Gemma 4 E4B. Gemma 4 E4B picked the right first tool step in 12 of 12 test cases (the default model: 6 of 12).
  They are also more likely to follow instructions hidden in text you attach, so the default stays the small model
  ([docs/PERFORMANCE.md](docs/PERFORMANCE.md)). Thinking is off for the built-in server and on only for the assistant's
  tool steps.
- docs/WISP.md: how the Wisp works, a safety analysis (19 threats, each with the tests that check it) and how to test it.
### Changed
- The window no longer scrolls as a whole: the side menu and the page scroll on their own, so in a small window the BOB
  name no longer slides under the window buttons.
- The Test button in Brains says what it checked ("Working · Ghost Text answers · instructions answer" for the
  built-in brain) and explains itself in a tooltip.
### Fixed
- The Test button always failed for the built-in brain ("neither completions nor chat worked"): the probes ask for one
  or two tokens, and the server ending them at that limit was counted as a failure.
- A tool call the model wrote after a sentence ("OK, I will copy it. {"tool": ...}") was shown as plain text, so no
  Allow card appeared and nothing happened. It is now treated as a tool call.
## [0.5.0-beta.4] - 2026-11-30
A beta build with a fix for reopening the window.
### Fixed
- A running BOB whose window was closed could not be brought back by clicking its Dock icon, opening it again
  from Finder or Spotlight, or switching to it: nothing happened. These now show the window.
## [0.5.0-beta.3] - 2026-11-29
A beta build with a dictation fix.
### Fixed
- Voice Dictation with "After speaking" set to Clean up (or another preset) sometimes typed something from the
  screen or an earlier session instead of what you said. The small model sometimes followed that background
  instead of your words. Cleanup now gets only the transcript (plus your tone and spelling settings), and an
  answer that keeps almost none of the words you said is not typed; the raw transcript is typed instead.
## [0.5.0-beta.2] - 2026-11-29
A beta build with two fixes.
### Fixed
- Lists with a scroll bar (quiet apps, remembered phrases) keep their buttons clear of the bar.
- Personalize: typing in the profile no longer jumps the cursor to the end or puts old text back when the autosave runs.

## [0.5.0-beta.1] - 2026-11-29
A beta (pre-release) build.
### Added
- Check for updates: a button in Settings (Updates) asks GitHub for the newest release and opens its page. It never
  downloads anything. An optional daily check is off by default; with it off BOB makes no request.
- Settings > Shortcuts: change or turn off every BOB shortcut, including the Ghost Text keys (accept word, accept
  all, dismiss). BOB refuses combinations macOS uses and keys that would steal normal typing.
- The Overview shows your real shortcuts instead of the defaults.
### Changed
- The Selection and Dictation shortcuts can be turned off.
- The app bundle now carries the full license texts of every component it ships (`THIRD_PARTY_LICENSES.txt`).
- Language model downloads are pinned to a fixed revision, so a changed upstream file cannot be swapped in.
- A settings file that cannot be read is kept aside as a `.corrupt` copy instead of being overwritten.
- Swift code is checked by SwiftLint in strict mode.
- The Settings option pickers work with the arrow keys and have a single tab stop.
- Profile edits whose save fails when you leave the page come back on your next visit instead of being lost.
### Security
- Text you did not write (a web page's title, text on screen, copied text) can no longer make Selection
  Actions replace your selection with something else: a rewrite that keeps too little of your text is not used.
- Only the helper BOB starts can connect to it. Before, any program of yours could pretend to be the helper
  and use your brains, including a cloud brain whose key it cannot read.
- BOB's own model server listens on a private socket in your user folder instead of a network port, so no other
  program can take its place.
- Screen context ("All screens") never captures notification banners (2FA codes), password prompts or the
  login window.
- A brain endpoint with a password or key in its address is refused; the API key field keeps keys in the
  Keychain instead of the settings file.
- More apps are quiet by default: the KeePassXC, Enpass, LastPass and Proton Pass password managers and the Hyper
  and Tabby terminals.
- AI agents (MCP) no longer get your personal context (profile notes, remembered phrases, window title, screen
  or copied text) in their prompts. An agent, or a web page steering it, could otherwise collect it through the
  answers.
- Selection Actions put your clipboard back only after the app has taken BOB's paste. Before, a busy app could
  paste your previous clipboard (perhaps a copied password) instead of the rewrite.
- Release builds ignore the development environment variables (`BOB_HOME`, `BOB_NATIVE_PATH`,
  `BOB_LLAMA_SERVER`, `BOB_CONTROL_SOCKET`) and take `HOME`, `TMPDIR` and `PATH` from the system. Before, another
  program could start BOB with its own helper and have it run with BOB's Accessibility and Microphone permissions.
- Models are checked (SHA-256) once per launch before they are loaded. A model file that changed after its
  download is deleted, and BOB asks you to download it again. The check takes about half a second for the default
  model.
- Dictation cleanup no longer sends a transcript that looks like it contains a password or key to a cloud brain;
  BOB types the transcript as you said it instead.
- Ghost Text sends nothing to a cloud brain while you are typing what may be the start of a key or password
  (a known key prefix, or six or more characters mixing letters and digits). Before, up to 31 characters of a key
  could reach it before redaction recognized the key.
- Brain requests no longer follow redirects. A server on this Mac could answer with a redirect and have your
  text sent to another address without the cloud rules; BOB now shows the redirect as an error.
- BOB no longer types when it cannot check the field at the cursor, or while macOS secure input is on. Before, a
  failed Accessibility read let text be typed even into a password field. BOB shows why it did not type. Dictation
  into apps without Accessibility now stops with that message; the text stays in Type Last Dictation Again for two
  minutes.
- A crash report in the log no longer quotes the values in Rust's panic message, which could include a piece of
  the text being typed. The location is still logged.
- "Try it" in the Brains panel redacts credentials for cloud brains and appears in the activity trail, like every
  other way text leaves BOB. The activity trail also explains withheld dictations and deleted model files.
- Redaction also finds keys glued to other text by punctuation (CSV, tables, code, quotes) and long lowercase
  tokens that mix letters and digits, such as UUIDs.
### Fixed
- Ghost Text: pressing Tab or Shift+Tab while a suggestion is still arriving no longer inserts half a word
  ("vers" for "version"). Shift+Tab takes the whole words that are there; Tab on a word that may still grow
  waits a moment for it.
- Selection Actions and Dictation cleanup no longer see the text after the cursor. The default model often
  answered Fix grammar with that text instead of fixing the selection.
- A Quit sent to BOB's helper (`tell application id "dev.bob.assistant.native" to quit`, or a logout) quits all
  of BOB instead of only the helper.
- Model downloads: Cancel works on a stalled connection, a download that receives nothing for 30 seconds stops
  (try again to resume it), and downloads use the system proxy.
- A timed pause ("for an hour", "until tomorrow") ends on time for Ghost Text even when the Mac slept in
  between. Before, Ghost Text could stay paused for hours after the menu bar said BOB runs.
- Selection Actions never replace text with an answer that was cut off at the brain's length limit; BOB says
  so instead. BOB's own brain refuses selections over 3,000 characters up front, and long selections in
  languages like Hungarian get enough room for their rewrite.
- Dictation cleanup types what you said when the cleanup was cut off, answered you instead ("Sure, I can help
  with that"), or (Clean) dropped more than half of it.
- Ghost Text: a suggestion cut off at the brain's length limit keeps only whole words.
- Voice edit works: select text, hold the dictation key and say what to do with it ("make this friendlier").
  Before, the spoken instruction was typed over the selection.
- While BOB is paused, the dictation key no longer starts a recording behind the "BOB is paused" message.
- Ghost Text: a suggestion disappears as soon as its last word is taken, and Tab on a suggestion inside a
  sentence takes each word with its space.
- Ghost Text now works in an app that comes to the front while it is still launching (a new TextEdit or Mail
  window); before, suggestions only started after switching away and back.
- Ghost Text: an accepted suggestion no longer waits for the phrase memory to be written to disk (5.6 ms
  median before).
- Ghost Text typo fixes: a fix never deletes characters you typed after the word, and BOB asks the model
  nothing about the half-corrected word.
- Ghost Text in documents longer than 2,000 characters: typing through a suggestion works again instead of
  asking the model at every key.
- Ghost Text in Chrome, Electron and other apps that report text late: a quick second Tab takes the next word
  instead of the same one again; Tab right after typing part of a suggestion finishes the word ("you", not
  "yyou"); a Backspace right after Tab is seen; a word that arrives after Tab no longer brings the accepted word
  back; typing through a suggestion that is still arriving never leaves part of a word.
- Ghost Text: moving the cursor inside a suggestion you typed through hides it instead of gluing it on.
- Ghost Text: apps with smart quotes ("don't" becomes "don’t") keep the suggestion.
- Ghost Text: a Tab or Esc that comes too late for a suggestion reaches the app instead of being lost.
- Ghost Text: a suggestion no longer ends in the middle of a word ("…of the repo") when it reaches six words
  or the length limit; one very long word (a URL) is not suggested cut off.
- Ghost Text: Tab on a suggestion inside a sentence keeps its space ("latest report", not "latestreport").
- Ghost Text: a word with characters such as the Kelvin sign no longer stops the suggestion.
- Ghost Text: a suggestion that was dismissed with `Esc` while it was still arriving no longer comes back.
- Ghost Text: `⇧Tab` inserts what was on screen (finishing its last word), not words that arrived after the
  key press.
- Ghost Text: line breaks the model writes out as text (`\n`) end the suggestion instead of being inserted.
## [0.1.0] - 2026-11-26

The first release, built for Kiroween 2026.

### Ghost Text
- Suggestions at the caret in any app: `Tab` takes a word, `⇧Tab` the rest, `Esc` dismisses. Typing the suggested
  characters keeps it, without a new model call.
- Typo fixes from the macOS spell checker: after a misspelled word, Tab replaces it.
- Suggestions inside a sentence that fill the gap using the words after the cursor.
- Stays out of the way of an app's own completion: `@mentions`, `#channels`, `:emoji:` and `/commands`.
- Optional context: remembered phrases, the window title, text on screen, recently copied text and your languages.
- Suggestions in a language you do not write are dropped.
- Quiet apps (terminals and password managers by default), never in password fields.
- A per-app chip nudge for apps that report the cursor a little off.
- After the Mac wakes from sleep, BOB's own model and the speech model are warmed up again.
- Runaway model output (a character repeated eight or more times, such as "1000000000000") is never shown.
- Typing never waits for BOB: the key tap runs on its own thread and Accessibility calls to a busy app time out
  after 0.4 s.

### Selection Actions
- `⌘⇧J` on selected text: fix grammar, rephrase, shorten, friendlier, professional, summarize, translate, or your
  own actions. Paste-based replacement that `⌘Z` undoes in one step.
- Optional preview before replacing (`⏎` replaces, Copy keeps your text, `Esc` discards).
- Explain and Reply: the answer appears in the panel to copy or insert after the selection; nothing is replaced.
- A shortcut per custom action (`⌃⌥1` to `⌃⌥9`) runs it on the selection without the menu.
- Results are checked for the expected language, retried, and translated if needed.

### Voice Dictation
- Hold or tap `⌥Space`, speak, and the text appears at the cursor; whisper.cpp runs on the Mac.
- Voice edit: speak over a selection to change it ("make this friendlier").
- Vocabulary, text replacements, cleanup presets, start and stop sounds, the last dictation kept for two minutes,
  and an optional idle unload of the speech model.

### Brains and personalization
- BOB's own model (llama.cpp), Ollama, LM Studio or any OpenAI-compatible service; one brain per feature.
- A Markdown profile, tone, languages, US or UK spelling, quote style, style notes and per-app modes.
- Personal context goes only to brains you allow; cloud brains start with it off.

### App
- A Mac-style window with the haunted theme (Midnight, Daylight, Match macOS), a ghost that follows the mouse, and
  a live status orb.
- Welcome tour with permissions and a model recommendation for your Mac.
- Menu bar controls, pause (an hour, until tomorrow, until resumed), open at login, Dock icon option, ⌘1 to ⌘8.
- Statistics: words BOB typed for you and time saved (counts only).
- AI agents (MCP): `bob-mcp` and a Skill file for Kiro and other agents, off by default.
- Logs with five levels and an activity list of everything that matters for privacy, without your text.
- Signed and notarized release DMG with the model server and speech engine inside.

### Privacy and security
- No accounts and no telemetry. API keys only in the Keychain. Local servers bind to `127.0.0.1` with a
  per-launch key.
- Credential-like text is redacted from prompts and never sent to cloud brains by Selection Actions.
- Private (0600) settings files written atomically; local sockets accept only your own user; answers from a
  brain are size-limited; a crashed task cannot break the rest of the app.

### Fixed before release (found by tests and the owner's reports)
- In Chrome, a suggestion could repeat text already typed, because Chrome reports the caret before the text.
- A suggestion could stay frozen after switching windows in the same app.
- Ghost Text did not appear on the first line of a TextEdit document (the caret was reported one line too high).
- Selection Actions replacements were not undoable in some apps.
- Typing could freeze for a second or more and lose characters while an app was slow to answer Accessibility.
- Menu rows in the action panel were drawn at the top of each row instead of centered.
- Screen text could leak into rewrites.
- A Vietnamese suggestion appeared after Hungarian text.
- The Settings view could freeze the window (a lock taken twice).
