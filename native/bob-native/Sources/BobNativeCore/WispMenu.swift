import AppKit
import Combine
import SwiftUI

/// What the Wisp's panel shows and does (FA-4, FA-11). No AppKit in here, so the rules are unit-tested: state
/// comes in from the core (`set_wisp`, `assistant_answer`), user actions go out as `wisp_action` and `assistant_*`
/// messages, and the core answers with the new state, so the panel and the Settings page never disagree.
public final class WispMenuModel: ObservableObject {
    public enum Tab: String, CaseIterable, Identifiable {
        case ask = "Ask"
        case controls = "Controls"
        public var id: String { rawValue }
    }

    /// One question and what became of it. The last few stay in the panel, so a long answer is still there
    /// after the panel was closed and opened again.
    public struct Turn: Equatable, Identifiable {
        public var id: Int
        public var question: String
        public var state: AssistantState
        public var text: String
        public var startedAt: Date
        public var spoken: Bool
        public var isBusy: Bool { state == .thinking || state == .streaming }
    }

    public static let maxTurns = 6
    /// A question that gets no word back in this long is given up on (the core normally answers within seconds).
    public static let stallLimit: TimeInterval = 45

    @Published public var tab: Tab = .ask
    @Published public var switches = WispSwitches()
    @Published public var voiceFunction = "dictate"
    /// Shown in the footer ("⌃⌥Space opens and closes this panel"); empty when the shortcut is off.
    @Published public var shortcutHint = ""
    @Published public var assistant = WispAssistant()
    /// What was in front of the user when the panel opened.
    @Published public var target = AssistantTarget()
    @Published public var chips = AssistantChips()
    @Published public var question = ""
    /// The input field has the keyboard (the panel is the key window).
    @Published public var typing = false
    @Published public var turns: [Turn] = []
    /// An answer arrived while the panel was closed: the ghost says so until the panel is opened.
    @Published public var unseen = false
    /// The panel is on screen.
    public var visible = false {
        didSet { if visible { unseen = false } }
    }
    /// (kind, value) of a `wisp_action`.
    public var send: (String, String?) -> Void = { _, _ in }
    /// (id, kind) of an `assistant_action`: "stop", "insert" or "copy".
    public var sendAssistant: (Int, String) -> Void = { _, _ in }
    /// A question to send: id, text, chips, target. The runtime captures screen text when asked to, then sends it.
    public var onAsk: (Int, String, AssistantChips, AssistantTarget) -> Void = { _, _, _, _ in }
    /// Make the panel the key window so the input field can type.
    public var beginTyping: () -> Void = {}
    /// Close the panel.
    public var close: () -> Void = {}
    public var now: () -> Date = { Date() }
    private var nextId = 1

    public init() {}

    public struct VoiceChoice: Equatable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String
    }

    /// What the dictation key can do while the Wisp is on.
    public static let voiceChoices: [VoiceChoice] = [
        VoiceChoice(id: "dictate", title: "Dictate", detail: "Types what you say at the cursor."),
        VoiceChoice(id: "edit_selection", title: "Edit selection",
                    detail: "What you say becomes an instruction for the selected text."),
        VoiceChoice(id: "ask", title: "Ask BOB", detail: "Asks BOB what you say. The answer appears here."),
    ]

    public var voiceDetail: String {
        Self.voiceChoices.first { $0.id == voiceFunction }?.detail ?? ""
    }

    public static let features: [(id: String, title: String, symbol: String)] = [
        ("ghost", "Ghost Text", "text.cursor"), ("selection", "Selection Actions", "wand.and.stars"),
        ("dictation", "Voice Dictation", "mic"),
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
    /// Turns the Wisp off at once (the core turns the setting off and every part of BOB follows).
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

    // MARK: asking

    public var current: Turn? { turns.last }
    public var busy: Bool { current?.isBusy ?? false }
    public var canAsk: Bool { assistant.ready && !busy && AssistantContextBuilder.question(question) != nil }

    /// Starter questions for an empty chat.
    public static let suggestions = ["Summarize this", "Explain this in simple words", "Write a short reply"]

    public func useSuggestion(_ text: String) {
        question = text
        ask()
    }

    private func append(_ turn: Turn) {
        turns.append(turn)
        if turns.count > Self.maxTurns { turns.removeFirst(turns.count - Self.maxTurns) }
    }

    /// Send the typed question with the attachments that are on.
    public func ask() {
        guard canAsk, let text = AssistantContextBuilder.question(question) else { return }
        let id = nextId
        nextId += 1
        append(Turn(id: id, question: text, state: .thinking, text: "", startedAt: now(), spoken: false))
        question = ""
        onAsk(id, text, chips, target)
    }

    /// A spoken question (from the core): shown as thinking; the runtime sends it with the default attachments.
    public func beginSpoken(id: Int, text: String) {
        append(Turn(id: id, question: text, state: .thinking, text: "", startedAt: now(), spoken: true))
    }

    /// An answer update from the core. Updates for questions that are gone are ignored.
    public func showAnswer(id: Int, state: AssistantState, text: String) {
        guard let i = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[i].state = state
        turns[i].text = text
        if !visible && (state == .done || state == .error) { unseen = true }
    }

    /// Called every second while a question is open: gives up on one that gets no answer.
    public func checkStalled() {
        guard let last = turns.last, last.isBusy, last.text.isEmpty,
              now().timeIntervalSince(last.startedAt) > Self.stallLimit else { return }
        sendAssistant(last.id, "stop")
        showAnswer(id: last.id, state: .error, text: "BOB did not answer in time. Check the brain in Brains, then try again.")
    }

    public func stop(_ id: Int) {
        guard let t = turns.first(where: { $0.id == id }), t.isBusy else { return }
        sendAssistant(id, "stop")
    }
    public func insertAnswer(_ id: Int) {
        if let t = turns.first(where: { $0.id == id }), t.state == .done, !t.text.isEmpty { sendAssistant(id, "insert") }
    }
    public func copyAnswer(_ id: Int) {
        if let t = turns.first(where: { $0.id == id }), t.state == .done, !t.text.isEmpty { sendAssistant(id, "copy") }
    }
    /// Forget the chat (here and in the core).
    public func newChat() {
        if busy, let id = current?.id { sendAssistant(id, "stop") }
        turns = []
        unseen = false
        send("new_chat", nil)
    }

    // MARK: attachments

    public struct Attachment: Equatable, Identifiable {
        public var id: String
        public var label: String
        public var on: Bool
        public var available: Bool
    }

    public func toggleAttachment(_ name: String) {
        switch name {
        case "selection": chips.selection.toggle()
        case "field": chips.field.toggle()
        case "window": chips.window.toggle()
        default: break
        }
    }

    /// Screen text: off, this window, every screen. Only for a brain that may read the screen.
    public func setScreen(_ scope: String?) {
        guard assistant.screen || scope == nil else { return }
        chips.screen = scope
    }

    public var attachments: [Attachment] {
        [
            Attachment(id: "selection", label: AssistantContextBuilder.chipLabel("Selected text", text: target.selection),
                       on: chips.selection && target.selection != nil, available: target.selection != nil),
            Attachment(id: "field", label: AssistantContextBuilder.chipLabel("Text around the cursor", text: target.field),
                       on: chips.field && target.field != nil, available: target.field != nil),
            Attachment(id: "window", label: "Window title", on: chips.window && target.windowTitle != nil,
                       available: target.windowTitle != nil),
        ]
    }

    /// One line that says what the next question will include ("Includes: selected text, screen text").
    public var attachSummary: String {
        var names = attachments.filter(\.on).map { $0.label.components(separatedBy: " ·").first?.lowercased() ?? "" }
        switch chips.screen {
        case "active_window": names.append("screen text (this window)")
        case "all_screens": names.append("screen text (all screens)")
        default: break
        }
        return names.isEmpty ? "Nothing attached" : "Includes: " + names.joined(separator: ", ")
    }
}

// MARK: - view

private struct Theme {
    static let ink = Color(nsColor: Palette.ectoplasm)
    static let warn = Color(nsColor: Palette.pumpkin)
    static let bg = Color(nsColor: Palette.midnight)
    static let card = Color.white.opacity(0.06)
}

/// The panel's content (SwiftUI, hosted in `WispMenuPanel`).
struct WispMenuView: View {
    @ObservedObject var model: WispMenuModel
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("", selection: $model.tab) {
                ForEach(WispMenuModel.Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            Divider().opacity(0.3)
            Group {
                switch model.tab {
                case .ask: AskTab(model: model, inputFocused: $inputFocused)
                case .controls: ControlsTab(model: model)
                }
            }
        }
        .frame(width: WispMenuPanel.size.width, height: WispMenuPanel.size.height)
        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.bg.opacity(0.98)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.ink.opacity(0.3), lineWidth: 1))
        .preferredColorScheme(.dark)
        .onChange(of: model.typing) { _, typing in inputFocused = typing }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("👻").font(.system(size: 18))
            Text("BOB").font(.system(size: 15, weight: .semibold))
            Spacer()
            Menu {
                Button("New chat") { model.newChat() }.disabled(model.turns.isEmpty)
                Divider()
                Button("Wisp settings") { model.open("wisp") }
                Button("Open BOB") { model.open("overview") }
                Divider()
                Button("Turn off the Wisp") { model.turnOff() }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
            Button { model.close() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close the panel")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }
}

private struct AskTab: View {
    @ObservedObject var model: WispMenuModel
    var inputFocused: FocusState<Bool>.Binding

    var body: some View {
        VStack(spacing: 0) {
            if !model.assistant.ready {
                notReady
            } else if model.turns.isEmpty {
                emptyState
            } else {
                conversation
            }
            Divider().opacity(0.3)
            composer
        }
    }

    private var notReady: some View {
        VStack(spacing: 10) {
            Image(systemName: "brain").font(.system(size: 26)).foregroundStyle(.secondary)
            Text("Choose a brain to ask questions").font(.system(size: 13, weight: .medium))
            Text("BOB answers with the brain you use for Selection Actions.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Open Brains") { model.open("brains") }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer()
            Text("Ask about what you are looking at").font(.system(size: 14, weight: .semibold))
            Text("Select some text first, or just ask. BOB sees only what is listed under the question.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(WispMenuModel.suggestions, id: \.self) { text in
                    Button { model.useSuggestion(text) } label: {
                        Text(text).font(.system(size: 12))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(model.turns) { turn in
                        TurnView(model: model, turn: turn).id(turn.id)
                    }
                }
                .padding(14)
            }
            .onChange(of: model.turns.last?.text) { _, _ in
                if let id = model.turns.last?.id { proxy.scrollTo(id, anchor: .bottom) }
            }
            .onAppear {
                if let id = model.turns.last?.id { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if model.typing {
                    TextField("Ask BOB…", text: $model.question)
                        .textFieldStyle(.roundedBorder)
                        .focused(inputFocused)
                        .onSubmit { model.ask() }
                } else {
                    Button { model.beginTyping() } label: {
                        Text(model.question.isEmpty ? "Ask BOB…" : model.question)
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
                Button { model.ask() } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 22))
                        .foregroundStyle(model.canAsk ? Theme.ink : Color.white.opacity(0.25))
                }
                .buttonStyle(.plain)
                .disabled(!model.canAsk)
                .accessibilityLabel("Ask")
            }
            HStack(spacing: 6) {
                AttachMenu(model: model)
                Spacer()
                Text(footer).font(.system(size: 10)).foregroundStyle(model.assistant.cloud ? Theme.warn : .secondary)
            }
        }
        .padding(12)
        .opacity(model.assistant.ready ? 1 : 0.5)
        .disabled(!model.assistant.ready)
    }

    private var footer: String {
        guard model.assistant.ready else { return "" }
        return model.assistant.cloud ? "Sent to \(model.assistant.brain) (cloud)" : "On this Mac · \(model.assistant.brain)"
    }
}

/// The attachment menu: what the next question will include, switched on and off in one place.
private struct AttachMenu: View {
    @ObservedObject var model: WispMenuModel

    var body: some View {
        Menu {
            ForEach(model.attachments) { item in
                Toggle(item.label, isOn: Binding(get: { item.on }, set: { _ in model.toggleAttachment(item.id) }))
                    .disabled(!item.available)
            }
            Divider()
            if model.assistant.screen {
                let screen = Binding(get: { model.chips.screen ?? "" }, set: { model.setScreen($0.isEmpty ? nil : $0) })
                Picker("Screen text", selection: screen) {
                    Text("Off").tag("")
                    Text("This window").tag("active_window")
                    Text("All screens").tag("all_screens")
                }
            } else {
                Text("Screen text is off for this brain")
            }
        } label: {
            Label(model.attachSummary, systemImage: "paperclip").font(.system(size: 11)).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("What to include. \(model.attachSummary)")
    }
}

private struct TurnView: View {
    @ObservedObject var model: WispMenuModel
    let turn: WispMenuModel.Turn

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                if turn.spoken { Image(systemName: "mic.fill").font(.system(size: 9)) }
                Text(turn.question).font(.system(size: 12)).lineLimit(3)
            }
            .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                if turn.isBusy && turn.text.isEmpty {
                    WaitingView(model: model, startedAt: turn.startedAt)
                } else {
                    Text(turn.text)
                        .font(.system(size: 13))
                        .foregroundStyle(turn.state == .error ? Theme.warn : Color.white)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                actions
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
        }
    }

    @ViewBuilder private var actions: some View {
        if turn.isBusy {
            Button("Stop") { model.stop(turn.id) }.controlSize(.small)
        } else if turn.state == .done {
            HStack(spacing: 8) {
                Button("Insert") { model.insertAnswer(turn.id) }.controlSize(.small)
                Button("Copy") { model.copyAnswer(turn.id) }.controlSize(.small)
            }
        }
    }
}

/// "Thinking…" with a spinner and the seconds so far, so a slow answer is clearly still working.
private struct WaitingView: View {
    @ObservedObject var model: WispMenuModel
    let startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Thinking… \(max(Int(context.date.timeIntervalSince(startedAt)), 0)) s")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .onChange(of: context.date) { _, _ in model.checkStalled() }
        }
    }
}

private struct ControlsTab: View {
    @ObservedObject var model: WispMenuModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                section("Dictation key") {
                    Picker("", selection: Binding(get: { model.voiceFunction }, set: { model.chooseVoice($0) })) {
                        ForEach(WispMenuModel.voiceChoices) { Text($0.title).tag($0.id) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(model.voiceDetail).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                section("Features") {
                    VStack(spacing: 0) {
                        ForEach(WispMenuModel.features, id: \.id) { feature in
                            Toggle(isOn: Binding(get: { model.isOn(feature.id) }, set: { _ in model.toggle(feature.id) })) {
                                Label(feature.title, systemImage: feature.symbol).font(.system(size: 13))
                            }
                            .toggleStyle(.switch)
                            .tint(Theme.ink)
                            .padding(.vertical, 6)
                            if feature.id != WispMenuModel.features.last?.id { Divider().opacity(0.25) }
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
                }
                section("Pause") {
                    HStack {
                        Text(model.switches.paused ? "BOB is paused" : "BOB is running").font(.system(size: 13))
                        Spacer()
                        if model.switches.paused {
                            Button("Resume") { model.resume() }
                        } else {
                            Menu("Pause…") {
                                Button("For 1 hour") { model.pause("hour") }
                                Button("Until tomorrow") { model.pause("tomorrow") }
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }
                }
                if !model.shortcutHint.isEmpty {
                    Text(model.shortcutHint).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .padding(14)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

/// The hosting view accepts the first click, so a button works without first activating the window.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The Wisp's panel (FA-4): a non-activating panel next to the ghost. It becomes the key window only while the
/// user types a question (so the app they were in keeps the keyboard the rest of the time). Esc is handled by
/// the key tap. A question keeps running when the panel is closed.
public final class WispMenuPanel: NSPanel {
    public static let size = CGSize(width: 340, height: 480)
    public let model = WispMenuModel()
    private var outsideClick: Any?
    private var allowKey = false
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
    }

    public override var canBecomeKey: Bool { allowKey }
    public override var canBecomeMain: Bool { false }

    public var isOpen: Bool { isVisible }

    /// Open next to the ghost, toward the middle of its display.
    public func open(near ghost: CGRect) {
        let displays = DisplayIdentity.current()
        let frame = WispLayout.display(for: ghost, in: displays)?.frame ?? ghost.insetBy(dx: -400, dy: -400)
        let size = CGSize(width: Self.size.width, height: min(Self.size.height, frame.height - 40))
        let origin = WispLayout.panelOrigin(ghost: ghost, panelSize: size, in: frame)
        setFrame(NSRect(origin: origin, size: size), display: true)
        model.typing = false
        model.visible = true
        orderFrontRegardless()
        // A click in another app closes the panel. Clicks in BOB's own windows do not reach this monitor.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            DispatchQueue.main.async { self?.dismiss() }
        }
    }

    /// The user clicked the question field: the panel takes the keyboard (the app behind stays active).
    private func startTyping() {
        allowKey = true
        makeKey()
        model.typing = true
    }

    /// Close the panel. A question that is still running keeps running; the ghost shows it.
    public func dismiss() {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
        allowKey = false
        model.typing = false
        model.visible = false
        guard isVisible else { return }
        resignKey()
        orderOut(nil)
        onClose?()
    }
}
