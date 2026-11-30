import Foundation

/// A shortcut as the Mac shows it ("⌃⌥Space"). Pure, so it is unit-tested.
public enum HotkeyLabel {
    private static let names: [Int: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K", 37: "L", 46: "M",
        45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0",
        49: "Space", 36: "Return", 48: "Tab", 53: "Esc", 51: "Delete", 126: "↑", 125: "↓", 123: "←", 124: "→",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12",
    ]

    public static func text(for hotkey: Hotkey) -> String {
        let mods = Set(hotkey.modifiers.map { $0.lowercased() })
        var out = ""
        if mods.contains("control") || mods.contains("ctrl") { out += "⌃" }
        if mods.contains("option") || mods.contains("alt") { out += "⌥" }
        if mods.contains("shift") { out += "⇧" }
        if mods.contains("cmd") || mods.contains("command") { out += "⌘" }
        return out + (names[hotkey.keyCode] ?? "Key \(hotkey.keyCode)")
    }

    /// The footer of the Wisp's panel; empty when the shortcut is off.
    public static func hint(for hotkey: Hotkey?) -> String {
        guard let hotkey else { return "" }
        return "\(text(for: hotkey)) opens and closes this panel. Esc closes it."
    }
}
