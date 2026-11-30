import ApplicationServices
import CoreGraphics
import Foundation
import os

/// Keys that drive the Selection Actions menu (SA-4).
public enum MenuKey: Equatable, Sendable {
    case up, down, enter, escape
}

/// One Ghost Text key: a key code plus the four modifiers that must match exactly (protocol v6).
public struct KeyBinding: Equatable, Sendable {
    public var keyCode: Int64
    public var shift: Bool
    public var cmd: Bool
    public var ctrl: Bool
    public var option: Bool
    public init(keyCode: Int64, shift: Bool = false, cmd: Bool = false, ctrl: Bool = false, option: Bool = false) {
        self.keyCode = keyCode
        self.shift = shift
        self.cmd = cmd
        self.ctrl = ctrl
        self.option = option
    }
    /// From the wire form. Nil for an unusable key code or an unknown modifier name (the role is then off).
    public init?(_ hotkey: Hotkey) {
        guard (0...0x7F).contains(hotkey.keyCode) else { return nil }
        var b = KeyBinding(keyCode: Int64(hotkey.keyCode))
        for name in hotkey.modifiers {
            switch name.lowercased() {
            case "shift": b.shift = true
            case "cmd", "command": b.cmd = true
            case "control", "ctrl": b.ctrl = true
            case "option", "alt": b.option = true
            default: return nil
            }
        }
        self = b
    }
    /// The flags to post for this key.
    var cgFlags: CGEventFlags {
        var f: CGEventFlags = []
        if shift { f.insert(.maskShift) }
        if cmd { f.insert(.maskCommand) }
        if ctrl { f.insert(.maskControl) }
        if option { f.insert(.maskAlternate) }
        return f
    }
    /// Exact match: the key code and each of the four modifiers. Caps Lock and the numeric-pad flag are
    /// ignored; Fn is handled by the caller.
    func matches(keyCode: Int64, flags: CGEventFlags) -> Bool {
        self.keyCode == keyCode
            && shift == flags.contains(.maskShift) && cmd == flags.contains(.maskCommand)
            && ctrl == flags.contains(.maskControl) && option == flags.contains(.maskAlternate)
    }
}
/// The three Ghost Text keys. Roles keep the wire names: `tab` accepts a word, `shiftTab` accepts all,
/// `escape` dismisses. A nil binding is a role that is off: its key is never swallowed.
public struct GhostKeyBindings: Equatable, Sendable {
    public var acceptWord: KeyBinding?
    public var acceptAll: KeyBinding?
    public var dismiss: KeyBinding?
    public init(acceptWord: KeyBinding? = nil, acceptAll: KeyBinding? = nil, dismiss: KeyBinding? = nil) {
        self.acceptWord = acceptWord
        self.acceptAll = acceptAll
        self.dismiss = dismiss
    }
    /// Tab, Shift+Tab, Esc: what the helper uses until the core says otherwise.
    public static let defaults = GhostKeyBindings(
        acceptWord: KeyBinding(keyCode: KeyDecision.tabKeyCode),
        acceptAll: KeyBinding(keyCode: KeyDecision.tabKeyCode, shift: true),
        dismiss: KeyBinding(keyCode: KeyDecision.escapeKeyCode))
    public init(acceptWord: Hotkey?, acceptAll: Hotkey?, dismiss: Hotkey?) {
        self.init(acceptWord: acceptWord.flatMap(KeyBinding.init), acceptAll: acceptAll.flatMap(KeyBinding.init),
                  dismiss: dismiss.flatMap(KeyBinding.init))
    }
    /// The role whose key this is, exactly. No allocation: it runs inside the event tap callback.
    func role(keyCode: Int64, flags: CGEventFlags) -> Key? {
        if let b = acceptWord, b.matches(keyCode: keyCode, flags: flags) { return .tab }
        if let b = acceptAll, b.matches(keyCode: keyCode, flags: flags) { return .shiftTab }
        if let b = dismiss, b.matches(keyCode: keyCode, flags: flags) { return .escape }
        return nil
    }
    func usesKeyCode(_ keyCode: Int64) -> Bool {
        acceptWord?.keyCode == keyCode || acceptAll?.keyCode == keyCode || dismiss?.keyCode == keyCode
    }
    /// The binding to re-post for a role; the default when the role is off.
    public func binding(for key: Key) -> KeyBinding {
        switch key {
        case .tab: return acceptWord ?? Self.defaults.acceptWord ?? KeyBinding(keyCode: KeyDecision.tabKeyCode)
        case .shiftTab: return acceptAll ?? Self.defaults.acceptAll ?? KeyBinding(keyCode: KeyDecision.tabKeyCode, shift: true)
        case .escape: return dismiss ?? Self.defaults.dismiss ?? KeyBinding(keyCode: KeyDecision.escapeKeyCode)
        }
    }
}
/// Which keys the helper may swallow, and when (GT-10 to GT-13, SA-4). Pure, so it is unit-testable.
public enum KeyDecision: Equatable, Sendable {
    case pass
    case swallow(Key)
    case menu(MenuKey)

    public static let tabKeyCode: Int64 = 48
    public static let escapeKeyCode: Int64 = 53
    public static let returnKeyCode: Int64 = 36
    public static let keypadEnterKeyCode: Int64 = 76
    public static let upKeyCode: Int64 = 126
    public static let downKeyCode: Int64 = 125

    /// Modifiers that make a key press a shortcut we must never steal (Cmd+Tab, Ctrl+Tab, Option+Esc...).
    /// Fn is included for Tab/Esc; arrow keys always carry it, so the menu check strips it first.
    static let functionKeyCodes: Set<Int64> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    static let blockingForMenu: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]

    /// - Parameters:
    ///   - keyCode: virtual key code of a key-down event.
    ///   - flags: the event's modifier flags.
    ///   - capturing: the core asked for capture (a chip is visible).
    ///   - synthetic: the event was posted by BOB itself (text insertion).
    ///   - menuOpen: the Selection Actions menu is visible; it takes precedence over Ghost capture.
    ///   - wispOpen: the Wisp's panel is open (spec floating-assistant FA-4): Esc closes it. Only Esc is taken.
    ///   - bindings: the Ghost keys. A key is swallowed only on an exact match of key code and the four
    ///     modifiers, so Cmd+Tab never triggers a Tab binding.
    public static func decide(keyCode: Int64, flags: CGEventFlags, capturing: Bool, synthetic: Bool = false,
                              menuOpen: Bool = false, wispOpen: Bool = false,
                              bindings: GhostKeyBindings = .defaults) -> KeyDecision {
        guard !synthetic else { return .pass }
        if menuOpen {
            guard flags.isDisjoint(with: blockingForMenu) else { return .pass }
            // Arrow keys carry the numeric-pad and Fn flags; only Cmd/Ctrl/Option/Shift matter here.
            guard !flags.contains(.maskShift) else { return .pass }
            switch keyCode {
            case upKeyCode: return .menu(.up)
            case downKeyCode: return .menu(.down)
            case returnKeyCode, keypadEnterKeyCode: return .menu(.enter)
            case escapeKeyCode: return .menu(.escape)
            default: return .pass
            }
        }
        if wispOpen, keyCode == escapeKeyCode, flags.isDisjoint(with: blockingForMenu), !flags.contains(.maskShift) {
            return .menu(.escape)
        }
        guard capturing else { return .pass }
        // Function keys carry the Fn flag on a Mac keyboard; on any other key it means a different shortcut.
        if flags.contains(.maskSecondaryFn), !functionKeyCodes.contains(keyCode) { return .pass }
        if let role = bindings.role(keyCode: keyCode, flags: flags) { return .swallow(role) }
        return .pass
    }
}

/// What a key that goes to the app does to the text, for the core while a chip is shown (code review GT-01).
/// Pure, so it is unit-testable. `nil`: nothing to report (a dead key, a function key); the next
/// Accessibility report tells.
public enum EditDecision {
    static let backspaceKeyCode: Int64 = 51
    /// Keys that move the caret or change text in ways the core cannot predict: arrows, Home, End, Page
    /// Up/Down, Forward Delete, Return, Enter, Tab and Esc when they are not swallowed.
    static let otherKeyCodes: Set<Int64> = [123, 124, 125, 126, 115, 119, 116, 121, 117, 36, 76, 48, 53]

    public static func classify(keyCode: Int64, flags: CGEventFlags, text: String,
                                bindings: GhostKeyBindings = .defaults) -> (EditKind, String?)? {
        if !flags.isDisjoint(with: [.maskCommand, .maskControl]) { return (.other, nil) }
        if keyCode == backspaceKeyCode { return flags.contains(.maskAlternate) ? (.other, nil) : (.backspace, nil) }
        if otherKeyCodes.contains(keyCode) || bindings.usesKeyCode(keyCode) { return (.other, nil) }
        guard !text.isEmpty else { return nil }
        // Function keys report characters in the private use area; control characters are not text.
        if text.unicodeScalars.contains(where: { (0xF700...0xF8FF).contains($0.value) }) { return nil }
        if text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { return (.other, nil) }
        return (.type, text)
    }
}

/// Marker stored in `eventSourceUserData` of every event BOB posts, so the tap never captures them.
public let bobSyntheticEventMarker: Int64 = 0x0B0B_0B0B

/// An active `CGEventTap` on key-down events. macOS holds every keystroke until the tap answers, so the tap
/// runs on its own thread: Accessibility reads, drawing and model loading on the main thread can never delay
/// typing (measured: a 1.5 s main-thread stall made macOS disable a main-thread tap and drop half the keys).
/// The callback only reads atomic flags and returns. Requires Accessibility permission.
public final class KeyTap: @unchecked Sendable {
    private let capturing = OSAllocatedUnfairLock(initialState: false)
    /// The user's own keys that went to apps, and that count when a key was last swallowed.
    private let passed = OSAllocatedUnfairLock(initialState: (total: UInt64(0), atSwallow: UInt64(0)))
    private let menuOpen = OSAllocatedUnfairLock(initialState: false)
    private let wispOpen = OSAllocatedUnfairLock(initialState: false)
    /// The Ghost keys. Read in the callback under the same kind of lock as the flags: a copy of three small
    /// optional structs, no allocation.
    private let bindings = OSAllocatedUnfairLock(initialState: GhostKeyBindings.defaults)
    /// Called on the main run loop for every swallowed menu key.
    public var onMenuKey: ((MenuKey) -> Void)?

    /// The Wisp's panel is open: Esc closes it (and is swallowed).
    public var isWispOpen: Bool {
        get { wispOpen.withLock { $0 } }
        set { wispOpen.withLock { $0 = newValue } }
    }
    public var isMenuOpen: Bool {
        get { menuOpen.withLock { $0 } }
        set { menuOpen.withLock { $0 = newValue } }
    }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var tapThread: Thread?
    private var tapLoop: CFRunLoop?
    /// Called on the main run loop for every swallowed key.
    public var onKey: ((Key) -> Void)?
    /// Called on the main run loop for every key that goes to the app while capturing (code review GT-01).
    public var onEdit: ((EditKind, String?) -> Void)?

    public init() {}

    public var isCapturing: Bool {
        get { capturing.withLock { $0 } }
        set { capturing.withLock { $0 = newValue } }
    }

    /// Replace the Ghost keys (main thread).
    public func setBindings(_ new: GhostKeyBindings) { bindings.withLock { $0 = new } }
    public var currentBindings: GhostKeyBindings { bindings.withLock { $0 } }
    public var isInstalled: Bool { tap != nil }
    /// How many of the user's own keys have gone to apps (code review GT-09: a typo fix waits for none).
    public var passedKeys: UInt64 { passed.withLock { $0.total } }
    /// `passedKeys` when the last key was swallowed, taken in the tap itself (no main-thread delay).
    public var passedKeysAtLastSwallow: UInt64 { passed.withLock { $0.atSwallow } }

    /// Install the tap. Returns false when the system refuses (no Accessibility permission).
    @discardableResult
    public func install() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: keyTapCallback, userInfo: refcon
        ) else { return false }
        guard let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return false }
        tap = port
        source = src
        let started = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            guard let self else { started.signal(); return }
            self.tapLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            started.signal()
            CFRunLoopRun()
        }
        thread.name = "dev.bob.keytap"
        thread.qualityOfService = .userInteractive
        thread.start()
        tapThread = thread
        started.wait()
        return true
    }

    public func uninstall() {
        if let port = tap { CGEvent.tapEnable(tap: port, enable: false) }
        if let loop = tapLoop {
            if let src = source { CFRunLoopRemoveSource(loop, src, .commonModes) }
            CFRunLoopStop(loop)
        }
        tap = nil
        source = nil
        tapLoop = nil
        tapThread = nil
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS disables slow or interrupted taps; turn it back on (macos-native steering).
            let reason = type == .tapDisabledByTimeout ? "timeout" : "user input"
            FileHandle.standardError.write(Data("bob-native: key tap was disabled by macOS (\(reason)); re-enabled\n".utf8))
            if let port = tap { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        // How long the key waited before the tap saw it (the whole system waits for an active tap).
        let lagMs = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- event.timestamp) / 1e6
        Stall.report("key tap (key waited)", ms: lagMs, threshold: 30)
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let capturing = isCapturing
        let synthetic = event.getIntegerValueField(.eventSourceUserData) == bobSyntheticEventMarker
        let menuOpen = isMenuOpen
        let keys = bindings.withLock { $0 }
        let decision = KeyDecision.decide(keyCode: keyCode, flags: event.flags, capturing: capturing,
                                          synthetic: synthetic, menuOpen: menuOpen, wispOpen: isWispOpen,
                                          bindings: keys)
        switch decision {
        case .pass:
            if !synthetic { passed.withLock { $0.total &+= 1 } }
            // While a chip is shown, tell the core what the key does before Accessibility reports it.
            if capturing, !synthetic, !menuOpen, let callback = onEdit,
               let (kind, text) = EditDecision.classify(keyCode: keyCode, flags: event.flags, text: typedText(event),
                                     bindings: keys) {
                DispatchQueue.main.async { callback(kind, text) }
            }
            return Unmanaged.passUnretained(event)
        case let .swallow(key):
            passed.withLock { $0.atSwallow = $0.total }
            let callback = onKey
            DispatchQueue.main.async { callback?(key) }
            return nil
        case let .menu(key):
            let callback = onMenuKey
            DispatchQueue.main.async { callback?(key) }
            return nil
        }
    }
}

/// The characters a key-down types (empty for keys that type nothing).
private func typedText(_ event: CGEvent) -> String {
    var length = 0
    var chars = [UniChar](repeating: 0, count: 8)
    event.keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &length, unicodeString: &chars)
    return String(utf16CodeUnits: chars, count: min(length, chars.count))
}

private func keyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                            refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<KeyTap>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
}
