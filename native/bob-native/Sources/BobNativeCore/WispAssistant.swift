import AppKit
import Foundation

/// What was in front of the user when the Wisp's panel opened (spec floating-assistant FA-11). Contains the user's
/// text, so it is never logged. Read through Accessibility only; nothing is read from a password field, a quiet
/// app or BOB itself.
public struct AssistantTarget: Equatable, Sendable {
    public var app: String = ""
    public var pid: Int32 = 0
    public var windowTitle: String?
    public var selection: String?
    public var field: String?
    public init(app: String = "", pid: Int32 = 0, windowTitle: String? = nil, selection: String? = nil, field: String? = nil) {
        self.app = app
        self.pid = pid
        self.windowTitle = windowTitle
        self.selection = selection
        self.field = field
    }
}

/// Which attachments the user left switched on for the next question.
public struct AssistantChips: Equatable, Sendable {
    public var selection = true
    public var field = true
    /// Off by default: of everything that can be attached, the window title hijacked answers most often on the
    /// default model (1 of 12 runs with a planted instruction, docs/PERFORMANCE.md).
    public var window = false
    /// "active_window" or "all_screens" when screen text is attached; `nil`: off. Off by default and every time.
    public var screen: String?
    public init(selection: Bool = true, field: Bool = true, window: Bool = false, screen: String? = nil) {
        self.selection = selection
        self.field = field
        self.window = window
        self.screen = screen
    }
}

/// Pure rules for what goes into a question (unit-tested).
public enum AssistantContextBuilder {
    public static let maxSelection = 4_000
    public static let maxField = 4_000
    public static let maxTitle = 200
    public static let maxQuestion = 2_000

    /// The context to send: only what the chips allow and the target has. Secure and quiet apps give nothing.
    public static func context(target: AssistantTarget, chips: AssistantChips, screen: String?) -> AssistantContext {
        func cut(_ text: String?, _ limit: Int) -> String? {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return String(text.prefix(limit))
        }
        return AssistantContext(
            app: target.app,
            windowTitle: chips.window ? cut(target.windowTitle, maxTitle) : nil,
            selection: chips.selection ? cut(target.selection, maxSelection) : nil,
            field: chips.field ? cut(target.field, maxField) : nil,
            screen: chips.screen == nil ? nil : cut(screen, ScreenTextLayout.defaultMaxChars))
    }

    /// The question, trimmed and bounded; `nil` when there is nothing to ask.
    public static func question(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : String(t.prefix(maxQuestion))
    }

    /// Label of a chip with how much it holds ("Selection · 240 characters").
    public static func chipLabel(_ name: String, text: String?) -> String {
        guard let text, !text.isEmpty else { return name }
        let n = text.count
        return "\(name) · \(n) character\(n == 1 ? "" : "s")"
    }
}

/// Reads the target through Accessibility.
public enum AssistantReader {
    /// The frontmost app's focused element, its selection, the text around the cursor and the window title.
    /// `exclude` holds the quiet apps, BOB and the system surfaces that are never read.
    public static func read(exclude: Set<String>) -> AssistantTarget {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bundle = front.bundleIdentifier, !exclude.contains(bundle) else { return AssistantTarget() }
        var target = AssistantTarget(app: bundle, pid: front.processIdentifier)
        target.windowTitle = AXReader.focusedWindowTitle(pid: front.processIdentifier)
        guard let element = AXReader.focusedElement(), AXReader.pid(of: element) == front.processIdentifier else {
            return target
        }
        // A password field gives nothing, not even the window title of its app (SEC rules: secure fields are quiet).
        if AXReader.string(element, kAXSubroleAttribute) == (kAXSecureTextFieldSubrole as String) {
            return AssistantTarget(app: bundle, pid: front.processIdentifier)
        }
        target.selection = AXReader.string(element, kAXSelectedTextAttribute).flatMap { $0.isEmpty ? nil : $0 }
        let snap = AXReader.snapshot(of: element)
        if snap.editable {
            let around = (snap.beforeCaret ?? "") + (snap.afterCaret ?? "")
            target.field = around.isEmpty ? nil : around
        }
        return target
    }
}
