import AppKit

/// The helper's app delegate, for one decision: a request to quit (an AppleScript `quit`, which macOS may
/// deliver to the helper because its executable sits inside BOB.app; a logout) quits all of BOB, through the
/// core, instead of ending only the helper, which the core would then restart (code review SUP-04). An Apple
/// Event handler is not enough: AppKit installs its own Quit handler when it finishes launching. Every quit
/// path goes through `applicationShouldTerminate`. The helper itself always ends with `exit`, never
/// `terminate`, so cancelling here never blocks it. Main thread only.
final class QuitForwarder: NSObject, NSApplicationDelegate {
    private let onQuit: () -> Void

    init(onQuit: @escaping () -> Void) {
        self.onQuit = onQuit
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        FileHandle.standardError.write(Data("bob-native: quit requested; asking the core to quit BOB\n".utf8))
        onQuit()
        // The core quits BOB; this helper exits when the core closes the socket.
        return .terminateCancel
    }
}
