import AppKit
import Combine
import SwiftUI

/// What the Wisp's panel shows and does (FA-4, FA-11). No AppKit in here, so the rules are unit-tested: state
/// comes in from the core (`set_wisp`, `assistant_answer`), user actions go out as `wisp_action` and `assistant_*`
/// messages, and the core answers with the new state, so the panel and the Settings cards never disagree.
public final class WispMenuModel: ObservableObject {
    @Published public var switches = WispSwitches()
    @Published public var voiceFunction = "dictate"
    /// Shown in the footer ("⌃⌥Space closes this panel"); empty when the shortcut is off.
    @Published public var shortcutHint = ""
    @Published public var assistant = WispAssistant()
    /// What was in front of the user when the panel opened.
    @Published public var target = AssistantTarget()
    @Published public var chips = AssistantChips()
    @Published public var question = ""
    /// The input field has the keyboard (the panel is the key window).
    @Published public var typing = false
    @Published public var answer: Answer?
    /// (kind, value) of a `wisp_action`.
    public var send: (String, String?) -> Void = { _, _ in }
    /// (id, kind) of an `assistant_action`: "stop", "insert" or "copy".
    public var sendAssistant: (Int, String) -> Void = { _, _ in }
    /// A question to send: id, text, chips, target. The runtime captures screen text when asked to, then sends it.
    public var onAsk: (Int, String, AssistantChips, AssistantTarget) -> Void = { _, _, _, _ in }
    /// Make the panel the key window so the input field can type.
    public var beginTyping: () -> Void = {}
    /// Called after actions that make the panel's job done (opening a main window panel).
    public var close: () -> Void = {}
    private var nextId = 1

    public init() {}

    public struct Answer: Equatable {
        public var id: Int
        public var state: AssistantState
        public var text: String
    }

    public struct VoiceChoice: Equatable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String
    }

    /// The voice functions: Ask joins Dictate and Edit selection (spec phase 2).
    public static let voiceChoices: [VoiceChoice] = [
        VoiceChoice(id: "dictate", title: "Dictate", detail: "The dictation key types what you say at the cursor."),
        VoiceChoice(id: "edit_selection", title: "Edit selection",
                    detail: "The dictation key turns what you say into an instruction for the selected text."),
        VoiceChoice(id: "ask", title: "Ask BOB",
                    detail: "The dictation key asks BOB what you say. The answer appears in this panel."),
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

    // MARK: asking

    public var busy: Bool { answer.map { $0.state == .thinking || $0.state == .streaming } ?? false }
    public var canAsk: Bool { assistant.ready && !busy && AssistantContextBuilder.question(question) != nil }

    /// Send the typed question with the chips that are on.
    public func ask() {
        guard canAsk, let text = AssistantContextBuilder.question(question) else { return }
        let id = nextId
        nextId += 1
        answer = Answer(id: id, state: .thinking, text: "")
        question = ""
        onAsk(id, text, chips, target)
    }

    /// A spoken question (from the core): shown as thinking; the runtime sends it with the default chips.
    public func beginSpoken(id: Int) {
        answer = Answer(id: id, state: .thinking, text: "")
    }

    /// An answer update from the core. An older answer never replaces a newer one.
    public func showAnswer(id: Int, state: AssistantState, text: String) {
        if let current = answer, id < current.id { return }
        answer = Answer(id: id, state: state, text: text)
    }

    public func stop() { if let a = answer, busy { sendAssistant(a.id, "stop") } }
    public func insertAnswer() {
        if let a = answer, a.state == .done, !a.text.isEmpty { sendAssistant(a.id, "insert") }
    }
    public func copyAnswer() {
        if let a = answer, a.state == .done, !a.text.isEmpty { sendAssistant(a.id, "copy") }
    }

    public func toggleChip(_ name: String) {
        switch name {
        case "selection": chips.selection.toggle()
        case "field": chips.field.toggle()
        case "window": chips.window.toggle()
        case "screen":
            guard assistant.screen else { return }
            // Off, then this window, then every screen, then off again.
            switch chips.screen {
            case nil: chips.screen = "active_window"
            case "active_window": chips.screen = "all_screens"
            default: chips.screen = nil
            }
        default: break
        }
    }

    /// The chips for the row, with what each holds. A chip with nothing behind it is shown as unavailable.
    public struct ChipView: Equatable, Identifiable {
        public var id: String
        public var label: String
        public var on: Bool
        public var available: Bool
    }

    public var chipViews: [ChipView] {
        let screenLabel: String
        switch chips.screen {
        case "active_window": screenLabel = "Screen text · this window"
        case "all_screens": screenLabel = "Screen text · all screens"
        default: screenLabel = "Screen text"
        }
        return [
            ChipView(id: "selection", label: AssistantContextBuilder.chipLabel("Selection", text: target.selection),
                     on: chips.selection && target.selection != nil, available: target.selection != nil),
            ChipView(id: "field", label: AssistantContextBuilder.chipLabel("Field text", text: target.field),
                     on: chips.field && target.field != nil, available: target.field != nil),
            ChipView(id: "window", label: "Window title", on: chips.window && target.windowTitle != nil,
                     available: target.windowTitle != nil),
            ChipView(id: "screen", label: screenLabel, on: chips.screen != nil, available: assistant.screen),
        ]
    }
}

/// The panel's content (SwiftUI, hosted in `WispMenuPanel`).
struct WispMenuView: View {
    @ObservedObject var model: WispMenuModel
    @FocusState private var inputFocused: Bool

    private let ink = Color(nsColor: Palette.ectoplasm)
    private let bg = Color(nsColor: Palette.midnight)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            askSection
            Divider().opacity(0.4)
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
        .onChange(of: model.typing) { _, typing in inputFocused = typing }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("👻").font(.system(size: 20))
            Text("BOB").font(.system(size: 15, weight: .semibold))
            Spacer()
            Button { model.close() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
        }
    }

    @ViewBuilder private var askSection: some View {
        if !model.assistant.ready {
            Text("To ask BOB questions, pick a brain for Selection Actions in Brains.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(model.chipViews) { chip in
                        Button { model.toggleChip(chip.id) } label: {
                            Text(chip.label)
                                .font(.system(size: 10))
                                .lineLimit(1)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Capsule().fill(chip.on ? ink.opacity(0.22) : Color.white.opacity(0.06)))
                                .overlay(Capsule().stroke(chip.on ? ink : Color.white.opacity(0.15), lineWidth: 1))
                                .opacity(chip.available ? 1 : 0.4)
                        }
                        .buttonStyle(.plain)
                        .disabled(!chip.available)
                        .accessibilityLabel(chip.label)
                        .accessibilityValue(chip.on ? "attached" : "not attached")
                    }
                }
                if !model.assistant.screen {
                    Text("Screen text is off for this brain (Brains > Let the assistant read text on my screen).")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    if model.typing {
                        TextField("Ask BOB…", text: $model.question)
                            .textFieldStyle(.roundedBorder)
                            .focused($inputFocused)
                            .onSubmit { model.ask() }
                    } else {
                        Button { model.beginTyping() } label: {
                            Text(model.question.isEmpty ? "Ask BOB…" : model.question)
                                .font(.system(size: 13)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8).padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                    }
                    Button("Ask") { model.ask() }.disabled(!model.canAsk)
                }
                if let answer = model.answer { answerView(answer) }
                if model.assistant.cloud {
                    Text("Questions go to \(model.assistant.brain), which is not on this Mac.")
                        .font(.system(size: 10)).foregroundStyle(Color(nsColor: Palette.pumpkin))
                } else if !model.assistant.brain.isEmpty {
                    Text("Answers come from \(model.assistant.brain), on this Mac.")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func answerView(_ answer: WispMenuModel.Answer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if answer.state == .thinking && answer.text.isEmpty {
                Text("Thinking…").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    Text(answer.text)
                        .font(.system(size: 12))
                        .foregroundStyle(answer.state == .error ? Color(nsColor: Palette.pumpkin) : Color.white)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 200)
            }
            HStack(spacing: 8) {
                if model.busy {
                    Button("Stop") { model.stop() }
                } else if answer.state == .done {
                    Button("Insert") { model.insertAnswer() }
                    Button("Copy") { model.copyAnswer() }
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
    }
}

/// The hosting view accepts the first click, so a button works without first activating the window.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The Wisp's panel (FA-4): a non-activating panel next to the ghost. It becomes the key window only while the
/// user types a question (so the app they were in keeps the keyboard the rest of the time). Esc is handled by
/// the key tap.
public final class WispMenuPanel: NSPanel {
    public static let size = CGSize(width: 330, height: 420)
    public let model = WispMenuModel()
    private var outsideClick: Any?
    private var allowKey = false
    private var observer: Any?
    private var anchor: CGRect = .zero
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
        model.beginTyping = { [weak self] in self?.startTyping() }
        // The answer grows while it streams: keep the panel as tall as its content.
        observer = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refit() }
        }
    }

    public override var canBecomeKey: Bool { allowKey }
    public override var canBecomeMain: Bool { false }

    public var isOpen: Bool { isVisible }

    /// Open next to the ghost, toward the middle of its display.
    public func open(near ghost: CGRect) {
        anchor = ghost
        model.typing = false
        refit()
        orderFrontRegardless()
        // A click in another app closes the panel. Clicks in BOB's own windows do not reach this monitor.
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async { self?.dismiss() }
        }
    }

    /// Fit the height to the content and keep the panel on the display, next to the ghost.
    private func refit() {
        guard anchor != .zero else { return }
        let displays = DisplayIdentity.current()
        let frame = WispLayout.display(for: anchor, in: displays)?.frame ?? anchor.insetBy(dx: -400, dy: -400)
        let fit = contentView?.fittingSize ?? Self.size
        let size = CGSize(width: Self.size.width, height: min(max(fit.height, 160), frame.height - 40))
        let origin = WispLayout.panelOrigin(ghost: anchor, panelSize: size, in: frame)
        if self.frame.size != size || self.frame.origin != origin {
            setFrame(NSRect(origin: origin, size: size), display: true)
        }
    }

    /// The user clicked the question field: the panel takes the keyboard (the app behind stays active).
    private func startTyping() {
        allowKey = true
        makeKey()
        model.typing = true
    }

    public func dismiss() {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
        allowKey = false
        model.typing = false
        guard isVisible else { return }
        resignKey()
        orderOut(nil)
        onClose?()
    }
}
