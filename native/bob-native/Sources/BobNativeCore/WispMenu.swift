import AppKit
import Combine
import SwiftUI

/// What the Wisp's panel shows and does (FA-4, FA-11). No AppKit in here, so the rules are unit-tested: state
/// comes in from the core (`set_wisp`, `assistant_answer`), user actions go out as `wisp_action` and `assistant_*`
/// messages, and the core answers with the new state, so the panel and the Settings page never disagree.
public final class WispMenuModel: ObservableObject {
    public enum Tab: String, CaseIterable, Identifiable {
        case ask = "Ask"
        case tasks = "Tasks"
        case controls = "Controls"
        public var id: String { rawValue }
    }

    /// A background task (phase 4): "do this" with tools, or "watch this window". One runs at a time; the last few
    /// stay in the list, in memory only.
    public struct TaskItem: Equatable, Identifiable {
        public enum Kind: String, CaseIterable, Identifiable {
            case task, watch
            public var id: String { rawValue }
            public var title: String { self == .task ? "Do this" : "Watch this window" }
        }
        public var id: Int
        public var kind: Kind
        public var text: String
        public var state: AssistantState
        /// The latest status while it runs ("Watching. Looked 12 times…"), the result when it is done.
        public var result: String
        public var startedAt: Date
        public var steps: [String] = []
        public var confirm: Confirmation?
        public var isBusy: Bool { state == .thinking || state == .streaming }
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
        /// What was sent with the question ("Used: selected text (23 characters)"); empty until it is sent.
        public var used = ""
        /// What the assistant did on the way ("Reading the selected text"), in order.
        public var steps: [String] = []
        /// A step that waits for the user's yes or no. Nothing happens before the answer.
        public var confirm: Confirmation?
        public var isBusy: Bool { state == .thinking || state == .streaming }
    }

    public struct Confirmation: Equatable {
        public var call: Int
        public var title: String
        public var detail: String
        public var warning: String?
    }

    public static let maxTurns = 6
    public static let maxTasks = 8
    /// A task description is cut to this many characters (the core cuts at the same length).
    public static let maxTaskChars = 600
    /// Steps of one task that stay on screen.
    public static let maxTaskSteps = 30
    /// A question that gets no word back in this long is given up on (the core normally answers within seconds).
    public static let stallLimit: TimeInterval = 45

    /// A dropdown drawn inside the panel (system menus close at once in a panel that is not the key window).
    public enum PanelMenu: Equatable { case more, attach }

    @Published public var tab: Tab = .ask
    @Published public var menu: PanelMenu?
    /// A question about the screen with nothing attached: wait for the user to say whether to attach it.
    @Published public var offer: String?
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
    @Published public var tasks: [TaskItem] = []
    @Published public var taskKind: TaskItem.Kind = .task
    @Published public var taskText = ""
    /// A finished answer or task failed while the panel was closed (the ghost shows an orange dot).
    @Published public var unseenFailed = false
    /// An answer arrived while the panel was closed: the ghost says so until the panel is opened.
    @Published public var unseen = false
    /// The panel is on screen.
    public var visible = false {
        didSet {
            if visible { unseen = false; unseenFailed = false }
            // The core notifies about a task only while the panel is closed.
            if visible != oldValue { send("panel_state", visible ? "open" : "closed") }
        }
    }
    /// (kind, value) of a `wisp_action`.
    public var send: (String, String?) -> Void = { _, _ in }
    /// (id, kind) of an `assistant_action`: "stop", "insert" or "copy".
    public var sendAssistant: (Int, String) -> Void = { _, _ in }
    /// A question to send: id, text, chips, target. The runtime captures screen text when asked to, then sends it.
    public var onAsk: (Int, String, AssistantChips, AssistantTarget) -> Void = { _, _, _, _ in }
    /// A task to start: id, text, kind ("task" or "watch"), target (the window to watch). The runtime checks
    /// that the window can be watched, then sends it.
    public var onTask: (Int, String, String, AssistantTarget) -> Void = { _, _, _, _ in }
    /// (id, call, allow) of an `assistant_confirmed`.
    public var sendConfirm: (Int, Int, Bool) -> Void = { _, _, _ in }
    /// Make the panel the key window so the input field can type.
    public var beginTyping: () -> Void = {}
    /// Close the panel.
    public var close: () -> Void = {}
    public var now: () -> Date = { Date() }
    private var nextId = 1
    /// Task ids sit between the chat's and the spoken questions' (the core keeps one id space).
    private var nextTaskId = 500_000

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
    /// Some step waits for a yes or no.
    public var pendingConfirm: Bool { turns.contains { $0.confirm != nil } || tasks.contains { $0.confirm != nil } }
    /// Something runs: a question or a task (the ghost turns its ring).
    public var working: Bool { busy || runningTask != nil }
    public var runningTask: TaskItem? { tasks.first { $0.isBusy } }
    public var canStartTask: Bool {
        assistant.ready && assistant.tools && runningTask == nil && AssistantContextBuilder.question(taskText) != nil
            && (taskKind == .task || (assistant.screen && target.pid != 0))
    }
    /// Why the Tasks tab cannot start one yet (empty when it can).
    public var taskBlocker: String {
        if !assistant.ready { return "Choose a brain first (Brains)." }
        if !assistant.tools { return "Tasks use tools. Turn on tools for this brain in Brains; BOB still asks before it changes anything." }
        if taskKind == .watch && !assistant.screen { return "Watching reads text on your screen. Allow it for this brain in Brains." }
        if taskKind == .watch && target.pid == 0 { return "Open the Wisp from the window you want to watch." }
        if runningTask != nil { return "One task runs at a time. Stop it or wait until it is done." }
        return ""
    }

    public func startTask() {
        guard canStartTask, taskBlocker.isEmpty, let text = AssistantContextBuilder.question(taskText) else { return }
        let id = nextTaskId
        nextTaskId += 1
        let kind = taskKind
        tasks.append(TaskItem(id: id, kind: kind, text: String(text.prefix(Self.maxTaskChars)), state: .thinking,
                              result: "", startedAt: now()))
        if tasks.count > Self.maxTasks { tasks.removeFirst(tasks.count - Self.maxTasks) }
        taskText = ""
        onTask(id, text, kind.rawValue, target)
    }

    /// The runtime could not start the task (for example, no window to watch).
    public func failTask(id: Int, _ message: String) {
        showAnswer(id: id, state: .error, text: message)
    }

    public func stopTask(_ id: Int) {
        guard let t = tasks.first(where: { $0.id == id }), t.isBusy else { return }
        sendAssistant(id, "stop")
    }
    public func insertTask(_ id: Int) {
        if let t = tasks.first(where: { $0.id == id }), t.state == .done, !t.result.isEmpty { sendAssistant(id, "insert") }
    }
    public func copyTask(_ id: Int) {
        if let t = tasks.first(where: { $0.id == id }), t.state == .done, !t.result.isEmpty { sendAssistant(id, "copy") }
    }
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

    public func toggleMenu(_ menu: PanelMenu) { self.menu = self.menu == menu ? nil : menu }

    /// A question that is about the screen, with nothing attached and screen text allowed: offer to attach it.
    private func wantsScreenOffer(_ text: String) -> Bool {
        assistant.screen && chips.screen == nil && AssistantContextBuilder.mentionsScreen(text)
            && !attachments.contains { $0.on }
    }

    /// Send the typed question with the attachments that are on. A question about the screen with nothing
    /// attached first asks whether to attach this window's text (`offer`).
    public func ask() {
        guard canAsk, let text = AssistantContextBuilder.question(question) else { return }
        menu = nil
        if offer == nil && wantsScreenOffer(text) {
            offer = text
            return
        }
        send(text)
    }

    /// "Attach this window and ask".
    public func acceptOffer() {
        guard offer != nil else { return }
        chips.screen = "active_window"
        offer = nil
        if let text = AssistantContextBuilder.question(question) { send(text) }
    }

    /// "Ask without it".
    public func declineOffer() {
        offer = nil
        if let text = AssistantContextBuilder.question(question) { send(text) }
    }

    private func send(_ text: String) {
        let id = nextId
        nextId += 1
        append(Turn(id: id, question: text, state: .thinking, text: "", startedAt: now(), spoken: false))
        question = ""
        offer = nil
        onAsk(id, text, chips, target)
    }

    /// What was really sent with question `id` (set when it goes out, after any screen text was recognized).
    public func setUsed(id: Int, _ summary: String) {
        if let i = turns.firstIndex(where: { $0.id == id }) { turns[i].used = summary }
    }

    /// A spoken question (from the core): shown as thinking; the runtime sends it with the default attachments.
    public func beginSpoken(id: Int, text: String) {
        append(Turn(id: id, question: text, state: .thinking, text: "", startedAt: now(), spoken: true))
    }

    /// An answer update from the core. Updates for questions that are gone are ignored.
    public func showAnswer(id: Int, state: AssistantState, text: String) {
        if let t = tasks.firstIndex(where: { $0.id == id }) {
            tasks[t].state = state
            tasks[t].result = text
            if state == .done || state == .error {
                tasks[t].confirm = nil
                if !visible { unseen = true; unseenFailed = state == .error }
            }
            return
        }
        guard let i = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[i].state = state
        turns[i].text = text
        if state == .done || state == .error { turns[i].confirm = nil }
        if !visible && (state == .done || state == .error) {
            unseen = true
            unseenFailed = state == .error
        }
    }

    /// A line about what the assistant is doing.
    public func addStep(id: Int, _ text: String) {
        if let t = tasks.firstIndex(where: { $0.id == id }), tasks[t].isBusy {
            tasks[t].steps.append(text)
            if tasks[t].steps.count > Self.maxTaskSteps { tasks[t].steps.removeFirst(tasks[t].steps.count - Self.maxTaskSteps) }
            return
        }
        guard let i = turns.firstIndex(where: { $0.id == id }), turns[i].isBusy else { return }
        turns[i].steps.append(text)
    }

    /// The assistant asks permission. The panel shows the exact action; the ghost shows that it waits.
    public func askConfirm(id: Int, call: Int, title: String, detail: String, warning: String?) {
        if let t = tasks.firstIndex(where: { $0.id == id }), tasks[t].isBusy {
            tasks[t].confirm = Confirmation(call: call, title: title, detail: detail, warning: warning)
            if !visible { unseen = true }
            return
        }
        guard let i = turns.firstIndex(where: { $0.id == id }), turns[i].isBusy else { return }
        turns[i].confirm = Confirmation(call: call, title: title, detail: detail, warning: warning)
        if !visible { unseen = true }
    }

    /// The user's answer to the step that waits.
    public func answerConfirm(id: Int, allow: Bool) {
        if let t = tasks.firstIndex(where: { $0.id == id }), let c = tasks[t].confirm {
            tasks[t].confirm = nil
            sendConfirm(id, c.call, allow)
            return
        }
        guard let i = turns.firstIndex(where: { $0.id == id }), let c = turns[i].confirm else { return }
        turns[i].confirm = nil
        sendConfirm(id, c.call, allow)
    }

    /// Called every second while a question is open: gives up on one that gets no answer.
    public func checkStalled() {
        // A question that works (steps) or waits for a yes is not stuck.
        guard let last = turns.last, last.isBusy, last.text.isEmpty, last.steps.isEmpty, last.confirm == nil,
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

    /// Screen text: off, this window, all windows. Only for a brain that may read the screen.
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

    /// What the next question will include, in full ("selected text, window title, screen text (all screens)").
    public var attachParts: [String] {
        var names = attachments.filter(\.on).map { $0.label.components(separatedBy: " ·").first?.lowercased() ?? "" }
        switch chips.screen {
        case "active_window": names.append("screen text (this window)")
        case "all_windows": names.append("screen text (all windows)")
        default: break
        }
        return names
    }

    /// The same in full for tooltips and VoiceOver.
    public var attachSummary: String {
        attachParts.isEmpty ? "Nothing attached" : "Includes: " + attachParts.joined(separator: ", ")
    }

    /// A short label for the dropdown field, whatever is chosen: "Nothing attached", "Selected text" or
    /// "Selected text +2". It never grows with the options, so a long choice cannot break the layout.
    public var attachShort: String {
        let parts = attachParts
        guard let first = parts.first else { return "Nothing attached" }
        let head = first.prefix(1).uppercased() + first.dropFirst()
        return parts.count == 1 ? head : "\(head) +\(parts.count - 1)"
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
        ZStack {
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
                    case .tasks: TasksTab(model: model)
                    case .controls: ControlsTab(model: model)
                    }
                }
            }
            if let menu = model.menu {
                // A click anywhere else closes the dropdown.
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { model.menu = nil }
                DropdownCard(model: model, menu: menu)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: menu == .more ? .topTrailing : .bottomLeading)
                    .padding(.top, menu == .more ? 46 : 0)
                    .padding(.trailing, 12)
                    .padding(.leading, 12)
                    .padding(.bottom, menu == .more ? 0 : 92)
            }
        }
        .frame(width: WispMenuPanel.size.width, height: WispMenuPanel.size.height)
        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.bg.opacity(0.98)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.ink.opacity(0.3), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .preferredColorScheme(.dark)
        .onChange(of: model.typing) { _, typing in inputFocused = typing }
        .onChange(of: model.tab) { _, _ in model.menu = nil }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("👻").font(.system(size: 18))
            Text("BOB").font(.system(size: 15, weight: .semibold))
            Spacer()
            Button { model.toggleMenu(.more) } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 16)).frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
            Button { model.close() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close the panel")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }
}

/// One row of a dropdown: an optional check, a title and a short detail.
private struct DropdownRow: View {
    let title: String
    var detail: String?
    var checked: Bool?
    var enabled = true
    var warn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let checked {
                    Image(systemName: checked ? "checkmark" : "circle")
                        .font(.system(size: 11, weight: .bold)).frame(width: 14)
                        .foregroundStyle(Theme.ink)
                        .opacity(checked ? 1 : 0)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                    if let detail { Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(warn ? Theme.warn : Color.white)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

/// The dropdowns, drawn inside the panel so they stay open: "More" in the header and the attachment menu.
private struct DropdownCard: View {
    @ObservedObject var model: WispMenuModel
    let menu: WispMenuModel.PanelMenu

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch menu {
            case .more:
                DropdownRow(title: "New chat", enabled: !model.turns.isEmpty) { model.menu = nil; model.newChat() }
                DropdownRow(title: "Wisp settings") { model.menu = nil; model.open("wisp") }
                DropdownRow(title: "Open BOB") { model.menu = nil; model.open("overview") }
                Divider().opacity(0.3).padding(.vertical, 2)
                DropdownRow(title: "Turn off the Wisp", warn: true) { model.menu = nil; model.turnOff() }
            case .attach:
                Text("INCLUDE IN THE NEXT QUESTION").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
                ForEach(model.attachments) { item in
                    DropdownRow(title: item.label, detail: item.available ? nil : "Nothing to attach here",
                                checked: item.on, enabled: item.available) { model.toggleAttachment(item.id) }
                }
                Divider().opacity(0.3).padding(.vertical, 2)
                Text("SCREEN TEXT").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.bottom, 2)
                if model.assistant.screen {
                    DropdownRow(title: "Off", checked: model.chips.screen == nil) { model.setScreen(nil) }
                    DropdownRow(title: "This window", checked: model.chips.screen == "active_window") { model.setScreen("active_window") }
                    DropdownRow(title: "All windows", checked: model.chips.screen == "all_windows") { model.setScreen("all_windows") }
                } else {
                    Text("Off for this brain. Allow it in Brains.")
                        .font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 6)
                }
            }
        }
        .padding(4)
        .frame(width: menu == .more ? 200 : 300)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.16)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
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
            if let offered = model.offer { offerCard(offered) }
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
                            .lineLimit(1).truncationMode(.tail)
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
            AttachField(model: model)
            Text(footer).font(.system(size: 10)).foregroundStyle(model.assistant.cloud ? Theme.warn : .secondary)
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(12)
        .opacity(model.assistant.ready ? 1 : 0.5)
        .disabled(!model.assistant.ready)
    }

    private func offerCard(_ question: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your question is about what is on the screen, but nothing is attached. Attach the text of this window?")
                .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Attach and ask") { model.acceptOffer() }.controlSize(.small)
                Button("Ask without it") { model.declineOffer() }.controlSize(.small)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.ink.opacity(0.15)))
    }

    private var footer: String {
        guard model.assistant.ready else { return "" }
        return model.assistant.cloud ? "Sent to \(model.assistant.brain) (cloud)" : "On this Mac · \(model.assistant.brain)"
    }
}

/// The attachment dropdown: a bordered field with the paperclip, a short label and a chevron, so it reads as a
/// dropdown. The label never grows with the choice (it is shortened to "Selected text +2").
private struct AttachField: View {
    @ObservedObject var model: WispMenuModel

    var body: some View {
        Button { model.toggleMenu(.attach) } label: {
            HStack(spacing: 6) {
                Image(systemName: "paperclip").font(.system(size: 11))
                Text(model.attachShort).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.menu == .attach ? Theme.ink : Color.white.opacity(0.22), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.attachSummary)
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
            if !turn.used.isEmpty {
                Text(turn.used).font(.system(size: 10)).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.tail)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(turn.steps.enumerated()), id: \.offset) { _, step in
                    Label(step, systemImage: "arrow.turn.down.right").font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let confirm = turn.confirm {
                    ConfirmCard(model: model, id: turn.id, confirm: confirm)
                } else if turn.isBusy && turn.text.isEmpty {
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
            .frame(maxWidth: .infinity, alignment: .leading)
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

/// A step that needs a yes: exactly what it will do, and Allow or Deny. Nothing happens before the answer.
private struct ConfirmCard: View {
    @ObservedObject var model: WispMenuModel
    let id: Int
    let confirm: WispMenuModel.Confirmation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(confirm.title, systemImage: "hand.raised.fill").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.warn)
            if !confirm.detail.isEmpty {
                Text(confirm.detail).font(.system(size: 12)).lineLimit(6).textSelection(.enabled)
                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.25)))
            }
            if let warning = confirm.warning {
                Text(warning).font(.system(size: 10)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Allow") { model.answerConfirm(id: id, allow: true) }.controlSize(.small)
                Button("Don't allow") { model.answerConfirm(id: id, allow: false) }.controlSize(.small)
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

/// The Tasks tab (phase 4): start a task or a watch, see what runs and what finished.
private struct TasksTab: View {
    @ObservedObject var model: WispMenuModel

    var body: some View {
        VStack(spacing: 0) {
            if model.tasks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Spacer()
                    Text("Tasks that keep running").font(.system(size: 14, weight: .semibold))
                    Text("Give BOB a job and it works on it while you do something else. It stops after 25 steps or 10 minutes, "
                        + "asks before it changes anything, and ends when BOB quits. A watch looks at a window about every "
                        + "15 seconds, on this Mac, and tells you when it shows what you asked for.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(model.tasks.reversed()) { TaskRow(model: model, item: $0) }
                    }
                    .padding(14)
                }
            }
            Divider().opacity(0.3)
            composer
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $model.taskKind) {
                ForEach(WispMenuModel.TaskItem.Kind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 6) {
                TextField(model.taskKind == .task ? "What should BOB do?" : "Tell me when this window shows…",
                          text: $model.taskText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.startTask() }
                Button { model.startTask() } label: {
                    Image(systemName: "play.circle.fill").font(.system(size: 22))
                        .foregroundStyle(model.canStartTask ? Theme.ink : Color.white.opacity(0.25))
                }
                .buttonStyle(.plain)
                .disabled(!model.canStartTask)
                .accessibilityLabel("Start")
            }
            if !model.taskBlocker.isEmpty {
                Text(model.taskBlocker).font(.system(size: 10)).foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
    }
}

private struct TaskRow: View {
    @ObservedObject var model: WispMenuModel
    let item: WispMenuModel.TaskItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(item.text, systemImage: item.kind == .watch ? "eye" : "checklist")
                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(item.steps.suffix(6).enumerated()), id: \.offset) { _, step in
                    Label(step, systemImage: "arrow.turn.down.right").font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let confirm = item.confirm {
                    ConfirmCard(model: model, id: item.id, confirm: confirm)
                } else if item.isBusy && item.result.isEmpty {
                    WaitingView(model: model, startedAt: item.startedAt)
                } else {
                    Text(item.result).font(.system(size: 12))
                        .foregroundStyle(item.state == .error ? Theme.warn : Color.white)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if item.isBusy {
                    Button("Stop") { model.stopTask(item.id) }.controlSize(.small)
                } else if item.state == .done && item.kind == .task {
                    HStack(spacing: 8) {
                        Button("Insert") { model.insertTask(item.id) }.controlSize(.small)
                        Button("Copy") { model.copyTask(item.id) }.controlSize(.small)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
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
                            HStack {
                                Label(feature.title, systemImage: feature.symbol).font(.system(size: 13))
                                Spacer()
                                Toggle("", isOn: Binding(get: { model.isOn(feature.id) }, set: { _ in model.toggle(feature.id) }))
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .tint(Theme.ink)
                                    .accessibilityLabel(feature.title)
                            }
                            .padding(.vertical, 6)
                            if feature.id != WispMenuModel.features.last?.id { Divider().opacity(0.25) }
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
                }
                section("Pause") {
                    HStack {
                        Text(model.switches.paused ? "BOB is paused" : "Pause BOB").font(.system(size: 13))
                        Spacer()
                        if model.switches.paused {
                            Button("Resume") { model.resume() }
                        } else {
                            Button("1 hour") { model.pause("hour") }.controlSize(.small)
                            Button("Until tomorrow") { model.pause("tomorrow") }.controlSize(.small)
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
        model.menu = nil
        model.visible = false
        guard isVisible else { return }
        resignKey()
        orderOut(nil)
        onClose?()
    }
}
