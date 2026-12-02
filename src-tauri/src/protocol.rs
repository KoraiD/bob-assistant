//! Wire protocol between the Rust core and the Swift helper (`bob-native`).
//!
//! Transport framing is newline-delimited JSON (one object per line, UTF-8). Every object has a
//! `type` field. Unknown `type` values decode to the `Unknown` variant so a newer peer can never
//! crash an older one (requirement NB-3). Byte chunking never affects decoding (NB-4).
//!
//! The Swift mirror lives in `native/bob-native/Sources/BobNativeCore/Protocol.swift`; both sides are
//! tested against the shared fixtures in `native/bob-native/Tests/Fixtures/`.
//!
//! PRIVACY: events can carry text typed by the user (`TextState::before_caret`). They must never be
//! logged (NB-8). `Debug` for those payloads is redacted below.

use serde::{Deserialize, Serialize};
use std::fmt;

/// Bumped on every incompatible schema change. Both sides refuse to talk on a mismatch (NB-2).
/// v3: personal context (`context_state`, `screen_text`, `set_context_mode`, `request_screen_recording`,
/// `permissions.screen_recording`) and Selection Actions (`selection`, `menu_choice`, `menu_cancel`,
/// `replace_result`, `show_menu`, `menu_status`, `hide_menu`, `replace_selection`, `set_hotkey`) and Voice
/// Dictation (`dictation_key`, `transcript`, `dictation_error`, `dictation_status`, `set_dictation`,
/// `start_recording`, `stop_recording`, `orb`).
/// v4: typo fixes (`typo`, `replace_before_caret`), clipboard context, preview, dictation sounds.
/// v5: shortcuts for custom actions (`set_action_hotkeys`, `selection.action`) and `woke` after sleep.
/// v6: configurable shortcuts. `set_hotkey` takes an optional hotkey (null = off) and `set_ghost_keys` remaps
/// the three Ghost Text keys. The `Key` names `tab`, `shift_tab` and `escape` are ROLES (accept word, accept
/// all, dismiss), not physical keys.
/// v7: the Wisp, an optional floating assistant (`set_wisp`, `wisp_moved`, `wisp_action`).
pub const PROTOCOL_VERSION: u32 = 7;

/// Longest accepted line in bytes. Longer lines are dropped, not buffered without bound.
pub const MAX_LINE_BYTES: usize = 1 << 20;

/// A rectangle in screen points, **top-left origin** (Accessibility coordinates).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

/// Microphone permission as reported by macOS.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MicStatus {
    Granted,
    Denied,
    Undetermined,
}

/// Keys the helper captures, and only while the core has asked it to (`CaptureKeys { active: true }`).
/// These are roles: `Tab` accepts a word, `ShiftTab` accepts all, `Escape` dismisses. The physical keys
/// default to Tab, Shift+Tab and Esc and can be remapped with `SetGhostKeys` (protocol v6).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Key {
    Tab,
    ShiftTab,
    Escape,
}

/// What a key that reached the app did, as the helper's key tap saw it (code review GT-01).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EditKind {
    /// Typed `text` at the caret.
    Type,
    /// Deleted the character before the caret.
    Backspace,
    /// Anything else that may change the text or move the caret (arrows, Return, shortcuts).
    #[serde(other)]
    Other,
}

/// How much of the screen BOB may read for context (personal-context spec, PC-4).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ContextScope {
    /// Accessibility only: window title and the focused field's text. No Screen Recording permission.
    #[default]
    Accessibility,
    /// Plus the text visible in the frontmost window (screen capture + on-device OCR).
    ActiveWindow,
    /// Plus the text visible on every display.
    AllScreens,
}

/// Where the helper read the selection from (SA-2).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SelectionSource {
    /// `AXSelectedText` of the focused element.
    Accessibility,
    /// Cmd+C with the clipboard saved and restored.
    Copy,
}

/// A global hotkey: macOS virtual key code plus modifiers ("cmd", "shift", "option", "control").
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Hotkey {
    pub key_code: u32,
    pub modifiers: Vec<String>,
}

/// A custom action's own shortcut; `index` is its place in the user's custom actions.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ActionHotkey {
    pub index: u32,
    pub hotkey: Hotkey,
}

/// Where the Wisp sits on one display (protocol v7). `display` is an opaque id the helper made up.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WispPosition {
    pub display: String,
    pub x: f64,
    pub y: f64,
}
/// The switches the Wisp's panel shows, so it never disagrees with the Settings cards (protocol v7).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct WispSwitches {
    pub ghost: bool,
    pub selection: bool,
    pub dictation: bool,
    pub paused: bool,
}
/// What the Wisp's assistant may do right now (protocol v7, phase 2): the brain it would use, and whether that
/// brain may read text recognized on the screen (off by default for cloud brains, spec FA-13a).
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct WispAssistant {
    /// A brain that can follow instructions is assigned.
    pub ready: bool,
    /// Its name, for the panel ("Answers come from ...").
    pub brain: String,
    /// The brain is not on this Mac: the panel says so.
    pub cloud: bool,
    /// The screen text chip may be used with this brain.
    pub screen: bool,
    /// Tools are on for this brain, so the Tasks tab can run tasks (phase 4).
    #[serde(default)]
    pub tools: bool,
}
/// What the user attached to a question, gathered by the helper (protocol v7, phase 2). A field that is `None`
/// was not attached. Never logged.
#[derive(Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct AssistantContext {
    /// Bundle id of the app the user was in.
    #[serde(default)]
    pub app: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub window_title: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selection: Option<String>,
    /// Text of the focused field.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub field: Option<String>,
    /// Text recognized on the screen.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub screen: Option<String>,
}
impl fmt::Debug for AssistantContext {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let len = |o: &Option<String>| o.as_ref().map(|t| t.chars().count());
        f.debug_struct("AssistantContext")
            .field("title_chars", &len(&self.window_title))
            .field("selection_chars", &len(&self.selection))
            .field("field_chars", &len(&self.field))
            .field("screen_chars", &len(&self.screen))
            .finish()
    }
}
/// How far an assistant answer has come.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AssistantState {
    Thinking,
    Streaming,
    Done,
    Error,
}
/// What the dictation orb shows (VD-3).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OrbState {
    Hidden,
    Listening,
    Thinking,
    Done,
    Error,
}

/// Messages sent by the Swift helper to the core.
#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum NativeEvent {
    Hello {
        version: u32,
        pid: u32,
    },
    Permissions {
        accessibility: bool,
        microphone: MicStatus,
        #[serde(default)]
        screen_recording: bool,
    },
    Focus {
        app_bundle_id: String,
        app_name: String,
        secure: bool,
        editable: bool,
    },
    TextState {
        app_bundle_id: String,
        secure: bool,
        before_caret: String,
        selection_len: u32,
        caret: Option<Rect>,
    },
    /// Surroundings of the focused field, sent when they change (PC-3): the focused window's title and
    /// the text after the caret (bounded). Never sent for secure fields.
    ContextState {
        app_bundle_id: String,
        window_title: Option<String>,
        after_caret: String,
    },
    /// Text recognized on screen (PC-4), only when the core enabled a capture scope and Screen
    /// Recording is granted. `ms` is how long capture + OCR took.
    ScreenText {
        scope: ContextScope,
        app_bundle_id: String,
        text: String,
        ms: u32,
    },
    /// The Selection Actions hotkey was pressed (SA-1). `text` is empty when nothing is selected or the
    /// field is secure (never read, SA-10). `anchor` is the selection's bounds when known.
    Selection {
        app_bundle_id: String,
        text: String,
        secure: bool,
        source: Option<SelectionSource>,
        anchor: Option<Rect>,
        /// Set when a custom action's own shortcut was pressed (its index): run it without the menu.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        action: Option<u32>,
    },
    /// The Mac woke from sleep: models may have been paged out, so warm them up again.
    Woke,
    /// The user picked menu item `index` (Enter or click).
    MenuChoice {
        index: u32,
    },
    /// The menu was dismissed (Esc, app switch, click elsewhere).
    MenuCancel,
    /// Outcome of `replace_selection` (SA-6, SA-7). `method` is "accessibility" or "paste".
    ReplaceResult {
        ok: bool,
        method: Option<String>,
        error: Option<String>,
    },
    /// The dictation hotkey went down or up (VD-1). The core's state machine decides what happens.
    DictationKey {
        pressed: bool,
    },
    /// Result of a recording (VD-2, VD-5). `speech` is false when the speech gate found no speech, in
    /// which case `text` is empty and nothing was transcribed. Audio never leaves the helper (VD-8).
    Transcript {
        text: String,
        language: Option<String>,
        speech: bool,
        audio_ms: u32,
        transcribe_ms: u32,
    },
    /// Text was selected when dictation started (voice edit): the spoken words become an instruction for
    /// this text instead of being typed. Never sent for secure fields.
    DictationSelection {
        app_bundle_id: String,
        text: String,
    },
    /// The word just finished before the caret looks misspelled (macOS spell checker, on this Mac). Sent
    /// right after the `text_state` it belongs to. `before_word` is the text between the word and the caret.
    Typo {
        word: String,
        fix: String,
        trailing: String,
    },
    /// Text the user copied (proposal 16), only while the core enabled the clipboard layer. Never sent for
    /// concealed or transient pasteboard items (password managers), bounded to 2,000 characters.
    ClipboardText {
        text: String,
    },
    /// Recording or transcription failed; `reason` is "microphone", "no_model" or a short message.
    DictationError {
        reason: String,
    },
    /// The dictation model finished loading (or failed to).
    DictationStatus {
        model_loaded: bool,
        error: Option<String>,
    },
    Error {
        message: String,
    },
    /// A key went to the app while a chip was shown (code review GT-01, GT-04, GT-10). Accessibility reports the
    /// text up to 250 ms later in some apps; with these the core knows what is before the caret in time for the
    /// next Tab. Only while key capture is on; `text` only for `type`. Never logged.
    Edit {
        kind: EditKind,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        text: Option<String>,
    },
    /// The helper received the Quit Apple Event meant for BOB (AppleScript `quit`, a logout): it shares the
    /// app's bundle id, so macOS may deliver it there. The core quits BOB (code review SUP-04).
    QuitRequested,
    /// `insert_text` or `replace_before_caret` was not typed (code review SEC-09): `reason` is "secure_input"
    /// (macOS secure input is on), "secure_field" or "unreadable" (the focused field could not be checked).
    InsertRefused {
        reason: String,
    },
    /// The user dragged the Wisp to `x`, `y` on display `display` (protocol v7).
    WispMoved {
        display: String,
        x: f64,
        y: f64,
    },
    /// The user did something in the Wisp's panel (protocol v7). `kind` is "toggle_feature" (`value`: ghost,
    /// selection or dictation), "pause" (`value`: "hour", "tomorrow", "resume"), "open_panel" (`value`: a main
    /// window panel name) or "voice_function" (`value`: "dictate" or "edit_selection").
    WispAction {
        kind: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        value: Option<String>,
    },
    /// The user asked the Wisp's assistant something, with the context they attached (protocol v7, phase 2).
    /// Never logged.
    AssistantAsk {
        id: u64,
        text: String,
        context: AssistantContext,
    },
    /// The user started a task in the Wisp's Tasks tab (protocol v7, phase 4). `kind` is "task" (do this, with
    /// tools, up to 25 steps and 10 minutes) or "watch" (tell me when the window the user was in shows what `text`
    /// says). Never logged.
    AssistantTask {
        id: u64,
        text: String,
        kind: String,
    },
    /// A button in the assistant's answer: "stop", "insert" or "copy" (protocol v7, phase 2).
    AssistantAction {
        id: u64,
        kind: String,
    },
    /// What the helper read for an `assistant_read` (protocol v7, phase 3). Never logged.
    AssistantReadResult {
        id: u64,
        call: u32,
        text: String,
    },
    /// The user's answer to an `assistant_confirm` (protocol v7, phase 3).
    AssistantConfirmed {
        id: u64,
        call: u32,
        allow: bool,
    },
    /// A captured key press (GT-10 to GT-12). Never sent while capture is off (GT-13).
    Key {
        key: Key,
        /// The suggestion as the helper displayed it when the key was pressed (code review GT-14). Absent from older
        /// helpers. A suggestion, never typed text.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        shown: Option<String>,
    },
    /// Any `type` this build does not know.
    #[serde(other)]
    Unknown,
}

/// Messages sent by the core to the Swift helper. `Debug` is written by hand below: these carry the user's
/// text, so it shows lengths, never the text (code review Q-11).
#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum CoreCommand {
    HelloAck {
        version: u32,
    },
    Reject {
        reason: String,
    },
    ShowChip {
        text: String,
        anchor: Rect,
    },
    HideChip,
    /// Type `text` at the caret of the focused app (GT-14).
    InsertText {
        text: String,
    },
    /// Give a swallowed key back to the app: the core had nothing to do with it (code review GT-17).
    PostKey {
        key: Key,
    },
    /// Swallow Tab / Shift+Tab / Esc and report them as `Key` events, only while `active` (GT-13).
    CaptureKeys {
        active: bool,
    },
    RequestPermissions,
    /// Which context the helper may gather. Apps in `exclude` (quiet apps) are never captured.
    SetContextMode {
        scope: ContextScope,
        exclude: Vec<String>,
        /// Report copied text (`clipboard_text`). Off unless the user turned the clipboard layer on.
        #[serde(default)]
        clipboard: bool,
    },
    /// Show macOS's Screen Recording prompt (only when the user picks a capture scope).
    RequestScreenRecording,
    /// Show the Selection Actions menu near `anchor` (SA-1). The helper owns navigation (SA-4).
    ShowMenu {
        title: String,
        items: Vec<String>,
        anchor: Option<Rect>,
        /// A text block above the items (preview before replace, proposal 6).
        #[serde(default)]
        preview: Option<String>,
    },
    /// Replace the menu with a status line: progress, a streamed preview, or an error (SA-5, SA-7).
    MenuStatus {
        text: String,
        busy: bool,
        error: bool,
    },
    HideMenu,
    /// Replace the selection with `text`, only if it still equals `expected` (SA-6, SA-7).
    ReplaceSelection {
        expected: String,
        text: String,
    },
    /// Replace the text right before the caret: delete `expected` (only if it is still there) and type `text`.
    /// Used for typo fixes.
    ReplaceBeforeCaret {
        expected: String,
        text: String,
    },
    /// Put `text` on the clipboard (Copy in the preview).
    CopyText {
        text: String,
    },
    /// Register the Selection Actions hotkey (replaces the previous one).
    /// `None` turns the shortcut off (protocol v6).
    SetHotkey {
        hotkey: Option<Hotkey>,
    },
    /// Remap the Ghost Text keys (protocol v6). `None` disables that role: its key is never swallowed.
    /// `accept_word` is the role `Key::Tab`, `accept_all` is `Key::ShiftTab`, `dismiss` is `Key::Escape`.
    SetGhostKeys {
        accept_word: Option<Hotkey>,
        accept_all: Option<Hotkey>,
        dismiss: Option<Hotkey>,
    },
    /// Register the custom actions' own shortcuts (replaces all previous ones; empty clears them).
    SetActionHotkeys {
        hotkeys: Vec<ActionHotkey>,
    },
    /// Configure Voice Dictation: the hold-to-talk hotkey (None turns dictation off), the whisper model to
    /// keep loaded, and the language ("" = detect).
    SetDictation {
        hotkey: Option<Hotkey>,
        model_path: Option<String>,
        language: String,
        /// Vocabulary hint for whisper ("Glossary: ..."), from the user's custom words.
        #[serde(default)]
        prompt: Option<String>,
        /// Play the start and stop sounds (proposal 12).
        #[serde(default)]
        sounds: bool,
    },
    StartRecording,
    /// Stop recording; transcribe only when `transcribe` (a too-short hold is discarded, VD-4).
    StopRecording {
        transcribe: bool,
    },
    /// Show the dictation orb in a state, with an optional short message.
    Orb {
        state: OrbState,
        text: Option<String>,
    },
    /// Configure the Wisp, the optional floating assistant (protocol v7). `enabled: false` removes it and the
    /// dictation orb is used again. `voice_function` is "dictate" or "edit_selection".
    SetWisp {
        enabled: bool,
        hide_for_sharing: bool,
        voice_function: String,
        hotkey: Option<Hotkey>,
        positions: Vec<WispPosition>,
        switches: WispSwitches,
        #[serde(default)]
        assistant: WispAssistant,
    },
    /// Ask the assistant a question the user spoke (protocol v7, phase 2): the helper opens the panel, attaches
    /// the default context (selection, field, window title) and sends `assistant_ask`.
    AssistantSubmit {
        id: u64,
        text: String,
    },
    /// The assistant's answer so far, or the error to show (protocol v7, phase 2).
    AssistantAnswer {
        id: u64,
        state: AssistantState,
        text: String,
    },
    /// The assistant wants to read something (protocol v7, phase 3): `what` is "selection", "field",
    /// "window_title", "this_window", "all_windows" or "window_list". The helper answers with
    /// `assistant_read_result`.
    AssistantRead {
        id: u64,
        call: u32,
        what: String,
    },
    /// A line about what the assistant is doing, shown under the question ("Reading the selection").
    AssistantStep {
        id: u64,
        text: String,
    },
    /// The assistant asks permission for one step; nothing happens before the user answers
    /// (`assistant_confirmed`). `detail` is exactly what will happen; `warning` explains extra care.
    AssistantConfirm {
        id: u64,
        call: u32,
        title: String,
        detail: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        warning: Option<String>,
    },
    Quit,
    /// Any `type` this build does not know.
    #[serde(other)]
    Unknown,
}

/// "<n chars>": what `Debug` shows instead of text.
struct Chars(usize);
impl fmt::Debug for Chars {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "<{} chars>", self.0)
    }
}
fn chars(s: &str) -> Chars {
    Chars(s.chars().count())
}

// Manual Debug so text can never leak through `{:?}` logging (code review Q-11).
impl fmt::Debug for CoreCommand {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        use CoreCommand as C;
        match self {
            C::HelloAck { version } => f
                .debug_struct("HelloAck")
                .field("version", version)
                .finish(),
            C::Reject { reason } => f
                .debug_struct("Reject")
                .field("reason", &chars(reason))
                .finish(),
            C::ShowChip { text, anchor } => f
                .debug_struct("ShowChip")
                .field("text", &chars(text))
                .field("anchor", anchor)
                .finish(),
            C::HideChip => f.write_str("HideChip"),
            C::InsertText { text } => f
                .debug_struct("InsertText")
                .field("text", &chars(text))
                .finish(),
            C::PostKey { key } => f.debug_struct("PostKey").field("key", key).finish(),
            C::CaptureKeys { active } => f
                .debug_struct("CaptureKeys")
                .field("active", active)
                .finish(),
            C::RequestPermissions => f.write_str("RequestPermissions"),
            C::SetContextMode {
                scope,
                exclude,
                clipboard,
            } => f
                .debug_struct("SetContextMode")
                .field("scope", scope)
                .field("excluded_apps", &exclude.len())
                .field("clipboard", clipboard)
                .finish(),
            C::RequestScreenRecording => f.write_str("RequestScreenRecording"),
            C::ShowMenu {
                title,
                items,
                anchor,
                preview,
            } => f
                .debug_struct("ShowMenu")
                .field("title", &chars(title))
                .field("items", &items.len())
                .field("anchor", anchor)
                .field("preview", &preview.as_deref().map(chars))
                .finish(),
            C::MenuStatus { text, busy, error } => f
                .debug_struct("MenuStatus")
                .field("text", &chars(text))
                .field("busy", busy)
                .field("error", error)
                .finish(),
            C::HideMenu => f.write_str("HideMenu"),
            C::ReplaceSelection { expected, text } => f
                .debug_struct("ReplaceSelection")
                .field("expected", &chars(expected))
                .field("text", &chars(text))
                .finish(),
            C::ReplaceBeforeCaret { expected, text } => f
                .debug_struct("ReplaceBeforeCaret")
                .field("expected", &chars(expected))
                .field("text", &chars(text))
                .finish(),
            C::CopyText { text } => f
                .debug_struct("CopyText")
                .field("text", &chars(text))
                .finish(),
            C::SetHotkey { hotkey } => f.debug_struct("SetHotkey").field("hotkey", hotkey).finish(),
            C::SetGhostKeys {
                accept_word,
                accept_all,
                dismiss,
            } => f
                .debug_struct("SetGhostKeys")
                .field("accept_word", &accept_word.is_some())
                .field("accept_all", &accept_all.is_some())
                .field("dismiss", &dismiss.is_some())
                .finish(),
            C::SetActionHotkeys { hotkeys } => f
                .debug_struct("SetActionHotkeys")
                .field("count", &hotkeys.len())
                .finish(),
            C::SetDictation {
                hotkey,
                model_path,
                language,
                prompt,
                sounds,
            } => f
                .debug_struct("SetDictation")
                .field("hotkey", hotkey)
                .field("model", &model_path.is_some())
                .field("language", language)
                .field("prompt", &prompt.as_deref().map(chars))
                .field("sounds", sounds)
                .finish(),
            C::StartRecording => f.write_str("StartRecording"),
            C::StopRecording { transcribe } => f
                .debug_struct("StopRecording")
                .field("transcribe", transcribe)
                .finish(),
            C::Orb { state, text } => f
                .debug_struct("Orb")
                .field("state", state)
                .field("text", &text.as_deref().map(chars))
                .finish(),
            C::SetWisp {
                enabled,
                hide_for_sharing,
                voice_function,
                hotkey,
                positions,
                switches,
                assistant,
            } => f
                .debug_struct("SetWisp")
                .field("assistant", assistant)
                .field("enabled", enabled)
                .field("hide_for_sharing", hide_for_sharing)
                .field("voice_function", voice_function)
                .field("hotkey", hotkey)
                .field("positions", &positions.len())
                .field("switches", switches)
                .finish(),
            C::AssistantSubmit { id, text } => f
                .debug_struct("AssistantSubmit")
                .field("id", id)
                .field("text", &chars(text))
                .finish(),
            C::AssistantAnswer { id, state, text } => f
                .debug_struct("AssistantAnswer")
                .field("id", id)
                .field("state", state)
                .field("text", &chars(text))
                .finish(),
            C::AssistantRead { id, call, what } => f
                .debug_struct("AssistantRead")
                .field("id", id)
                .field("call", call)
                .field("what", what)
                .finish(),
            C::AssistantStep { id, text } => f
                .debug_struct("AssistantStep")
                .field("id", id)
                .field("text", &chars(text))
                .finish(),
            C::AssistantConfirm {
                id,
                call,
                title,
                detail,
                warning,
            } => f
                .debug_struct("AssistantConfirm")
                .field("id", id)
                .field("call", call)
                .field("title", &chars(title))
                .field("detail", &chars(detail))
                .field("warning", &warning.is_some())
                .finish(),
            C::Quit => f.write_str("Quit"),
            C::Unknown => f.write_str("Unknown"),
        }
    }
}

// Manual Debug so typed text can never leak through `{:?}` logging.
impl fmt::Debug for NativeEvent {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            NativeEvent::Hello { version, pid } => f
                .debug_struct("Hello")
                .field("version", version)
                .field("pid", pid)
                .finish(),
            NativeEvent::Permissions {
                accessibility,
                microphone,
                screen_recording,
            } => f
                .debug_struct("Permissions")
                .field("accessibility", accessibility)
                .field("microphone", microphone)
                .field("screen_recording", screen_recording)
                .finish(),
            NativeEvent::ContextState {
                app_bundle_id,
                window_title,
                after_caret,
            } => f
                .debug_struct("ContextState")
                .field("app_bundle_id", app_bundle_id)
                .field("has_window_title", &window_title.is_some())
                .field("after_caret_chars", &after_caret.chars().count())
                .finish(),
            NativeEvent::ScreenText {
                scope,
                app_bundle_id,
                text,
                ms,
            } => f
                .debug_struct("ScreenText")
                .field("scope", scope)
                .field("app_bundle_id", app_bundle_id)
                .field("text_chars", &text.chars().count())
                .field("ms", ms)
                .finish(),
            NativeEvent::Focus {
                app_bundle_id,
                secure,
                editable,
                ..
            } => f
                .debug_struct("Focus")
                .field("app_bundle_id", app_bundle_id)
                .field("secure", secure)
                .field("editable", editable)
                .finish(),
            NativeEvent::TextState {
                app_bundle_id,
                secure,
                before_caret,
                selection_len,
                caret,
            } => f
                .debug_struct("TextState")
                .field("app_bundle_id", app_bundle_id)
                .field("secure", secure)
                .field("before_caret_chars", &before_caret.chars().count())
                .field("selection_len", selection_len)
                .field("has_caret", &caret.is_some())
                .finish(),
            NativeEvent::Selection {
                app_bundle_id,
                text,
                secure,
                source,
                anchor,
                action,
            } => f
                .debug_struct("Selection")
                .field("app_bundle_id", app_bundle_id)
                .field("text_chars", &text.chars().count())
                .field("secure", secure)
                .field("source", source)
                .field("has_anchor", &anchor.is_some())
                .field("action", action)
                .finish(),
            NativeEvent::Woke => f.write_str("Woke"),
            NativeEvent::MenuChoice { index } => {
                f.debug_struct("MenuChoice").field("index", index).finish()
            }
            NativeEvent::MenuCancel => f.write_str("MenuCancel"),
            NativeEvent::ReplaceResult { ok, method, .. } => f
                .debug_struct("ReplaceResult")
                .field("ok", ok)
                .field("method", method)
                .finish_non_exhaustive(),
            NativeEvent::DictationKey { pressed } => f
                .debug_struct("DictationKey")
                .field("pressed", pressed)
                .finish(),
            NativeEvent::Transcript {
                text,
                language,
                speech,
                audio_ms,
                transcribe_ms,
            } => f
                .debug_struct("Transcript")
                .field("text_chars", &text.chars().count())
                .field("language", language)
                .field("speech", speech)
                .field("audio_ms", audio_ms)
                .field("transcribe_ms", transcribe_ms)
                .finish(),
            NativeEvent::Typo { word, .. } => f
                .debug_struct("Typo")
                .field("word_chars", &word.chars().count())
                .finish_non_exhaustive(),
            NativeEvent::ClipboardText { text } => f
                .debug_struct("ClipboardText")
                .field("text_chars", &text.chars().count())
                .finish(),
            NativeEvent::DictationSelection {
                app_bundle_id,
                text,
            } => f
                .debug_struct("DictationSelection")
                .field("app_bundle_id", app_bundle_id)
                .field("text_chars", &text.chars().count())
                .finish(),
            NativeEvent::DictationError { reason } => f
                .debug_struct("DictationError")
                .field("reason", reason)
                .finish(),
            NativeEvent::DictationStatus {
                model_loaded,
                error,
            } => f
                .debug_struct("DictationStatus")
                .field("model_loaded", model_loaded)
                .field("error", error)
                .finish(),
            NativeEvent::Error { .. } => f.debug_struct("Error").finish_non_exhaustive(),
            NativeEvent::Edit { kind, text } => f
                .debug_struct("Edit")
                .field("kind", kind)
                .field("chars", &text.as_ref().map(|t| t.chars().count()))
                .finish(),
            NativeEvent::QuitRequested => f.write_str("QuitRequested"),
            NativeEvent::InsertRefused { reason } => f
                .debug_struct("InsertRefused")
                .field("reason", reason)
                .finish(),
            NativeEvent::Key { key, shown } => f
                .debug_struct("Key")
                .field("key", key)
                .field("shown_chars", &shown.as_ref().map(|s| s.chars().count()))
                .finish(),
            NativeEvent::WispMoved { display, x, y } => f
                .debug_struct("WispMoved")
                .field("display_chars", &display.chars().count())
                .field("x", x)
                .field("y", y)
                .finish(),
            NativeEvent::WispAction { kind, value } => f
                .debug_struct("WispAction")
                .field("kind", kind)
                .field("value", value)
                .finish(),
            NativeEvent::AssistantAsk { id, text, context } => f
                .debug_struct("AssistantAsk")
                .field("id", id)
                .field("text", &chars(text))
                .field("context", context)
                .finish(),
            NativeEvent::AssistantTask { id, text, kind } => f
                .debug_struct("AssistantTask")
                .field("id", id)
                .field("text", &chars(text))
                .field("kind", kind)
                .finish(),
            NativeEvent::AssistantAction { id, kind } => f
                .debug_struct("AssistantAction")
                .field("id", id)
                .field("kind", kind)
                .finish(),
            NativeEvent::AssistantReadResult { id, call, text } => f
                .debug_struct("AssistantReadResult")
                .field("id", id)
                .field("call", call)
                .field("text", &chars(text))
                .finish(),
            NativeEvent::AssistantConfirmed { id, call, allow } => f
                .debug_struct("AssistantConfirmed")
                .field("id", id)
                .field("call", call)
                .field("allow", allow)
                .finish(),
            NativeEvent::Unknown => f.write_str("Unknown"),
        }
    }
}

/// One decoded frame from the byte stream.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Frame {
    /// A complete, non-empty line (without the trailing newline).
    Line(String),
    /// A line exceeded [`MAX_LINE_BYTES`] and was discarded up to the next newline.
    TooLong,
    /// A line was not valid UTF-8 and was discarded.
    InvalidUtf8,
}

/// Incremental newline-delimited frame decoder. Feed it arbitrary byte chunks.
#[derive(Debug, Default)]
pub struct LineDecoder {
    buf: Vec<u8>,
    discarding: bool,
}

impl LineDecoder {
    pub fn new() -> Self {
        Self::default()
    }

    /// Consume `chunk` and return every frame completed by it, in order.
    pub fn push(&mut self, chunk: &[u8]) -> Vec<Frame> {
        let mut out = Vec::new();
        for &b in chunk {
            if b == b'\n' {
                if self.discarding {
                    self.discarding = false;
                    self.buf.clear();
                } else if !self.buf.is_empty() {
                    let bytes = std::mem::take(&mut self.buf);
                    match String::from_utf8(bytes) {
                        Ok(s) => {
                            let s = s.trim_end_matches('\r').to_string();
                            if !s.is_empty() {
                                out.push(Frame::Line(s));
                            }
                        }
                        Err(_) => out.push(Frame::InvalidUtf8),
                    }
                }
            } else if !self.discarding {
                self.buf.push(b);
                if self.buf.len() > MAX_LINE_BYTES {
                    self.buf.clear();
                    self.discarding = true;
                    out.push(Frame::TooLong);
                }
            }
        }
        out
    }
}

/// Encode a message as one JSON line, including the trailing newline.
pub fn encode_line<T: Serialize>(msg: &T) -> String {
    // Plain data types serialize, except a position that is NaN or infinite (JSON has no such number). Then a
    // message of a type nobody handles goes out, instead of a panic on the send path (code review Q-04).
    let mut s = serde_json::to_string(msg).unwrap_or_else(|_| r#"{"type":"unknown"}"#.to_string());
    s.push('\n');
    s
}

/// Decode a helper event from one line.
pub fn parse_event(line: &str) -> Result<NativeEvent, serde_json::Error> {
    serde_json::from_str(line)
}

/// Decode a core command from one line.
pub fn parse_command(line: &str) -> Result<CoreCommand, serde_json::Error> {
    serde_json::from_str(line)
}

/// Check a helper's announced protocol version. `Err` carries the reason sent in `Reject`.
pub fn check_version(helper_version: u32) -> Result<(), String> {
    if helper_version == PROTOCOL_VERSION {
        Ok(())
    } else {
        Err(format!(
            "protocol version mismatch: core {PROTOCOL_VERSION}, helper {helper_version}"
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    const EVENT_FIXTURES: &str =
        include_str!("../../native/bob-native/Tests/Fixtures/native_events.jsonl");
    const COMMAND_FIXTURES: &str =
        include_str!("../../native/bob-native/Tests/Fixtures/core_commands.jsonl");

    fn fixture_lines(s: &str) -> Vec<&str> {
        s.lines().filter(|l| !l.trim().is_empty()).collect()
    }

    // ---- shared fixtures (the Swift tests read the same files) ----

    #[test]
    fn every_event_fixture_decodes_and_reencodes_to_the_same_json() {
        let lines = fixture_lines(EVENT_FIXTURES);
        assert!(lines.len() >= 6);
        for line in lines {
            let ev = parse_event(line).unwrap_or_else(|e| panic!("{line}: {e}"));
            assert_ne!(
                ev,
                NativeEvent::Unknown,
                "fixture decoded as Unknown: {line}"
            );
            let back: serde_json::Value =
                serde_json::from_str(encode_line(&ev).trim_end()).unwrap();
            let orig: serde_json::Value = serde_json::from_str(line).unwrap();
            assert_eq!(back, orig, "round trip changed {line}");
        }
    }

    #[test]
    fn every_command_fixture_decodes_and_reencodes_to_the_same_json() {
        for line in fixture_lines(COMMAND_FIXTURES) {
            let cmd = parse_command(line).unwrap_or_else(|e| panic!("{line}: {e}"));
            assert_ne!(
                cmd,
                CoreCommand::Unknown,
                "fixture decoded as Unknown: {line}"
            );
            let back: serde_json::Value =
                serde_json::from_str(encode_line(&cmd).trim_end()).unwrap();
            let orig: serde_json::Value = serde_json::from_str(line).unwrap();
            assert_eq!(back, orig, "round trip changed {line}");
        }
    }

    // ---- unit tests ----

    #[test]
    fn unknown_type_is_tolerated_not_fatal() {
        assert_eq!(
            parse_event(r#"{"type":"from_the_future","x":1}"#).unwrap(),
            NativeEvent::Unknown
        );
        assert_eq!(
            parse_command(r#"{"type":"from_the_future"}"#).unwrap(),
            CoreCommand::Unknown
        );
    }

    #[test]
    fn missing_type_is_an_error_not_a_panic() {
        assert!(parse_event(r#"{"version":1}"#).is_err());
        assert!(parse_event("not json").is_err());
    }

    #[test]
    fn debug_output_never_contains_typed_text() {
        let ev = NativeEvent::TextState {
            app_bundle_id: "com.example".into(),
            secure: false,
            before_caret: "my secret sentence".into(),
            selection_len: 0,
            caret: None,
        };
        let shown = format!("{ev:?}");
        assert!(!shown.contains("secret"), "{shown}");
        assert!(shown.contains("before_caret_chars"));
        let ctx = format!(
            "{:?}",
            NativeEvent::ContextState {
                app_bundle_id: "com.example".into(),
                window_title: Some("Re: secret plans".into()),
                after_caret: "secret tail".into(),
            }
        );
        assert!(!ctx.contains("secret"), "{ctx}");
        let screen = format!(
            "{:?}",
            NativeEvent::ScreenText {
                scope: ContextScope::AllScreens,
                app_bundle_id: "com.example".into(),
                text: "secret screen".into(),
                ms: 120,
            }
        );
        assert!(!screen.contains("secret"), "{screen}");
        let err = format!(
            "{:?}",
            NativeEvent::Error {
                message: "private path".into()
            }
        );
        assert!(!err.contains("private"));
    }

    /// Code review Q-11: commands carry the user's text and never show it in `Debug`.
    #[test]
    fn commands_never_show_text_in_debug() {
        let secret = "Qz8pw1 private words";
        let anchor = Rect {
            x: 1.0,
            y: 2.0,
            width: 3.0,
            height: 4.0,
        };
        let all = [
            CoreCommand::Reject {
                reason: secret.into(),
            },
            CoreCommand::ShowChip {
                text: secret.into(),
                anchor,
            },
            CoreCommand::InsertText {
                text: secret.into(),
            },
            CoreCommand::ShowMenu {
                title: secret.into(),
                items: vec![secret.into()],
                anchor: Some(anchor),
                preview: Some(secret.into()),
            },
            CoreCommand::MenuStatus {
                text: secret.into(),
                busy: false,
                error: true,
            },
            CoreCommand::ReplaceSelection {
                expected: secret.into(),
                text: secret.into(),
            },
            CoreCommand::ReplaceBeforeCaret {
                expected: secret.into(),
                text: secret.into(),
            },
            CoreCommand::CopyText {
                text: secret.into(),
            },
            CoreCommand::SetContextMode {
                scope: ContextScope::AllScreens,
                exclude: vec![secret.into()],
                clipboard: true,
            },
            CoreCommand::SetDictation {
                hotkey: None,
                model_path: Some(format!("/Users/{secret}/m.bin")),
                language: "en".into(),
                prompt: Some(secret.into()),
                sounds: true,
            },
            CoreCommand::Orb {
                state: OrbState::Error,
                text: Some(secret.into()),
            },
        ];
        for c in &all {
            let shown = format!("{c:?}");
            assert!(
                !shown.contains("Qz8pw1") && !shown.contains("private"),
                "{shown}"
            );
        }
        assert_eq!(
            format!(
                "{:?}",
                CoreCommand::InsertText {
                    text: secret.into()
                }
            ),
            "InsertText { text: <20 chars> }"
        );
    }

    /// Code review Q-04: a position that cannot be written as JSON never panics the sender.
    #[test]
    fn a_nan_position_never_panics_the_sender() {
        let cmd = CoreCommand::ShowChip {
            text: "x".into(),
            anchor: Rect {
                x: f64::NAN,
                y: 0.0,
                width: 0.0,
                height: 0.0,
            },
        };
        // serde_json writes NaN as null; the sender never panics, and the helper drops what it cannot decode.
        let line = encode_line(&cmd);
        assert!(
            line.ends_with('\n') && line.contains("\"type\":\"show_chip\""),
            "{line}"
        );
    }

    #[test]
    fn decoder_handles_split_and_joined_chunks() {
        let mut d = LineDecoder::new();
        assert!(d.push(b"{\"type\":\"qu").is_empty());
        assert_eq!(
            d.push(b"it\"}\n{\"type\":\"hide_chip\"}\n"),
            vec![
                Frame::Line("{\"type\":\"quit\"}".into()),
                Frame::Line("{\"type\":\"hide_chip\"}".into()),
            ]
        );
    }

    #[test]
    fn decoder_skips_blank_lines_and_trims_crlf() {
        let mut d = LineDecoder::new();
        assert_eq!(d.push(b"\n\r\nabc\r\n"), vec![Frame::Line("abc".into())]);
    }

    #[test]
    fn decoder_drops_oversized_lines_and_recovers() {
        let mut d = LineDecoder::new();
        let big = vec![b'a'; MAX_LINE_BYTES + 10];
        let mut frames = d.push(&big);
        frames.extend(d.push(b"tail-of-big-line\nok\n"));
        assert_eq!(frames, vec![Frame::TooLong, Frame::Line("ok".into())]);
    }

    #[test]
    fn decoder_reports_invalid_utf8_and_continues() {
        let mut d = LineDecoder::new();
        let frames = d.push(&[0xff, 0xfe, b'\n', b'o', b'k', b'\n']);
        assert_eq!(frames, vec![Frame::InvalidUtf8, Frame::Line("ok".into())]);
    }

    #[test]
    fn version_check_accepts_only_the_current_version() {
        assert!(check_version(PROTOCOL_VERSION).is_ok());
        let reason = check_version(PROTOCOL_VERSION + 1).unwrap_err();
        assert!(reason.contains("mismatch"));
    }

    // ---- property tests (requirements NB-3, NB-4) ----

    fn arb_rect() -> impl Strategy<Value = Rect> {
        (-1e6f64..1e6, -1e6f64..1e6, 0f64..1e4, 0f64..1e4).prop_map(|(x, y, width, height)| Rect {
            x,
            y,
            width,
            height,
        })
    }

    fn arb_event() -> impl Strategy<Value = NativeEvent> {
        prop_oneof![
            (any::<u32>(), any::<u32>())
                .prop_map(|(version, pid)| NativeEvent::Hello { version, pid }),
            (
                any::<bool>(),
                prop_oneof![
                    Just(MicStatus::Granted),
                    Just(MicStatus::Denied),
                    Just(MicStatus::Undetermined)
                ]
            )
                .prop_map(|(accessibility, microphone)| NativeEvent::Permissions {
                    accessibility,
                    microphone,
                    screen_recording: accessibility,
                }),
            (".{0,30}", proptest::option::of(".{0,40}"), "(?s).{0,200}").prop_map(
                |(app_bundle_id, window_title, after_caret)| NativeEvent::ContextState {
                    app_bundle_id,
                    window_title,
                    after_caret
                }
            ),
            (".{0,30}", "(?s).{0,300}", any::<u32>()).prop_map(|(app_bundle_id, text, ms)| {
                NativeEvent::ScreenText {
                    scope: ContextScope::ActiveWindow,
                    app_bundle_id,
                    text,
                    ms,
                }
            }),
            (".{0,30}", ".{0,30}", any::<bool>(), any::<bool>()).prop_map(
                |(app_bundle_id, app_name, secure, editable)| NativeEvent::Focus {
                    app_bundle_id,
                    app_name,
                    secure,
                    editable
                }
            ),
            (
                ".{0,30}",
                any::<bool>(),
                "(?s).{0,200}",
                any::<u32>(),
                proptest::option::of(arb_rect())
            )
                .prop_map(
                    |(app_bundle_id, secure, before_caret, selection_len, caret)| {
                        NativeEvent::TextState {
                            app_bundle_id,
                            secure,
                            before_caret,
                            selection_len,
                            caret,
                        }
                    }
                ),
            "(?s).{0,60}".prop_map(|message| NativeEvent::Error { message }),
            "[a-z_]{0,20}".prop_map(|reason| NativeEvent::InsertRefused { reason }),
            Just(NativeEvent::QuitRequested),
            (
                prop_oneof![
                    Just(EditKind::Type),
                    Just(EditKind::Backspace),
                    Just(EditKind::Other)
                ],
                proptest::option::of("(?s).{1,4}")
            )
                .prop_map(|(kind, text)| NativeEvent::Edit { kind, text }),
            prop_oneof![Just(Key::Tab), Just(Key::ShiftTab), Just(Key::Escape)]
                .prop_map(|key| NativeEvent::Key { key, shown: None }),
        ]
    }

    /// Split `bytes` at the given fractional cut points (sorted, deduped).
    fn split_at_fractions(bytes: &[u8], cuts: &[f64]) -> Vec<Vec<u8>> {
        let mut idx: Vec<usize> = cuts
            .iter()
            .map(|c| ((bytes.len() as f64) * c) as usize)
            .collect();
        idx.push(0);
        idx.push(bytes.len());
        idx.sort_unstable();
        idx.dedup();
        idx.windows(2).map(|w| bytes[w[0]..w[1]].to_vec()).collect()
    }

    proptest! {
        /// NB-4 / P1: for any messages and any chunking, decoded events equal the originals.
        #[test]
        fn decoding_is_independent_of_chunking(
            events in proptest::collection::vec(arb_event(), 0..8),
            cuts in proptest::collection::vec(0f64..1.0, 0..12),
        ) {
            let stream: String = events.iter().map(encode_line).collect();
            let mut decoder = LineDecoder::new();
            let mut decoded = Vec::new();
            for chunk in split_at_fractions(stream.as_bytes(), &cuts) {
                for frame in decoder.push(&chunk) {
                    match frame {
                        Frame::Line(l) => decoded.push(parse_event(&l).unwrap()),
                        other => prop_assert!(false, "unexpected frame {:?}", other),
                    }
                }
            }
            prop_assert_eq!(decoded, events);
        }

        /// NB-3 / P2: arbitrary bytes never panic the decoder or the parsers.
        #[test]
        fn arbitrary_bytes_never_panic(bytes in proptest::collection::vec(any::<u8>(), 0..2048)) {
            let mut decoder = LineDecoder::new();
            for frame in decoder.push(&bytes) {
                if let Frame::Line(l) = frame {
                    let _ = parse_event(&l);
                    let _ = parse_command(&l);
                }
            }
        }

        /// NB-3: any object with an unrecognized `type` decodes to Unknown.
        #[test]
        fn unknown_types_decode_to_unknown(t in "[a-z_]{1,20}") {
            let known = ["hello","permissions","focus","text_state","error","key",
                         "hello_ack","reject","show_chip","hide_chip","insert_text","capture_keys","request_permissions","quit",
                         "set_hotkey","set_ghost_keys"];
            prop_assume!(!known.contains(&t.as_str()));
            let line = format!(r#"{{"type":"{t}","payload":[1,2,3]}}"#);
            prop_assert_eq!(parse_event(&line).unwrap(), NativeEvent::Unknown);
            prop_assert_eq!(parse_command(&line).unwrap(), CoreCommand::Unknown);
        }

        /// Protocol v6: the shortcut commands survive a round trip for any optional hotkeys.
        #[test]
        fn shortcut_commands_round_trip(
            a in proptest::option::of((0u32..128, proptest::collection::vec("[a-z]{3,7}", 0..4))),
            b in proptest::option::of((0u32..128, proptest::collection::vec("[a-z]{3,7}", 0..4))),
            c in proptest::option::of((0u32..128, proptest::collection::vec("[a-z]{3,7}", 0..4))),
        ) {
            let hk = |o: Option<(u32, Vec<String>)>| o.map(|(key_code, modifiers)| Hotkey { key_code, modifiers });
            for cmd in [
                CoreCommand::SetHotkey { hotkey: hk(a.clone()) },
                CoreCommand::SetGhostKeys { accept_word: hk(a.clone()), accept_all: hk(b.clone()), dismiss: hk(c.clone()) },
            ] {
                prop_assert_eq!(parse_command(encode_line(&cmd).trim_end()).unwrap(), cmd);
            }
        }
        /// NB-2 / P3: only the exact current version passes the handshake.
        #[test]
        fn only_current_version_is_accepted(v in any::<u32>()) {
            prop_assert_eq!(check_version(v).is_ok(), v == PROTOCOL_VERSION);
        }
    }
}
