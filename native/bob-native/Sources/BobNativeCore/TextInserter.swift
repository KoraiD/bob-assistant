import CoreGraphics
import Foundation

/// Types text at the caret of the focused app with synthetic Unicode key events (GT-14). This works in
/// nearly every app and leaves the clipboard untouched.
public enum TextInserter {
    /// `CGEventKeyboardSetUnicodeString` handles short strings only; 16 UTF-16 units per event is safe.
    public static let maxUnitsPerEvent = 16

    /// Split `text` into chunks of at most `limit` UTF-16 units without splitting a character
    /// (surrogate pairs, emoji, combining sequences stay whole).
    public static func chunks(_ text: String, limit: Int = maxUnitsPerEvent) -> [[UniChar]] {
        var out: [[UniChar]] = []
        var current: [UniChar] = []
        for ch in text {
            let units = Array(String(ch).utf16)
            if !current.isEmpty, current.count + units.count > limit {
                out.append(current)
                current = []
            }
            current.append(contentsOf: units)
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Press Delete `count` times (marked as BOB's own), to remove characters before the caret.
    public static func deleteBackward(_ count: Int) {
        guard count > 0, let source = CGEventSource(stateID: .hidSystemState) else { return }
        source.userData = bobSyntheticEventMarker
        for _ in 0..<count {
            for keyDown in [true, false] {
                guard let ev = CGEvent(keyboardEventSource: source, virtualKey: 51, keyDown: keyDown) else { continue }
                ev.flags = []
                ev.setIntegerValueField(.eventSourceUserData, value: bobSyntheticEventMarker)
                ev.post(tap: .cghidEventTap)
            }
        }
    }

    /// Give a swallowed key back to the app (code review GT-17), marked as BOB's own so the tap lets it pass.
    /// Posts the key bound to that role (protocol v6); the default key when the role has none.
    public static func post(_ key: Key, bindings: GhostKeyBindings = .defaults) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        source.userData = bobSyntheticEventMarker
        let binding = bindings.binding(for: key)
        let code = CGKeyCode(binding.keyCode)
        for keyDown in [true, false] {
            guard let ev = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: keyDown) else { continue }
            ev.flags = binding.cgFlags
            ev.setIntegerValueField(.eventSourceUserData, value: bobSyntheticEventMarker)
            ev.post(tap: .cghidEventTap)
        }
    }

    /// Post the text as keyboard events marked as BOB's own (so the key tap never captures them).
    public static func insert(_ text: String) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        source.userData = bobSyntheticEventMarker
        for chunk in chunks(text) {
            for keyDown in [true, false] {
                guard let ev = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown) else { continue }
                // No modifiers may leak into the typed text (e.g. a still-held Shift from Shift+Tab).
                ev.flags = []
                chunk.withUnsafeBufferPointer { buf in
                    ev.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
                }
                ev.setIntegerValueField(.eventSourceUserData, value: bobSyntheticEventMarker)
                ev.post(tap: .cghidEventTap)
            }
        }
    }
}
