import AppKit
import SwiftUI

/// What the Wisp's panel shows and does (FA-4). No AppKit in here, so the rules are unit-tested: state comes in
/// from the core (`set_wisp`), user actions go out as `wisp_action` messages, and the core answers with the new
/// state, so the panel and the Settings cards can never disagree.
public final class WispMenuModel: ObservableObject {
    @Published public var switches = WispSwitches()
    @Published public var voiceFunction = "dictate"
    /// Shown in the footer ("⌃⌥Space closes this panel"); empty when the shortcut is off.
    @Published public var shortcutHint = ""
    /// (kind, value) of a `wisp_action`.
    public var send: (String, String?) -> Void = { _, _ in }
    /// Called after actions that make the panel's job done (opening a main window panel).
    public var close: () -> Void = {}

    public init() {}

    public struct VoiceChoice: Equatable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String
    }

    /// Phase 1 offers two functions; Ask joins with the assistant (spec phase 2).
    public static let voiceChoices: [VoiceChoice] = [
        VoiceChoice(id: "dictate", title: "Dictate", detail: "The dictation key types what you say at the cursor."),
        VoiceChoice(id: "edit_selection", title: "Edit selection",
                    detail: "The dictation key turns what you say into an instruction for the selected text."),
    ]

    public var voiceDetail: String {
        Self.voiceChoices.first { $0.id == voiceFunction }?.detail ?? ""
    }

    public static let features: [(id: String, title: String)] = [
        ("ghost", "Ghost Text"), ("selection", "Selection Actions"), ("dictation", "Voice Dictation"),
    ]

    public func isOn(_ feature: String) -> Bool {
        switch feature {
        case "ghost": return switches.ghost
        case "selection": return switches.selection
        case "dictation": return switches.dictation
        default: return false
        }
    }

    public func toggle(_ feature: String) { send("toggle_feature", feature) }
    public func chooseVoice(_ id: String) {
        guard Self.voiceChoices.contains(where: { $0.id == id }), id != voiceFunction else { return }
        voiceFunction = id // shown at once; the core confirms with the next set_wisp
        send("voice_function", id)
    }
    /// The close button: the Wisp goes away at once (the core turns the setting off).
    public func turnOff() {
        send("turn_off", nil)
        close()
    }
    public func pause(_ how: String) { send("pause", how) }
    public func resume() { send("pause", "resume") }
    public func open(_ panel: String) {
        send("open_panel", panel)
        close()
    }

    /// The main window panels the panel links to.
    public static let links: [(id: String, title: String)] = [
        ("ghost", "Ghost Text"), ("selection", "Selection Actions"), ("dictation", "Voice Dictation"),
        ("brains", "Brains"), ("personalize", "Personalize"), ("settings", "Settings"),
    ]
}

/// The panel's content (SwiftUI, hosted in `WispMenuPanel`).
struct WispMenuView: View {
    @ObservedObject var model: WispMenuModel

    private let ink = Color(nsColor: Palette.ectoplasm)
    private let bg = Color(nsColor: Palette.midnight)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("👻").font(.system(size: 20))
                Text("BOB").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button { model.close() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("When I press the dictation key").font(.system(size: 11)).foregroundStyle(.secondary)
                Picker("", selection: Binding(get: { model.voiceFunction }, set: { model.chooseVoice($0) })) {
                    ForEach(WispMenuModel.voiceChoices) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(model.voiceDetail).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider().opacity(0.4)
            VStack(spacing: 6) {
                ForEach(WispMenuModel.features, id: \.id) { feature in
                    Toggle(isOn: Binding(get: { model.isOn(feature.id) }, set: { _ in model.toggle(feature.id) })) {
                        Text(feature.title).font(.system(size: 13))
                    }
                    .toggleStyle(.switch)
                    .tint(ink)
                }
            }
            HStack {
                Text(model.switches.paused ? "BOB is paused" : "Pause BOB").font(.system(size: 13))
                Spacer()
                if model.switches.paused {
                    Button("Resume") { model.resume() }
                } else {
                    Menu("Pause") {
                        Button("For 1 hour") { model.pause("hour") }
                        Button("Until tomorrow") { model.pause("tomorrow") }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            Divider().opacity(0.4)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                ForEach(WispMenuModel.links, id: \.id) { link in
                    Button(link.title) { model.open(link.id) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(ink)
                }
            }
            HStack {
                if !model.shortcutHint.isEmpty {
                    Text(model.shortcutHint).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Turn off the Wisp") { model.turnOff() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: WispMenuPanel.size.width)
        .background(RoundedRectangle(cornerRadius: 14).fill(bg.opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(ink.opacity(0.35), lineWidth: 1))
        .preferredColorScheme(.dark)
    }
}

/// The hosting view accepts the first click, so a button works without first activating the window.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The Wisp's panel (FA-4): a non-activating panel next to the ghost. In phase 1 it holds only buttons, so it
/// never becomes the key window and the app you are typing in keeps the keyboard. Esc is handled by the key tap.
public final class WispMenuPanel: NSPanel {
    public static let size = CGSize(width: 300, height: 380)
    public let model = WispMenuModel()
    private var outsideClick: Any?
    public var onClose: (() -> Void)?

    public init() {
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = FirstMouseHostingView(rootView: WispMenuView(model: model))
        host.frame = NSRect(origin: .zero, size: Self.size)
        contentView = host
        model.close = { [weak self] in self?.dismiss() }
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public var isOpen: Bool { isVisible }

    /// Open next to the ghost, toward the middle of its display.
    public func open(near ghost: CGRect) {
        let displays = DisplayIdentity.current()
        let frame = WispLayout.display(for: ghost, in: displays)?.frame ?? ghost.insetBy(dx: -400, dy: -400)
        let fit = contentView?.fittingSize ?? Self.size
        let size = CGSize(width: Self.size.width, height: min(max(fit.height, 200), frame.height - 40))
        let origin = WispLayout.panelOrigin(ghost: ghost, panelSize: size, in: frame)
        setFrame(NSRect(origin: origin, size: size), display: true)
        orderFrontRegardless()
        // A click in another app closes the panel. Clicks in BOB's own windows do not reach this monitor.
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async { self?.dismiss() }
        }
    }

    public func dismiss() {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
        guard isVisible else { return }
        orderOut(nil)
        onClose?()
    }
}
