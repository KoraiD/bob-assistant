# BOB: Bring Your Own Brain

<p align="center"><img src="assets/bob-icon.png" alt="BOB, a friendly ghost" width="140" /></p>

<p align="center"><em>A friendly ghost that helps you write in every Mac app, with the AI model you choose.</em></p>

BOB is a privacy-first writing assistant for macOS. It works in any app you type in and runs on a model on your
Mac by default (llama.cpp and whisper.cpp). You can also connect Ollama, LM Studio or any OpenAI-compatible service.

## Highlights

- **Works everywhere you type.** Mail, Notes, Slack, your browser, your editor. No copy and paste into a chat window.
- **You choose the brain.** A model on your Mac by default, or Ollama, LM Studio or any OpenAI-compatible service.
- **Private by design.** No accounts, no telemetry. Speech is recognized on your Mac and audio is never saved.
- **Fast.** In our benchmark the first suggestion appears about 90 ms after you stop typing ([details](docs/PERFORMANCE.md)).
- **Yours to configure.** Every shortcut can be changed or turned off.

## Features

### Ghost Text: the next words, right at your cursor

Pause while typing and BOB shows what could come next. `Tab` takes a word, `⇧Tab` takes the rest, `Esc` dismisses.
It also fixes typos as you finish a word, fills the gap when you edit the middle of a sentence, and stays out of
the way of an app's own lists (Slack `@mentions`, emoji pickers). It never suggests in password fields.

<p align="center"><img src="assets/ghost-text.gif" alt="Typing in TextEdit: BOB suggests the next words in a dark chip, Tab and Shift+Tab accept them" width="720" /></p>

### Selection Actions: rewrite in place

Select text, press `⌘⇧J`, and choose: fix grammar, rephrase, shorten, make friendlier or more professional,
summarize, translate, or your own action (each can have its own shortcut). The result replaces the selection and
`⌘Z` undoes it. Explain and Reply show an answer you can copy or insert instead.

<p align="center"><img src="assets/selection-actions.gif" alt="Selecting a sentence in TextEdit, choosing Make professional in BOB's menu, and the sentence being rewritten" width="720" /></p>

### Voice Dictation: speak, and it types

Hold `⌥Space` (or tap it), speak, and clean text appears at the cursor. Speak over a selection to edit it
("make this friendlier"). Recognition runs on your Mac with whisper.cpp in many languages.

### Brains: bring your own

Use BOB's built-in local model, Ollama, LM Studio, or a cloud service. Each brain is labeled, and personal context
goes only to the brains you allow. API keys stay in the macOS Keychain.

### The Wisp: a ghost that stays within reach (optional)
Turn it on in Settings > Wisp and a small ghost floats above your apps. Click it (or press `⌃⌥Space`) for switches
for Ghost Text, Selection Actions and Voice Dictation, a pause button and quick links, and a field to ask BOB a
question. Choose what to attach (the selected text, the text around the cursor, the window title, text recognized
on your screen) and the answer streams in, with Stop, Insert and Copy. It shows dictation in place of the usual
orb, and you choose what the dictation key does: type what you say, use it as an instruction for the selected
text, or ask BOB. It reads nothing until you ask and attach something, and nothing is typed without your click.
With **tools** switched on for a brain (off by default, Brains page) the assistant can also copy or type text, open a
BOB page, switch a feature or pause BOB, but every change, and every read of your screen, waits for your Allow with
the exact action shown. A larger model works better for this; Gemma 4 E4B and Qwen3.5 4B are offered as optional
downloads. The Tasks tab runs a job in the background (up to 25 steps, 10 minutes) or watches a window and tells you when it shows
what you described, optionally with a macOS notification. How it works, what could go wrong and how each risk is tested: [docs/WISP.md](docs/WISP.md).
### Personalize, Shortcuts and AI agents

Tell BOB who you are and how you write (a Markdown profile), choose what it may see, and change or disable any
shortcut in Settings > Shortcuts. Kiro and other MCP clients can use BOB's models too; this is off by default
([docs/MCP.md](docs/MCP.md)).

## Screenshots

<table>
<tr>
<td align="center"><img src="assets/screenshots/overview.png" alt="Overview with the three features and permissions" width="400" /><br /><sub>Overview</sub></td>
<td align="center"><img src="assets/screenshots/ghost-text.png" alt="Ghost Text settings" width="400" /><br /><sub>Ghost Text</sub></td>
</tr>
<tr>
<td align="center"><img src="assets/screenshots/selection-actions.png" alt="Selection Actions with the built-in actions" width="400" /><br /><sub>Selection Actions</sub></td>
<td align="center"><img src="assets/screenshots/voice-dictation.png" alt="Voice Dictation settings and speech models" width="400" /><br /><sub>Voice Dictation</sub></td>
</tr>
<tr>
<td align="center"><img src="assets/screenshots/brains.png" alt="Brains: the built-in model and your own brains" width="400" /><br /><sub>Brains</sub></td>
<td align="center"><img src="assets/screenshots/statistics.png" alt="Statistics: words typed for you and time saved" width="400" /><br /><sub>Statistics</sub></td>
</tr>
<tr>
<td align="center" colspan="2"><img src="assets/screenshots/settings.png" alt="Settings: login, theme and updates" width="400" /><br /><sub>Settings</sub></td>
</tr>
</table>

Screenshots are of BOB 0.5.0-beta.1, taken with `scripts/screenshots.sh`; the GIFs were recorded with
`scripts/record-gifs.sh`, both on the build machine.
Built for **Kiroween 2026** (category: Frankenstein) with [Kiro](https://kiro.dev). The `.kiro` folder holds the
specs, steering, hooks and agents used to build it; [docs/KIRO.md](docs/KIRO.md) explains how.

## Install

Requirements: macOS 14 or later on Apple Silicon. 16 GB of memory is recommended for the default models.

BOB 0.5.0-beta.5 is a beta. Settings > Updates can check GitHub for a newer release and opens its
page; it never downloads anything, and the automatic daily check is off by default.

1. Download `BOB-<version>-arm64.dmg` from [Releases](https://github.com/KoraiD/bob-assistant/releases) and check
   its SHA-256 against the `.sha256` file.
2. Drag BOB to Applications and open it. The release is signed with a Developer ID and notarized by Apple, so
   macOS opens it after the usual "downloaded from the internet" question.
3. The welcome tour asks for **Accessibility** and **Microphone** access and downloads the models it recommends
   for your Mac (about 1.1 GB for writing and 0.6 GB for speech).

## Privacy in short

- No accounts, no telemetry. Your text goes only to the model you choose; cloud models are labeled.
- BOB reads the text around your cursor through Accessibility. Reading the screen is opt-in and recognized on
  your Mac; images are never saved or sent.
- Audio stays in memory and is transcribed on your Mac. API keys live in the macOS Keychain.
- Logs and the activity list (Settings) contain sizes and timings, never your text.

- The Wisp's assistant sees only what you attach, asks before it changes anything, and treats text from your screen as
  data, not as instructions ([docs/WISP.md](docs/WISP.md)).
Details: [docs/PRIVACY.md](docs/PRIVACY.md) and [docs/SECURITY.md](docs/SECURITY.md).

## Build from source

You need Node.js 20+, Rust 1.89+ and the Xcode command line tools (Swift 6).

```bash
git clone https://github.com/KoraiD/bob-assistant.git && cd bob-assistant
make setup        # JavaScript dependencies
make sidecars     # llama.cpp server, pinned and SHA-256 verified
make whisper      # whisper.cpp framework, pinned and SHA-256 verified
make app          # signed BOB.app in src-tauri/target/debug/bundle/macos
make check        # everything CI runs: formatting, lints and all tests
```

`make app` signs with `BOB_SIGN_IDENTITY` when it is set, so macOS keeps your permission grants between builds.
`make release` builds the DMG ([docs/RELEASE.md](docs/RELEASE.md)). `make help` lists every task.

## How it fits together

```
React UI  ── Tauri IPC ──  Rust core  ── Unix socket ──  Swift helper (Accessibility, keys, overlays, microphone, whisper.cpp)
                              │
                              ├── llama.cpp server on this Mac (private Unix socket, per-launch key)
                              ├── Ollama, LM Studio or a cloud API
                              └── MCP control socket (only while AI agents are allowed)
```

More: [ARCHITECTURE](docs/ARCHITECTURE.md) · [PERFORMANCE](docs/PERFORMANCE.md) ·
[COMPATIBILITY](docs/COMPATIBILITY.md) · [DESIGN](docs/DESIGN.md) ·
[CHANGELOG](CHANGELOG.md)

## License

[MIT](LICENSE). Third-party components and model licenses: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
