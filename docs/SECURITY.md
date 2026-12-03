# Security

What BOB protects, how, and how it is checked. Privacy (what data goes where) is in [PRIVACY.md](PRIVACY.md).

## Threat model in short
- **Assets:** what you type, select and say; your profile; API keys for cloud brains.
- **Trust boundary 1, other local processes:** the core and the helper talk over a Unix socket in a per-user 0700
  directory (socket 0600). The built-in model server listens only on a Unix socket in that folder
  (`llama.sock`, no TCP port that another process could take first), needs a random per-launch key (read from a
  0600 file, never on the command line), and has its web UI off.
- **Trust boundary 1b, the launch environment:** another process of the same user can start BOB with any
  environment variables. Release builds ignore them for every choice of program or folder (see the table).
  BOB does not check its helper's and model server's signatures before starting them: they sit inside the signed,
  notarized bundle, which macOS (App Management) protects from other apps.
- **Trust boundary 1c, model files:** the models folder is writable by any process of the user. Models are hashed
  before they are loaded (see the table). A file changed in the moment between the check and the load, or while
  it is loaded, is not detected.
- **Trust boundary 2, the network:** only the brains you configure and Hugging Face downloads (pinned URLs,
  SHA-256 verified before install).
- **Trust boundary 3, the web view:** strict CSP (`default-src 'self'`, no remote scripts, no `eval`). IPC is limited
  to BOB's own commands; every input is bounded or validated in Rust (endpoints, file sizes, labels, languages,
  hotkeys, model ids).

## Rules the code enforces (with tests)
| Rule | Where |
|---|---|
| API keys only in the macOS Keychain, never in files, logs or `Debug` output | `brain/secrets.rs`, `brain/service.rs`, `brain/client.rs` tests |
| API keys are never sent over plain http to a server outside this Mac (and the form says why) | `HttpBrain::new`, `validateDraft` |
| Brain endpoints may not carry credentials (a user name or password, or a `key`/`token`-style query parameter): they would sit in brains.json in plain text | `Registry::validate` (test) |
| Loopback brains bypass system proxies; cloud brains may use them | `HttpBrain::new` |
| Brain requests never follow redirects (a server on this Mac could otherwise forward your text to any address without the cloud rules); a redirect is shown as an error. Model downloads do follow them, to Hugging Face's CDN, and are SHA-256 verified | `HttpBrain::new`, sidecar clients (test with a server answering 307) |
| While the cursor is inside a word that may be the start of a credential (a known key prefix, or 6+ characters mixing letters and digits), a cloud Ghost brain gets no request; once the word ends, redaction decides. Limit: a finished token without a known prefix is recognized only from 32 characters, so a short password typed into a document still reaches a cloud Ghost brain | `redact::unfinished_secret`, `ghost/engine.rs` (simulator: `sim::settings`) |
| Text the user did not write (window title, screen, copied text) cannot make a rewrite replace the selection with something else: a built-in rewrite's answer must keep 40% of the selection's words, or the text stays unchanged; rewrites and cleanups never get the text after the cursor. Measured on the default model with planted instructions: 12 of 48 runs hijacked before, 0 of 60 replaced after | `actions::keeps_the_text`, `context::chat_system_opts`, `selection::engine` (`injection_rate`) |
| Credential-like tokens are redacted from prompts; text that contains them is never sent to a cloud brain by Selection Actions or by Dictation cleanup (the raw transcript is typed instead) | `ghost/redact.rs`, `selection/engine.rs`, `dictation/engine.rs` (simulator: `sim::dictation`) |
| Secure (password) fields are never read, typed into or captured. The last check before typing fails closed: nothing is typed while macOS secure input is on (`IsSecureEventInputEnabled`), into a password field, or when the focused field cannot be read; the core shows why | helper `AXReader`, `SelectionIO`, `InsertGuard` (tests); engines |
| The Wisp's assistant reads only what you attach; attachments and tool results are fenced as data; nothing it does changes anything without your click. With tools on, every change and every screen or window-list read waits for an Allow that shows the exact action (no answer in 180 s is a no), a later change after a read carries a warning, a call is validated against the catalog, at most 8 steps run, and a cloud brain never gets a credential-like result. Full threat table in [WISP.md](WISP.md) | `assistant.rs`, `assistant_tools.rs` (tests incl. `no_side_effect_without_a_yes`), `WispAssistant.swift` (`pickTarget` test) |
| Tasks and watches: one at a time, 25 steps and 10 minutes (watch 30 minutes), Stop frees the slot, the watch asks once before reading, looks only while BOB is not paused and the window is on screen, skips quiet apps and BOB, asks the brain only when 3+ words are new, and notifications carry fixed text only. Threats W16 to W19 in [WISP.md](WISP.md) | `assistant/jobs.rs`, `WatchGuard` (tests) |
| The built-in model server runs without a hidden thinking pass (`--reasoning off`), and a thinking model is asked to think only for the assistant's tool steps, and only the built-in server is sent that field | `brain/sidecar.rs`, `dialect::chat_body` (tests) |
| A model can be removed only by its catalog id, never by a path: the file is the catalog file in the models folder (and its `.part`), nothing else in the folder is touched; "Open models folder" runs `/usr/bin/open` on BOB's own folder | `BrainService::remove_model`, `models_open_folder` (tests `only_catalog_models_can_be_removed_never_a_path`) |
| One BOB per user (an exclusive lock), so a second copy cannot take over the helper socket | `native_ipc::acquire_instance_lock` |
| Screenshots for screen context stay in memory for the OCR call only | `ScreenContext.swift` |
| Audio stays in the helper's memory, never on disk | `AudioRecorder.swift`, `Transcriber.swift` |
| Downloads: pinned URL, size cap, SHA-256 before install, resumable | `brain/models.rs` (property test) |
| Models are hashed again once per launch before llama-server or whisper loads them; the result stays in memory, tied to the file's device, inode, size, mtime and ctime, so any change is checked again. A file that does not match (or a symlink in its place) is never loaded; a mismatch deletes it and asks for a new download | `models::verified`, `BrainService::start_builtin`, dictation engine (tests) |
| Third-party binaries (llama-server, whisper.xcframework): pinned version and SHA-256 | `scripts/versions.env`, fetch scripts |
| Files with personal data are created 0600, written to a temporary file, synced, then renamed; the settings folder is 0700 | `fsutil.rs` (test) |
| A brain server cannot exhaust memory: 8 MB per streamed answer, 64 KB per error body, 4 MB per SSE event | `brain/client.rs`, `brain/sse.rs` (tests) |
| Local sockets accept only processes of the same user (`getpeereid`), and the helper must say hello within 5 s | `native_ipc.rs`, `mcp.rs` (tests) |
| The helper socket accepts only the helper process BOB itself started (`LOCAL_PEERPID` against the supervised PID): no other process of the user, not even a copy of the real helper, can drive BOB's brains or lock the helper out | `native_ipc::peer_allowed`, `Supervisor` (tests) |
| AI agents (MCP) are off by default; when on: same rules as the hotkeys but no personal context in their prompts (an agent, or a web page steering it, could otherwise collect it through the answers), 60 calls per minute across all connections, 256 KB per request, every call audited | `mcp.rs`, `selection::engine::rewrite`, `ghost::engine::suggest_once` (tests) |
| Logs and the activity trail never contain text; every log line and audit value is redacted as a safety net. A panic is logged with its location; a message that quotes values (backticks or quotes, as Rust's slicing and `unwrap` messages do) is withheld, others are cut to one line of 200 characters | `logging.rs`, `audit.rs`, `panic_summary` (tests) |
| One panicked thread cannot take the rest of BOB down through poisoned locks; panics are logged and audited | all `Mutex` use, `install_panic_hook` |
| Clipboard context skips concealed and transient pasteboard items and quiet apps | `ClipboardWatcher.swift` (tests) |
| A borrowed clipboard goes back only after the app took the paste (its field changed) or after 3 s, and a concealed one never blindly; a copy that arrives after the 0.4 s timeout still gets your clipboard back | `SelectionIO`, `PasteRestore` (tests) |
| Release builds: Developer ID signature with hardened runtime and secure timestamp; credentials stay in the keychain, never in files or CI | `scripts/build-release.sh`, docs/RELEASE.md |
| Typo fixes delete only the exact word they were made for, and never in a password field | `HelperRuntime.swift` (`replace_before_caret`) |
| Release builds start only their own bundled programs and use only their own folders: the development overrides (`BOB_HOME`, `BOB_NATIVE_PATH`, `BOB_LLAMA_SERVER`, `BOB_CONTROL_SOCKET`) are read in debug builds only, and at launch BOB removes them and takes `HOME`, `TMPDIR` and `PATH` from the system, not from whoever started it (`open --env`, a login item). System tools run by absolute path | `paths::dev_env`, `paths::harden_environment` (tests), `supervisor::locate_helper`, `brain/sidecar.rs` |

## Known gaps
- The older hotkey pickers (`selection_set_settings`, `dictation_set_settings`) do not run `shortcuts::validate`, so a
  preset there can duplicate a remapped Ghost key or another shortcut. The effect is a conflicting binding, not a
  privacy issue; the Shortcuts section refuses such duplicates.

## Dependency advisories
`make audit` runs `cargo audit` (RustSec) and `npm audit`; CI runs both on every push.

Audit of 2026-11-24:
- Rust: 9 advisories fixed by semver-compatible updates. They were rustls 0.23.43 to 0.23.46 and rustls-webpki to
  0.103.17 (TLS for cloud brains and downloads), plus quinn-proto, quinn-udp and cookie. Three informational warnings
  remain, none exploitable here: `chrono` and `proc-macro-error` are unmaintained transitive dependencies, and `glib`
  belongs to Tauri's Linux backend, which is not compiled on macOS.
- npm: production dependencies had none. Dev-only Vitest 3 had two critical and one moderate advisory (tests never
  ship in the app); upgraded to Vitest 5. Now 0.

## Reporting
Open a private security advisory on the GitHub repository.
