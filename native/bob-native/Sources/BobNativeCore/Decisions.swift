import Foundation

/// What the helper sends to the core for one Accessibility snapshot, decided from facts only (code review
/// TEST-06: these privacy rules used to sit inside the untested runtime class). A password field gets a
/// focus note and an empty text state, nothing else; a field that is not editable gets only the focus note.
public struct SnapshotPlan: Equatable, Sendable {
    public var sendFocus: Bool
    public var sendTextState: Bool
    /// Spell check the word before the caret.
    public var checkTypo: Bool
    /// Window title and text after the caret for the personal context.
    public var sendContext: Bool
    /// Offer the snapshot to the screen-context capture.
    public var offerScreenCapture: Bool

    public static func make(reason: FocusObserver.Reason, editable: Bool, secure: Bool, selectionLen: Int?) -> SnapshotPlan {
        let focus = reason == .appActivated || reason == .focusChanged
        guard editable else {
            return SnapshotPlan(sendFocus: focus, sendTextState: false, checkTypo: false, sendContext: false,
                                offerScreenCapture: false)
        }
        guard !secure else {
            return SnapshotPlan(sendFocus: focus, sendTextState: true, checkTypo: false, sendContext: false,
                                offerScreenCapture: false)
        }
        return SnapshotPlan(sendFocus: focus, sendTextState: true, checkTypo: (selectionLen ?? 0) == 0,
                            sendContext: true, offerScreenCapture: true)
    }
}

/// Whether a typo fix may delete and retype (code review GT-09): never in a password field, and only while the
/// text before the caret still ends with the word the fix was made for (no-break spaces count as spaces).
public enum TypoFix {
    public static func applies(secure: Bool, beforeCaret: String?, expected: String) -> Bool {
        guard !secure, !expected.isEmpty else { return false }
        return (beforeCaret ?? "").replacingOccurrences(of: "\u{a0}", with: " ").hasSuffix(expected)
    }
}

/// The text a voice edit works on: the selection, but never from a password field and never empty. Cut to one
/// character over the limit so the core can refuse it.
public enum VoiceEdit {
    public static func selection(secure: Bool, selected: String?, maxChars: Int = SelectionIO.maxChars) -> String? {
        guard !secure, let selected, !selected.isEmpty else { return nil }
        return String(selected.prefix(maxChars + 1))
    }
}
