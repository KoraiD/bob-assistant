import AppKit

/// Handles the Quit Apple Event (`kAEQuitApplication`) in place of AppKit's default, which would end only
/// this helper (code review SUP-04). Main thread only.
final class QuitForwarder: NSObject {
    private var onQuit: (() -> Void)?

    func install(onQuit: @escaping () -> Void) {
        self.onQuit = onQuit
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleQuit(_:withReply:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication))
    }

    @objc private func handleQuit(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        FileHandle.standardError.write(Data("bob-native: quit requested; asking the core to quit BOB\n".utf8))
        onQuit?()
    }
}
