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
    /// "active_window" or "all_windows" when screen text is attached; `nil`: off. Off by default and every time.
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
            screen: chips.screen == nil ? nil : cut(screen, ScreenContext.assistantMaxChars))
    }

    /// The question, trimmed and bounded; `nil` when there is nothing to ask.
    public static func question(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : String(t.prefix(maxQuestion))
    }

    /// Words that show the user means what is on the screen, not text they selected.
    static let screenWords = ["screen", "window", "page", "tab ", "looking at", "do you see", "can you see", "on my display",
                              "this app", "right now"]

    /// The question is about what is on the screen (so a screen attachment is probably wanted).
    public static func mentionsScreen(_ question: String) -> Bool {
        let q = " " + question.lowercased() + " "
        return screenWords.contains { q.contains($0) }
    }

    /// What was really sent with a question, for the line under it ("Used: selected text (23 characters)").
    public static func usedSummary(_ context: AssistantContext, screenAsked: Bool) -> String {
        func part(_ name: String, _ text: String?) -> String? {
            guard let text else { return nil }
            return "\(name) (\(text.count) character\(text.count == 1 ? "" : "s"))"
        }
        var parts = [part("selected text", context.selection), part("text around the cursor", context.field),
                     part("window title", context.windowTitle)].compactMap { $0 }
        if screenAsked {
            parts.append(part("screen text", context.screen) ?? "screen text (nothing was recognized)")
        }
        return parts.isEmpty ? "Used: nothing from your screen or apps" : "Used: " + parts.joined(separator: ", ")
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
    /// The app the user is working in: the frontmost one, or, when BOB's own window is in front (its settings page
    /// is open), the topmost window of another app. A quiet app in front is never skipped past: nothing is read.
    static func targetApp(exclude: Set<String>) -> (bundle: String, pid: pid_t)? {
        let front = NSWorkspace.shared.frontmostApplication.flatMap { app in
            app.bundleIdentifier.map { (bundle: $0, pid: app.processIdentifier) }
        }
        var windows: [(bundle: String, pid: pid_t)] = []
        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] {
            for window in list where (window[kCGWindowLayer as String] as? Int) == 0 {
                guard let pid = (window[kCGWindowOwnerPID as String] as? Int).map(pid_t.init),
                      let app = NSRunningApplication(processIdentifier: pid),
                      app.activationPolicy == .regular, let bundle = app.bundleIdentifier else { continue }
                windows.append((bundle, pid))
            }
        }
        return pickTarget(front: front, windows: windows, exclude: exclude, own: ScreenContext.ownBundleIds)
    }
    /// Pure: the app to read. The frontmost one unless it is BOB; then the topmost window of another app. An app on
    /// the quiet list is never read, and never skipped past to reach something behind it.
    static func pickTarget(
        front: (bundle: String, pid: pid_t)?, windows: [(bundle: String, pid: pid_t)],
        exclude: Set<String>, own: Set<String>
    ) -> (bundle: String, pid: pid_t)? {
        if let front, !own.contains(front.bundle) { return exclude.contains(front.bundle) ? nil : front }
        guard let top = windows.first(where: { !own.contains($0.bundle) }) else { return nil }
        return exclude.contains(top.bundle) ? nil : top
    }
    /// The target app's focused element, its selection, the text around the cursor and the window title.
    /// `exclude` holds the quiet apps, BOB and the system surfaces that are never read.
    public static func read(exclude: Set<String>) -> AssistantTarget {
        guard let app = targetApp(exclude: exclude) else { return AssistantTarget() }
        var target = AssistantTarget(app: app.bundle, pid: app.pid)
        target.windowTitle = AXReader.focusedWindowTitle(pid: app.pid)
        let application = AXUIElementCreateApplication(app.pid)
        guard let value = AXReader.attribute(application, kAXFocusedUIElementAttribute),
              let element = CheckedCast.element(value) else { return target }
        // A password field gives nothing, not even the window title of its app (secure fields are quiet).
        if AXReader.string(element, kAXSubroleAttribute) == (kAXSecureTextFieldSubrole as String) {
            return AssistantTarget(app: app.bundle, pid: app.pid)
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

/// The rules of a watch (FA-20) that need no system calls.
public enum WatchGuard {
    /// What the helper answers when the watched window may not be read now. The core skips that look.
    public static let hidden = "[window not visible]"
    /// May the watched app's window be read now? Never for a quiet app or BOB, and only while the app has a window
    /// on screen (a minimized or closed window, or another Space, is not read).
    public static func mayRead(bundle: String?, pid: pid_t, exclude: Set<String>, own: Set<String>,
                               onScreen: [pid_t]) -> Bool {
        guard let bundle, !exclude.contains(bundle), !own.contains(bundle) else { return false }
        return onScreen.contains(pid)
    }
}
/// The open windows as one text for the assistant ("Mail — Re: plan"), when it asks for the window list.
public enum WindowLister {
    public static let maxLines = 20

    /// Pure: one line per window, apps without a title by name only, the same line only once.
    public static func format(_ entries: [(app: String, title: String)]) -> String {
        var seen = Set<String>()
        var lines: [String] = []
        for entry in entries {
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)
            let line = title.isEmpty ? entry.app : "\(entry.app) — \(title)"
            if seen.insert(line).inserted { lines.append(line) }
            if lines.count == maxLines { break }
        }
        return lines.joined(separator: "\n")
    }

    /// The on-screen windows of regular apps, front to back, without quiet apps, BOB and the system surfaces.
    public static func read(exclude: Set<String>) -> String {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return "" }
        var entries: [(app: String, title: String)] = []
        for window in list where (window[kCGWindowLayer as String] as? Int) == 0 {
            guard let pid = (window[kCGWindowOwnerPID as String] as? Int).map(pid_t.init),
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
                  let bundle = app.bundleIdentifier, !exclude.contains(bundle) else { continue }
            entries.append((app.localizedName ?? bundle, (window[kCGWindowName as String] as? String) ?? ""))
        }
        return format(entries)
    }
}
