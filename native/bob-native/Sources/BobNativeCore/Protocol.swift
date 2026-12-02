import Foundation

// Swift mirror of `src-tauri/src/protocol.rs`. Both sides are tested against the shared fixtures in
// `Tests/Fixtures/`. Messages are newline-delimited JSON objects with a `type` field.
//
// PRIVACY: `textState.beforeCaret`, `contextState` and `screenText` hold user text. Never log them (NB-8).

/// A rectangle in screen points. Whether the origin is top-left (Accessibility) or bottom-left
/// (AppKit) is stated at each use; the wire format always uses **top-left** origin.
public struct Rect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// How much of the screen the helper may read for context (PC-4). Mirrors `ContextScope` in Rust.
public enum ContextScope: String, Codable, Equatable, Sendable {
    case accessibility
    case activeWindow = "active_window"
    case allScreens = "all_screens"
}

/// Where the selection was read from (SA-2).
public enum SelectionSource: String, Codable, Equatable, Sendable {
    case accessibility
    case copy
}

/// A global hotkey: virtual key code plus modifier names ("cmd", "shift", "option", "control").
public struct Hotkey: Codable, Equatable, Sendable {
    public var keyCode: Int
    public var modifiers: [String]
    public init(keyCode: Int, modifiers: [String]) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
    enum CodingKeys: String, CodingKey {
        case keyCode = "key_code"
        case modifiers
    }
}

/// A custom action's own shortcut; `index` is its place in the user's custom actions.
public struct ActionHotkey: Codable, Equatable, Sendable {
    public var index: Int
    public var hotkey: Hotkey
    public init(index: Int, hotkey: Hotkey) {
        self.index = index
        self.hotkey = hotkey
    }
}

/// Where the Wisp sits on one display (protocol v7). `display` is an opaque id the helper made up.
public struct WispPosition: Codable, Equatable, Sendable {
    public var display: String
    public var x: Double
    public var y: Double
    public init(display: String, x: Double, y: Double) {
        self.display = display
        self.x = x
        self.y = y
    }
}
/// The switches the Wisp's panel shows (protocol v7).
public struct WispSwitches: Codable, Equatable, Sendable {
    public var ghost: Bool
    public var selection: Bool
    public var dictation: Bool
    public var paused: Bool
    public init(ghost: Bool = false, selection: Bool = false, dictation: Bool = false, paused: Bool = false) {
        self.ghost = ghost
        self.selection = selection
        self.dictation = dictation
        self.paused = paused
    }
}
/// What the Wisp's assistant may do right now (protocol v7, phase 2).
public struct WispAssistant: Codable, Equatable, Sendable {
    public var ready: Bool
    public var brain: String
    public var cloud: Bool
    public var screen: Bool
    /// Tools are on for the brain, so tasks can run (phase 4).
    public var tools: Bool
    public init(ready: Bool = false, brain: String = "", cloud: Bool = false, screen: Bool = false, tools: Bool = false) {
        self.ready = ready
        self.brain = brain
        self.cloud = cloud
        self.screen = screen
        self.tools = tools
    }
    private enum CodingKeys: String, CodingKey { case ready, brain, cloud, screen, tools }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ready = try c.decode(Bool.self, forKey: .ready)
        brain = try c.decode(String.self, forKey: .brain)
        cloud = try c.decode(Bool.self, forKey: .cloud)
        screen = try c.decode(Bool.self, forKey: .screen)
        tools = try c.decodeIfPresent(Bool.self, forKey: .tools) ?? false
    }
}
/// What the user attached to a question (protocol v7, phase 2). `nil`: not attached. Never logged.
public struct AssistantContext: Codable, Equatable, Sendable {
    public var app: String
    public var windowTitle: String?
    public var selection: String?
    public var field: String?
    public var screen: String?
    public init(app: String = "", windowTitle: String? = nil, selection: String? = nil, field: String? = nil,
                screen: String? = nil) {
        self.app = app
        self.windowTitle = windowTitle
        self.selection = selection
        self.field = field
        self.screen = screen
    }
    enum CodingKeys: String, CodingKey {
        case app
        case windowTitle = "window_title"
        case selection, field, screen
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        app = try c.decodeIfPresent(String.self, forKey: .app) ?? ""
        windowTitle = try c.decodeIfPresent(String.self, forKey: .windowTitle)
        selection = try c.decodeIfPresent(String.self, forKey: .selection)
        field = try c.decodeIfPresent(String.self, forKey: .field)
        screen = try c.decodeIfPresent(String.self, forKey: .screen)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(app, forKey: .app)
        try c.encodeIfPresent(windowTitle, forKey: .windowTitle)
        try c.encodeIfPresent(selection, forKey: .selection)
        try c.encodeIfPresent(field, forKey: .field)
        try c.encodeIfPresent(screen, forKey: .screen)
    }
}
/// How far an assistant answer has come.
public enum AssistantState: String, Codable, Equatable, Sendable {
    case thinking, streaming, done, error
}
/// What the dictation orb shows (VD-3).
public enum OrbState: String, Codable, Equatable, Sendable {
    case hidden, listening, thinking, done, error
}

public enum MicStatus: String, Codable, Equatable, Sendable {
    case granted
    case denied
    case undetermined
}

/// Keys the helper captures while the core asks for it.
public enum Key: String, Codable, Equatable, Sendable {
    case tab
    case shiftTab = "shift_tab"
    case escape
}

/// What a key that went to the app did, while a chip was shown (code review GT-01).
public enum EditKind: String, Codable, Equatable, Sendable {
    case type
    case backspace
    case other
}

/// Messages sent by this helper to the core.
public enum NativeEvent: Equatable, Sendable {
    case hello(version: Int, pid: Int)
    case permissions(accessibility: Bool, microphone: MicStatus, screenRecording: Bool)
    case focus(appBundleId: String, appName: String, secure: Bool, editable: Bool)
    case textState(appBundleId: String, secure: Bool, beforeCaret: String, selectionLen: Int, caret: Rect?)
    /// Window title and text after the caret (PC-3). Never for secure fields.
    case contextState(appBundleId: String, windowTitle: String?, afterCaret: String)
    /// Text recognized on screen (PC-4).
    case screenText(scope: ContextScope, appBundleId: String, text: String, ms: Int)
    /// The Selection Actions hotkey was pressed (SA-1); empty text when nothing is selected or secure.
    /// `action` is set when a custom action's own shortcut was pressed (its index).
    case selection(appBundleId: String, text: String, secure: Bool, source: SelectionSource?, anchor: Rect?,
                   action: Int? = nil)
    /// The Mac woke from sleep.
    case woke
    case menuChoice(index: Int)
    case menuCancel
    case replaceResult(ok: Bool, method: String?, error: String?)
    case dictationKey(pressed: Bool)
    case transcript(text: String, language: String?, speech: Bool, audioMs: Int, transcribeMs: Int)
    case dictationSelection(appBundleId: String, text: String)
    case clipboardText(text: String)
    case typo(word: String, fix: String, trailing: String)
    case dictationError(reason: String)
    case dictationStatus(modelLoaded: Bool, error: String?)
    case error(message: String)
    /// `insert_text` or `replace_before_caret` was not typed (code review SEC-09): `reason` is "secure_input",
    /// "secure_field" or "unreadable".
    case insertRefused(reason: String)
    /// The Quit Apple Event reached this helper (it shares BOB's bundle id): the core quits BOB (SUP-04).
    case quitRequested
    /// A key went to the app while a chip was shown (code review GT-01): typed text, Backspace, or other.
    case edit(kind: EditKind, text: String?)
    /// The user dragged the Wisp (protocol v7).
    case wispMoved(display: String, x: Double, y: Double)
    /// The user did something in the Wisp's panel (protocol v7): "toggle_feature", "pause", "open_panel" or
    /// "voice_function", with an optional value.
    case wispAction(kind: String, value: String?)
    /// The user asked the assistant something with the context they attached (protocol v7, phase 2).
    case assistantAsk(id: Int, text: String, context: AssistantContext)
    /// The user started a task ("task") or a watch ("watch") in the Tasks tab (phase 4).
    case assistantTask(id: Int, text: String, kind: String)
    /// A button in the assistant's answer: "stop", "insert" or "copy".
    case assistantAction(id: Int, kind: String)
    /// What the helper read for an `assistant_read` (phase 3).
    case assistantReadResult(id: Int, call: Int, text: String)
    /// The user's answer to an `assistant_confirm` (phase 3).
    case assistantConfirmed(id: Int, call: Int, allow: Bool)
    /// `shown`: the suggestion on screen at the key press (code review GT-14), so the core inserts what the user saw.
    case key(Key, shown: String? = nil)
    /// Any `type` this build does not know (decode only).
    case unknown
}

/// Messages sent by the core to this helper.
public enum CoreCommand: Equatable, Sendable {
    case helloAck(version: Int)
    case reject(reason: String)
    case showChip(text: String, anchor: Rect)
    case hideChip
    case insertText(text: String)
    /// Give a swallowed key back to the app (code review GT-17).
    case postKey(Key)
    case captureKeys(active: Bool)
    case requestPermissions
    case setContextMode(scope: ContextScope, exclude: [String], clipboard: Bool)
    case requestScreenRecording
    case showMenu(title: String, items: [String], anchor: Rect?, preview: String?)
    case menuStatus(text: String, busy: Bool, error: Bool)
    case hideMenu
    case replaceSelection(expected: String, text: String)
    /// `nil` turns the shortcut off (protocol v6).
    case setHotkey(Hotkey?)
    /// Remap the Ghost keys; roles keep the names tab (accept word), shift_tab (accept all), escape (dismiss).
    case setGhostKeys(acceptWord: Hotkey?, acceptAll: Hotkey?, dismiss: Hotkey?)
    case setActionHotkeys([ActionHotkey])
    case setDictation(hotkey: Hotkey?, modelPath: String?, language: String, prompt: String?, sounds: Bool)
    case copyText(text: String)
    case replaceBeforeCaret(expected: String, text: String)
    case startRecording
    case stopRecording(transcribe: Bool)
    case orb(state: OrbState, text: String?)
    /// Configure the Wisp (protocol v7); `enabled: false` removes it and the dictation orb is used again.
    case setWisp(enabled: Bool, hideForSharing: Bool, voiceFunction: String, hotkey: Hotkey?,
                 positions: [WispPosition], switches: WispSwitches, assistant: WispAssistant)
    /// Ask the assistant a spoken question: open the panel, attach the default context, send `assistant_ask`.
    case assistantSubmit(id: Int, text: String)
    /// The assistant's answer so far, or the error to show.
    case assistantAnswer(id: Int, state: AssistantState, text: String)
    /// The assistant wants to read something: "selection", "field", "window_title", "this_window", "all_windows" or
    /// "window_list". Answer with `assistant_read_result` (phase 3).
    case assistantRead(id: Int, call: Int, what: String)
    /// A line about what the assistant is doing, shown under the question.
    case assistantStep(id: Int, text: String)
    /// Ask the user's permission for one step; nothing happens before the answer (phase 3).
    case assistantConfirm(id: Int, call: Int, title: String, detail: String, warning: String?)
    case quit
    /// Any `type` this build does not know (decode only).
    case unknown
}

private struct Keys: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

extension NativeEvent: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let type = try c.decode(String.self, forKey: Keys("type"))
        switch type {
        case "hello":
            self = .hello(version: try c.decode(Int.self, forKey: Keys("version")),
                          pid: try c.decode(Int.self, forKey: Keys("pid")))
        case "permissions":
            self = .permissions(accessibility: try c.decode(Bool.self, forKey: Keys("accessibility")),
                                microphone: try c.decode(MicStatus.self, forKey: Keys("microphone")),
                                screenRecording: try c.decodeIfPresent(Bool.self, forKey: Keys("screen_recording")) ?? false)
        case "focus":
            self = .focus(appBundleId: try c.decode(String.self, forKey: Keys("app_bundle_id")),
                          appName: try c.decode(String.self, forKey: Keys("app_name")),
                          secure: try c.decode(Bool.self, forKey: Keys("secure")),
                          editable: try c.decode(Bool.self, forKey: Keys("editable")))
        case "text_state":
            self = .textState(appBundleId: try c.decode(String.self, forKey: Keys("app_bundle_id")),
                              secure: try c.decode(Bool.self, forKey: Keys("secure")),
                              beforeCaret: try c.decode(String.self, forKey: Keys("before_caret")),
                              selectionLen: try c.decode(Int.self, forKey: Keys("selection_len")),
                              caret: try c.decodeIfPresent(Rect.self, forKey: Keys("caret")))
        case "context_state":
            self = .contextState(appBundleId: try c.decode(String.self, forKey: Keys("app_bundle_id")),
                                 windowTitle: try c.decodeIfPresent(String.self, forKey: Keys("window_title")),
                                 afterCaret: try c.decode(String.self, forKey: Keys("after_caret")))
        case "screen_text":
            self = .screenText(scope: try c.decode(ContextScope.self, forKey: Keys("scope")),
                               appBundleId: try c.decode(String.self, forKey: Keys("app_bundle_id")),
                               text: try c.decode(String.self, forKey: Keys("text")),
                               ms: try c.decode(Int.self, forKey: Keys("ms")))
        case "selection":
            self = .selection(appBundleId: try c.decode(String.self, forKey: Keys("app_bundle_id")),
                              text: try c.decode(String.self, forKey: Keys("text")),
                              secure: try c.decode(Bool.self, forKey: Keys("secure")),
                              source: try c.decodeIfPresent(SelectionSource.self, forKey: Keys("source")),
                              anchor: try c.decodeIfPresent(Rect.self, forKey: Keys("anchor")),
                              action: try c.decodeIfPresent(Int.self, forKey: Keys("action")))
        case "woke":
            self = .woke
        case "menu_choice":
            self = .menuChoice(index: try c.decode(Int.self, forKey: Keys("index")))
        case "menu_cancel":
            self = .menuCancel
        case "replace_result":
            self = .replaceResult(ok: try c.decode(Bool.self, forKey: Keys("ok")),
                                  method: try c.decodeIfPresent(String.self, forKey: Keys("method")),
                                  error: try c.decodeIfPresent(String.self, forKey: Keys("error")))
        case "dictation_key":
            self = .dictationKey(pressed: try c.decode(Bool.self, forKey: Keys("pressed")))
        case "transcript":
            self = .transcript(text: try c.decode(String.self, forKey: Keys("text")),
                               language: try c.decodeIfPresent(String.self, forKey: Keys("language")),
                               speech: try c.decode(Bool.self, forKey: Keys("speech")),
                               audioMs: try c.decode(Int.self, forKey: Keys("audio_ms")),
                               transcribeMs: try c.decode(Int.self, forKey: Keys("transcribe_ms")))
        case "dictation_selection":
            self = .dictationSelection(appBundleId: try c.decode(String.self, forKey: Keys("app_bundle_id")),
                                       text: try c.decode(String.self, forKey: Keys("text")))
        case "clipboard_text":
            self = .clipboardText(text: try c.decode(String.self, forKey: Keys("text")))
        case "typo":
            self = .typo(word: try c.decode(String.self, forKey: Keys("word")),
                         fix: try c.decode(String.self, forKey: Keys("fix")),
                         trailing: try c.decode(String.self, forKey: Keys("trailing")))
        case "dictation_error":
            self = .dictationError(reason: try c.decode(String.self, forKey: Keys("reason")))
        case "dictation_status":
            self = .dictationStatus(modelLoaded: try c.decode(Bool.self, forKey: Keys("model_loaded")),
                                    error: try c.decodeIfPresent(String.self, forKey: Keys("error")))
        case "error":
            self = .error(message: try c.decode(String.self, forKey: Keys("message")))
        case "insert_refused":
            self = .insertRefused(reason: try c.decode(String.self, forKey: Keys("reason")))
        case "quit_requested":
            self = .quitRequested
        case "edit":
            self = .edit(kind: (try? c.decode(EditKind.self, forKey: Keys("kind"))) ?? .other,
                         text: try c.decodeIfPresent(String.self, forKey: Keys("text")))
        case "key":
            self = .key(try c.decode(Key.self, forKey: Keys("key")),
                        shown: try c.decodeIfPresent(String.self, forKey: Keys("shown")))
        case "wisp_moved":
            self = .wispMoved(display: try c.decode(String.self, forKey: Keys("display")),
                              x: try c.decode(Double.self, forKey: Keys("x")),
                              y: try c.decode(Double.self, forKey: Keys("y")))
        case "wisp_action":
            self = .wispAction(kind: try c.decode(String.self, forKey: Keys("kind")),
                               value: try c.decodeIfPresent(String.self, forKey: Keys("value")))
        case "assistant_ask":
            self = .assistantAsk(id: try c.decode(Int.self, forKey: Keys("id")),
                                 text: try c.decode(String.self, forKey: Keys("text")),
                                 context: try c.decode(AssistantContext.self, forKey: Keys("context")))
        case "assistant_task":
            self = .assistantTask(id: try c.decode(Int.self, forKey: Keys("id")),
                                  text: try c.decode(String.self, forKey: Keys("text")),
                                  kind: try c.decode(String.self, forKey: Keys("kind")))
        case "assistant_action":
            self = .assistantAction(id: try c.decode(Int.self, forKey: Keys("id")),
                                    kind: try c.decode(String.self, forKey: Keys("kind")))
        case "assistant_read_result":
            self = .assistantReadResult(id: try c.decode(Int.self, forKey: Keys("id")),
                                        call: try c.decode(Int.self, forKey: Keys("call")),
                                        text: try c.decode(String.self, forKey: Keys("text")))
        case "assistant_confirmed":
            self = .assistantConfirmed(id: try c.decode(Int.self, forKey: Keys("id")),
                                       call: try c.decode(Int.self, forKey: Keys("call")),
                                       allow: try c.decode(Bool.self, forKey: Keys("allow")))
        default:
            self = .unknown
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .hello(version, pid):
            try c.encode("hello", forKey: Keys("type"))
            try c.encode(version, forKey: Keys("version"))
            try c.encode(pid, forKey: Keys("pid"))
        case let .permissions(accessibility, microphone, screenRecording):
            try c.encode("permissions", forKey: Keys("type"))
            try c.encode(accessibility, forKey: Keys("accessibility"))
            try c.encode(microphone, forKey: Keys("microphone"))
            try c.encode(screenRecording, forKey: Keys("screen_recording"))
        case let .focus(appBundleId, appName, secure, editable):
            try c.encode("focus", forKey: Keys("type"))
            try c.encode(appBundleId, forKey: Keys("app_bundle_id"))
            try c.encode(appName, forKey: Keys("app_name"))
            try c.encode(secure, forKey: Keys("secure"))
            try c.encode(editable, forKey: Keys("editable"))
        case let .textState(appBundleId, secure, beforeCaret, selectionLen, caret):
            try c.encode("text_state", forKey: Keys("type"))
            try c.encode(appBundleId, forKey: Keys("app_bundle_id"))
            try c.encode(secure, forKey: Keys("secure"))
            try c.encode(beforeCaret, forKey: Keys("before_caret"))
            try c.encode(selectionLen, forKey: Keys("selection_len"))
            try c.encode(caret, forKey: Keys("caret"))  // explicit null when absent
        case let .contextState(appBundleId, windowTitle, afterCaret):
            try c.encode("context_state", forKey: Keys("type"))
            try c.encode(appBundleId, forKey: Keys("app_bundle_id"))
            try c.encode(windowTitle, forKey: Keys("window_title"))  // explicit null when absent
            try c.encode(afterCaret, forKey: Keys("after_caret"))
        case let .screenText(scope, appBundleId, text, ms):
            try c.encode("screen_text", forKey: Keys("type"))
            try c.encode(scope, forKey: Keys("scope"))
            try c.encode(appBundleId, forKey: Keys("app_bundle_id"))
            try c.encode(text, forKey: Keys("text"))
            try c.encode(ms, forKey: Keys("ms"))
        case let .selection(appBundleId, text, secure, source, anchor, action):
            try c.encode("selection", forKey: Keys("type"))
            try c.encode(appBundleId, forKey: Keys("app_bundle_id"))
            try c.encode(text, forKey: Keys("text"))
            try c.encode(secure, forKey: Keys("secure"))
            try c.encode(source, forKey: Keys("source"))  // explicit null when absent
            try c.encode(anchor, forKey: Keys("anchor"))
            try c.encodeIfPresent(action, forKey: Keys("action"))
        case .woke:
            try c.encode("woke", forKey: Keys("type"))
        case let .menuChoice(index):
            try c.encode("menu_choice", forKey: Keys("type"))
            try c.encode(index, forKey: Keys("index"))
        case .menuCancel:
            try c.encode("menu_cancel", forKey: Keys("type"))
        case let .replaceResult(ok, method, error):
            try c.encode("replace_result", forKey: Keys("type"))
            try c.encode(ok, forKey: Keys("ok"))
            try c.encode(method, forKey: Keys("method"))
            try c.encode(error, forKey: Keys("error"))
        case let .dictationKey(pressed):
            try c.encode("dictation_key", forKey: Keys("type"))
            try c.encode(pressed, forKey: Keys("pressed"))
        case let .transcript(text, language, speech, audioMs, transcribeMs):
            try c.encode("transcript", forKey: Keys("type"))
            try c.encode(text, forKey: Keys("text"))
            try c.encode(language, forKey: Keys("language"))
            try c.encode(speech, forKey: Keys("speech"))
            try c.encode(audioMs, forKey: Keys("audio_ms"))
            try c.encode(transcribeMs, forKey: Keys("transcribe_ms"))
        case let .dictationSelection(appBundleId, text):
            try c.encode("dictation_selection", forKey: Keys("type"))
            try c.encode(appBundleId, forKey: Keys("app_bundle_id"))
            try c.encode(text, forKey: Keys("text"))
        case let .clipboardText(text):
            try c.encode("clipboard_text", forKey: Keys("type"))
            try c.encode(text, forKey: Keys("text"))
        case let .typo(word, fix, trailing):
            try c.encode("typo", forKey: Keys("type"))
            try c.encode(word, forKey: Keys("word"))
            try c.encode(fix, forKey: Keys("fix"))
            try c.encode(trailing, forKey: Keys("trailing"))
        case let .dictationError(reason):
            try c.encode("dictation_error", forKey: Keys("type"))
            try c.encode(reason, forKey: Keys("reason"))
        case let .dictationStatus(modelLoaded, error):
            try c.encode("dictation_status", forKey: Keys("type"))
            try c.encode(modelLoaded, forKey: Keys("model_loaded"))
            try c.encode(error, forKey: Keys("error"))
        case let .error(message):
            try c.encode("error", forKey: Keys("type"))
            try c.encode(message, forKey: Keys("message"))
        case let .insertRefused(reason):
            try c.encode("insert_refused", forKey: Keys("type"))
            try c.encode(reason, forKey: Keys("reason"))
        case .quitRequested:
            try c.encode("quit_requested", forKey: Keys("type"))
        case let .edit(kind, text):
            try c.encode("edit", forKey: Keys("type"))
            try c.encode(kind, forKey: Keys("kind"))
            try c.encodeIfPresent(text, forKey: Keys("text"))
        case let .key(key, shown):
            try c.encode("key", forKey: Keys("type"))
            try c.encode(key, forKey: Keys("key"))
            try c.encodeIfPresent(shown, forKey: Keys("shown"))
        case let .wispMoved(display, x, y):
            try c.encode("wisp_moved", forKey: Keys("type"))
            try c.encode(display, forKey: Keys("display"))
            try c.encode(x, forKey: Keys("x"))
            try c.encode(y, forKey: Keys("y"))
        case let .wispAction(kind, value):
            try c.encode("wisp_action", forKey: Keys("type"))
            try c.encode(kind, forKey: Keys("kind"))
            try c.encodeIfPresent(value, forKey: Keys("value"))
        case let .assistantAsk(id, text, context):
            try c.encode("assistant_ask", forKey: Keys("type"))
            try c.encode(id, forKey: Keys("id"))
            try c.encode(text, forKey: Keys("text"))
            try c.encode(context, forKey: Keys("context"))
        case let .assistantTask(id, text, kind):
            try c.encode("assistant_task", forKey: Keys("type"))
            try c.encode(id, forKey: Keys("id"))
            try c.encode(text, forKey: Keys("text"))
            try c.encode(kind, forKey: Keys("kind"))
        case let .assistantAction(id, kind):
            try c.encode("assistant_action", forKey: Keys("type"))
            try c.encode(id, forKey: Keys("id"))
            try c.encode(kind, forKey: Keys("kind"))
        case let .assistantReadResult(id, call, text):
            try c.encode("assistant_read_result", forKey: Keys("type"))
            try c.encode(id, forKey: Keys("id"))
            try c.encode(call, forKey: Keys("call"))
            try c.encode(text, forKey: Keys("text"))
        case let .assistantConfirmed(id, call, allow):
            try c.encode("assistant_confirmed", forKey: Keys("type"))
            try c.encode(id, forKey: Keys("id"))
            try c.encode(call, forKey: Keys("call"))
            try c.encode(allow, forKey: Keys("allow"))
        case .unknown:
            try c.encode("unknown", forKey: Keys("type"))
        }
    }
}

extension CoreCommand: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let type = try c.decode(String.self, forKey: Keys("type"))
        switch type {
        case "hello_ack":
            self = .helloAck(version: try c.decode(Int.self, forKey: Keys("version")))
        case "reject":
            self = .reject(reason: try c.decode(String.self, forKey: Keys("reason")))
        case "show_chip":
            self = .showChip(text: try c.decode(String.self, forKey: Keys("text")),
                             anchor: try c.decode(Rect.self, forKey: Keys("anchor")))
        case "hide_chip": self = .hideChip
        case "insert_text": self = .insertText(text: try c.decode(String.self, forKey: Keys("text")))
        case "post_key": self = .postKey(try c.decode(Key.self, forKey: Keys("key")))
        case "capture_keys": self = .captureKeys(active: try c.decode(Bool.self, forKey: Keys("active")))
        case "request_permissions": self = .requestPermissions
        case "set_context_mode":
            self = .setContextMode(scope: try c.decode(ContextScope.self, forKey: Keys("scope")),
                                   exclude: try c.decodeIfPresent([String].self, forKey: Keys("exclude")) ?? [],
                                   clipboard: try c.decodeIfPresent(Bool.self, forKey: Keys("clipboard")) ?? false)
        case "request_screen_recording": self = .requestScreenRecording
        case "show_menu":
            self = .showMenu(title: try c.decode(String.self, forKey: Keys("title")),
                             items: try c.decode([String].self, forKey: Keys("items")),
                             anchor: try c.decodeIfPresent(Rect.self, forKey: Keys("anchor")),
                             preview: try c.decodeIfPresent(String.self, forKey: Keys("preview")))
        case "menu_status":
            self = .menuStatus(text: try c.decode(String.self, forKey: Keys("text")),
                               busy: try c.decode(Bool.self, forKey: Keys("busy")),
                               error: try c.decode(Bool.self, forKey: Keys("error")))
        case "hide_menu": self = .hideMenu
        case "replace_selection":
            self = .replaceSelection(expected: try c.decode(String.self, forKey: Keys("expected")),
                                     text: try c.decode(String.self, forKey: Keys("text")))
        case "set_hotkey": self = .setHotkey(try c.decodeIfPresent(Hotkey.self, forKey: Keys("hotkey")))
        case "set_ghost_keys":
            self = .setGhostKeys(acceptWord: try c.decodeIfPresent(Hotkey.self, forKey: Keys("accept_word")),
                                 acceptAll: try c.decodeIfPresent(Hotkey.self, forKey: Keys("accept_all")),
                                 dismiss: try c.decodeIfPresent(Hotkey.self, forKey: Keys("dismiss")))
        case "set_action_hotkeys":
            self = .setActionHotkeys(try c.decode([ActionHotkey].self, forKey: Keys("hotkeys")))
        case "set_dictation":
            self = .setDictation(hotkey: try c.decodeIfPresent(Hotkey.self, forKey: Keys("hotkey")),
                                 modelPath: try c.decodeIfPresent(String.self, forKey: Keys("model_path")),
                                 language: try c.decode(String.self, forKey: Keys("language")),
                                 prompt: try c.decodeIfPresent(String.self, forKey: Keys("prompt")),
                                 sounds: try c.decodeIfPresent(Bool.self, forKey: Keys("sounds")) ?? false)
        case "copy_text": self = .copyText(text: try c.decode(String.self, forKey: Keys("text")))
        case "replace_before_caret":
            self = .replaceBeforeCaret(expected: try c.decode(String.self, forKey: Keys("expected")),
                                       text: try c.decode(String.self, forKey: Keys("text")))
        case "start_recording": self = .startRecording
        case "stop_recording": self = .stopRecording(transcribe: try c.decode(Bool.self, forKey: Keys("transcribe")))
        case "orb":
            self = .orb(state: try c.decode(OrbState.self, forKey: Keys("state")),
                        text: try c.decodeIfPresent(String.self, forKey: Keys("text")))
        case "set_wisp":
            self = .setWisp(enabled: try c.decode(Bool.self, forKey: Keys("enabled")),
                            hideForSharing: try c.decodeIfPresent(Bool.self, forKey: Keys("hide_for_sharing")) ?? false,
                            voiceFunction: try c.decodeIfPresent(String.self, forKey: Keys("voice_function")) ?? "dictate",
                            hotkey: try c.decodeIfPresent(Hotkey.self, forKey: Keys("hotkey")),
                            positions: try c.decodeIfPresent([WispPosition].self, forKey: Keys("positions")) ?? [],
                            switches: try c.decodeIfPresent(WispSwitches.self, forKey: Keys("switches")) ?? WispSwitches(),
                            assistant: try c.decodeIfPresent(WispAssistant.self, forKey: Keys("assistant")) ?? WispAssistant())
        case "assistant_submit":
            self = .assistantSubmit(id: try c.decode(Int.self, forKey: Keys("id")), text: try c.decode(String.self, forKey: Keys("text")))
        case "assistant_read":
            self = .assistantRead(id: try c.decode(Int.self, forKey: Keys("id")),
                                  call: try c.decode(Int.self, forKey: Keys("call")),
                                  what: try c.decode(String.self, forKey: Keys("what")))
        case "assistant_step":
            self = .assistantStep(id: try c.decode(Int.self, forKey: Keys("id")), text: try c.decode(String.self, forKey: Keys("text")))
        case "assistant_confirm":
            self = .assistantConfirm(id: try c.decode(Int.self, forKey: Keys("id")),
                                     call: try c.decode(Int.self, forKey: Keys("call")),
                                     title: try c.decode(String.self, forKey: Keys("title")),
                                     detail: try c.decode(String.self, forKey: Keys("detail")),
                                     warning: try c.decodeIfPresent(String.self, forKey: Keys("warning")))
        case "assistant_answer":
            self = .assistantAnswer(id: try c.decode(Int.self, forKey: Keys("id")),
                                    state: try c.decode(AssistantState.self, forKey: Keys("state")),
                                    text: try c.decode(String.self, forKey: Keys("text")))
        case "quit": self = .quit
        default: self = .unknown
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .helloAck(version):
            try c.encode("hello_ack", forKey: Keys("type"))
            try c.encode(version, forKey: Keys("version"))
        case let .reject(reason):
            try c.encode("reject", forKey: Keys("type"))
            try c.encode(reason, forKey: Keys("reason"))
        case let .showChip(text, anchor):
            try c.encode("show_chip", forKey: Keys("type"))
            try c.encode(text, forKey: Keys("text"))
            try c.encode(anchor, forKey: Keys("anchor"))
        case .hideChip: try c.encode("hide_chip", forKey: Keys("type"))
        case let .insertText(text):
            try c.encode("insert_text", forKey: Keys("type"))
            try c.encode(text, forKey: Keys("text"))
        case let .postKey(key):
            try c.encode("post_key", forKey: Keys("type"))
            try c.encode(key, forKey: Keys("key"))
        case let .captureKeys(active):
            try c.encode("capture_keys", forKey: Keys("type"))
            try c.encode(active, forKey: Keys("active"))
        case .requestPermissions: try c.encode("request_permissions", forKey: Keys("type"))
        case let .setContextMode(scope, exclude, clipboard):
            try c.encode("set_context_mode", forKey: Keys("type"))
            try c.encode(scope, forKey: Keys("scope"))
            try c.encode(exclude, forKey: Keys("exclude"))
            try c.encode(clipboard, forKey: Keys("clipboard"))
        case .requestScreenRecording: try c.encode("request_screen_recording", forKey: Keys("type"))
        case let .showMenu(title, items, anchor, preview):
            try c.encode("show_menu", forKey: Keys("type"))
            try c.encode(title, forKey: Keys("title"))
            try c.encode(items, forKey: Keys("items"))
            try c.encode(anchor, forKey: Keys("anchor"))
            try c.encode(preview, forKey: Keys("preview"))
        case let .menuStatus(text, busy, error):
            try c.encode("menu_status", forKey: Keys("type"))
            try c.encode(text, forKey: Keys("text"))
            try c.encode(busy, forKey: Keys("busy"))
            try c.encode(error, forKey: Keys("error"))
        case .hideMenu: try c.encode("hide_menu", forKey: Keys("type"))
        case let .replaceSelection(expected, text):
            try c.encode("replace_selection", forKey: Keys("type"))
            try c.encode(expected, forKey: Keys("expected"))
            try c.encode(text, forKey: Keys("text"))
        case let .setHotkey(hotkey):
            try c.encode("set_hotkey", forKey: Keys("type"))
            try c.encode(hotkey, forKey: Keys("hotkey"))
        case let .setGhostKeys(acceptWord, acceptAll, dismiss):
            try c.encode("set_ghost_keys", forKey: Keys("type"))
            try c.encode(acceptWord, forKey: Keys("accept_word"))
            try c.encode(acceptAll, forKey: Keys("accept_all"))
            try c.encode(dismiss, forKey: Keys("dismiss"))
        case let .setActionHotkeys(hotkeys):
            try c.encode("set_action_hotkeys", forKey: Keys("type"))
            try c.encode(hotkeys, forKey: Keys("hotkeys"))
        case let .setDictation(hotkey, modelPath, language, prompt, sounds):
            try c.encode("set_dictation", forKey: Keys("type"))
            try c.encode(hotkey, forKey: Keys("hotkey"))
            try c.encode(modelPath, forKey: Keys("model_path"))
            try c.encode(language, forKey: Keys("language"))
            try c.encode(prompt, forKey: Keys("prompt"))
            try c.encode(sounds, forKey: Keys("sounds"))
        case let .copyText(text):
            try c.encode("copy_text", forKey: Keys("type"))
            try c.encode(text, forKey: Keys("text"))
        case let .replaceBeforeCaret(expected, text):
            try c.encode("replace_before_caret", forKey: Keys("type"))
            try c.encode(expected, forKey: Keys("expected"))
            try c.encode(text, forKey: Keys("text"))
        case .startRecording: try c.encode("start_recording", forKey: Keys("type"))
        case let .stopRecording(transcribe):
            try c.encode("stop_recording", forKey: Keys("type"))
            try c.encode(transcribe, forKey: Keys("transcribe"))
        case let .orb(state, text):
            try c.encode("orb", forKey: Keys("type"))
            try c.encode(state, forKey: Keys("state"))
            try c.encode(text, forKey: Keys("text"))
        case let .assistantSubmit(id, text):
            try c.encode("assistant_submit", forKey: Keys("type"))
            try c.encode(id, forKey: Keys("id"))
            try c.encode(text, forKey: Keys("text"))
        case let .assistantRead(id, call, what):
            try c.encode("assistant_read", forKey: Keys("type"))
            try c.encode(id, forKey: Keys("id"))
            try c.encode(call, forKey: Keys("call"))
            try c.encode(what, forKey: Keys("what"))
        case let .assistantStep(id, text):
            try c.encode("assistant_step", forKey: Keys("type"))
            try c.encode(id, forKey: Keys("id"))
            try c.encode(text, forKey: Keys("text"))
        case let .assistantConfirm(id, call, title, detail, warning):
            try c.encode("assistant_confirm", forKey: Keys("type"))
            try c.encode(id, forKey: Keys("id"))
            try c.encode(call, forKey: Keys("call"))
            try c.encode(title, forKey: Keys("title"))
            try c.encode(detail, forKey: Keys("detail"))
            try c.encodeIfPresent(warning, forKey: Keys("warning"))
        case let .assistantAnswer(id, state, text):
            try c.encode("assistant_answer", forKey: Keys("type"))
            try c.encode(id, forKey: Keys("id"))
            try c.encode(state, forKey: Keys("state"))
            try c.encode(text, forKey: Keys("text"))
        case let .setWisp(enabled, hideForSharing, voiceFunction, hotkey, positions, switches, assistant):
            try c.encode("set_wisp", forKey: Keys("type"))
            try c.encode(enabled, forKey: Keys("enabled"))
            try c.encode(hideForSharing, forKey: Keys("hide_for_sharing"))
            try c.encode(voiceFunction, forKey: Keys("voice_function"))
            try c.encode(hotkey, forKey: Keys("hotkey"))
            try c.encode(positions, forKey: Keys("positions"))
            try c.encode(switches, forKey: Keys("switches"))
            try c.encode(assistant, forKey: Keys("assistant"))
        case .quit: try c.encode("quit", forKey: Keys("type"))
        case .unknown: try c.encode("unknown", forKey: Keys("type"))
        }
    }
}

/// JSON-lines encoding helpers.
public enum ProtocolCodec {
    /// Encode a message as one JSON line including the trailing newline.
    public static func encodeLine<T: Encodable>(_ message: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var data = try encoder.encode(message)
        data.append(0x0A)
        return data
    }

    public static func decodeCommand(_ line: String) throws -> CoreCommand {
        try JSONDecoder().decode(CoreCommand.self, from: Data(line.utf8))
    }

    public static func decodeEvent(_ line: String) throws -> NativeEvent {
        try JSONDecoder().decode(NativeEvent.self, from: Data(line.utf8))
    }
}
