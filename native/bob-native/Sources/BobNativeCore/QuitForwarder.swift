import AppKit

/// The helper's app delegate, for one decision: a request to quit (an AppleScript `quit`, which macOS may
/// deliver to the helper because its executable sits inside BOB.app; a logout) quits all of BOB, through the
/// core, instead of ending only the helper, which the core would then restart (code review SUP-04). An Apple
/// Event handler is not enough: AppKit installs its own Quit handler when it finishes launching. Every quit
/// path goes through `applicationShouldTerminate`. The answer is "later", not "cancel": a cancel would make
/// AppleScript report "User canceled" and a logout show that BOB cancelled it. Main thread only.
final class QuitForwarder: NSObject, NSApplicationDelegate {
    /// If the core has not quit BOB by then, the helper agrees to end by itself (a logout never waits on it).
    static let fallback: TimeInterval = 5
    private let onQuit: () -> Void

    init(onQuit: @escaping () -> Void) {
        self.onQuit = onQuit
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        FileHandle.standardError.write(Data("bob-native: quit requested; asking the core to quit BOB\n".utf8))
        onQuit()
        // The core quits BOB; this helper exits when the core closes the socket.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fallback) {
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
