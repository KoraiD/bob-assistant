import AppKit
import SwiftUI
import Testing
@testable import BobNativeCore

/// Draws the Wisp's panel in its main states to PNG files, for looking at. Runs only when `BOB_SNAPSHOT_DIR` is
/// set (`BOB_SNAPSHOT_DIR=/tmp/snap swift test --filter WispSnapshot`); in a normal run it checks nothing.
@MainActor
@Suite("Wisp panel snapshots")
struct WispSnapshotTests {
    private func render(_ model: WispMenuModel, name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["BOB_SNAPSHOT_DIR"] else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let host = NSHostingView(rootView: WispMenuView(model: model))
        let size = WispMenuPanel.size
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = NSAppearance(named: .darkAqua)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = rep.representation(using: .png, properties: [:])
        try png?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func model() -> WispMenuModel {
        let m = WispMenuModel()
        m.assistant = WispAssistant(ready: true, brain: "BOB built-in (local)", cloud: false, screen: true, tools: true)
        m.target = AssistantTarget(app: "com.apple.mail", pid: 42, windowTitle: "Re: plan", selection: "Please send the report.")
        m.shortcutHint = "⌃⌥Space opens and closes this panel"
        m.visible = true
        return m
    }

    @Test func theMainStates() throws {
        let ask = model()
        try render(ask, name: "1-ask-empty")
        ask.question = "Summarize this"
        ask.ask()
        ask.showAnswer(id: 1, state: .done, text: "The sender asks for the report by Friday.")
        try render(ask, name: "2-ask-answer")

        let tasks = model()
        tasks.tab = .tasks
        try render(tasks, name: "3-tasks-empty")
        tasks.taskKind = .watch
        tasks.taskText = "tell me when the build is done"
        try render(tasks, name: "4-tasks-watch-draft")
        tasks.startTask()
        tasks.askConfirm(id: 500_000, call: 0, title: "Watch this window?",
                         detail: "BOB will read the text of this window on this Mac about every 15 seconds and ask BOB built-in (local) only when the text changed, until: tell me when the build is done. It stops after 30 minutes or when you press Stop.",
                         warning: nil)
        try render(tasks, name: "5-tasks-confirm")
        tasks.answerConfirm(id: 500_000, allow: true)
        tasks.showAnswer(id: 500_000, state: .streaming, text: "Watching. Looked 12 times, asked the brain 2 times. ")
        try render(tasks, name: "6-tasks-watching")
        tasks.showAnswer(id: 500_000, state: .done, text: "Found it: The build finished.")
        tasks.taskKind = .task
        tasks.taskText = "list my open windows and copy the list"
        tasks.startTask()
        tasks.addStep(id: 500_001, "Listing the open windows")
        tasks.addStep(id: 500_001, "Copying text to the clipboard")
        try render(tasks, name: "7-tasks-two")

        let noTools = model()
        noTools.assistant = WispAssistant(ready: true, brain: "BOB built-in (local)", cloud: false, screen: true, tools: false)
        noTools.tab = .tasks
        noTools.taskText = "do something"
        try render(noTools, name: "8-tasks-no-tools")

        let controls = model()
        controls.tab = .controls
        try render(controls, name: "9-controls")
    }
}
