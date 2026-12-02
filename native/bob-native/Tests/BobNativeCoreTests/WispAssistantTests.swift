import Foundation
import Testing
@testable import BobNativeCore

@Suite("Wisp assistant: context (FA-11 to FA-15)")
struct WispAssistantContextTests {
    private let target = AssistantTarget(app: "com.apple.mail", pid: 42, windowTitle: "Re: plan",
                                         selection: "Please send the report.", field: "Hi Sam, thanks for the note.")

    @Test func onlyAttachedThingsAreSent() {
        var chips = AssistantChips()
        let first = AssistantContextBuilder.context(target: target, chips: chips, screen: "Inbox text")
        #expect(first.app == "com.apple.mail")
        #expect(first.selection == "Please send the report." && first.field != nil)
        #expect(first.windowTitle == nil, "the window title is off until the user attaches it")
        #expect(first.screen == nil, "screen text is off unless the user attached it")
        chips.window = true
        #expect(AssistantContextBuilder.context(target: target, chips: chips, screen: nil).windowTitle == "Re: plan")
        chips.selection = false
        chips.window = false
        chips.screen = "active_window"
        let some = AssistantContextBuilder.context(target: target, chips: chips, screen: "Inbox text")
        #expect(some.selection == nil && some.windowTitle == nil)
        #expect(some.field != nil && some.screen == "Inbox text")
    }

    @Test func emptyAndHugeTextIsHandled() {
        let blank = AssistantTarget(app: "a", selection: "   \n", field: "")
        let ctx = AssistantContextBuilder.context(target: blank, chips: AssistantChips(), screen: nil)
        #expect(ctx.selection == nil && ctx.field == nil)
        let huge = AssistantTarget(app: "a", windowTitle: String(repeating: "t", count: 900),
                                   selection: String(repeating: "s", count: 50_000), field: String(repeating: "f", count: 50_000))
        let capped = AssistantContextBuilder.context(target: huge, chips: AssistantChips(window: true), screen: nil)
        #expect(capped.selection?.count == AssistantContextBuilder.maxSelection)
        #expect(capped.field?.count == AssistantContextBuilder.maxField)
        #expect(capped.windowTitle?.count == AssistantContextBuilder.maxTitle)
    }

    @Test func questionsAboutTheScreenAreRecognized() {
        for q in ["What is on my screen right now?", "What does this window show?", "Summarize this page", "What am I looking at?"] {
            #expect(AssistantContextBuilder.mentionsScreen(q), "\(q)")
        }
        for q in ["Summarize this", "Write a short reply", "What is 12 times 7?"] {
            #expect(!AssistantContextBuilder.mentionsScreen(q), "\(q)")
        }
    }

    @Test func theUsedLineSaysWhatWasReallySent() {
        let ctx = AssistantContext(app: "a", windowTitle: "Re: plan", selection: "Please send it.", field: nil, screen: nil)
        #expect(AssistantContextBuilder.usedSummary(ctx, screenAsked: false)
            == "Used: selected text (15 characters), window title (8 characters)")
        #expect(AssistantContextBuilder.usedSummary(AssistantContext(app: "a"), screenAsked: false)
            == "Used: nothing from your screen or apps")
        // Screen text was asked for but nothing came back: the user is told, not left guessing.
        #expect(AssistantContextBuilder.usedSummary(AssistantContext(app: "a"), screenAsked: true)
            == "Used: screen text (nothing was recognized)")
        let withScreen = AssistantContext(app: "a", screen: "Inbox")
        #expect(AssistantContextBuilder.usedSummary(withScreen, screenAsked: true) == "Used: screen text (5 characters)")
    }

    @Test func aQuestionIsTrimmedAndBounded() {
        #expect(AssistantContextBuilder.question("  hi  ") == "hi")
        #expect(AssistantContextBuilder.question(" \n ") == nil)
        #expect(AssistantContextBuilder.question(String(repeating: "q", count: 9_000))?.count == AssistantContextBuilder.maxQuestion)
        #expect(AssistantContextBuilder.chipLabel("Selection", text: "abc") == "Selection · 3 characters")
        #expect(AssistantContextBuilder.chipLabel("Selection", text: "a") == "Selection · 1 character")
        #expect(AssistantContextBuilder.chipLabel("Selection", text: nil) == "Selection")
    }
}

@Suite("Wisp assistant: screen text budgets")
struct WispScreenBudgetTests {
    @Test func theFrontWindowGetsHalfAndTheRestShareTheRest() {
        #expect(ScreenContext.windowBudgets(count: 0, total: 24_000).isEmpty)
        #expect(ScreenContext.windowBudgets(count: 1, total: 12_000) == [12_000])
        #expect(ScreenContext.windowBudgets(count: 3, total: 24_000) == [12_000, 6_000, 6_000])
        let six = ScreenContext.windowBudgets(count: 6, total: 24_000)
        #expect(six.first == 12_000 && six.dropFirst().allSatisfy { $0 == 2_400 })
        #expect(six.reduce(0, +) <= 24_000)
    }

    @Test func aSmallBudgetIsNeverExceeded() {
        let b = ScreenContext.windowBudgets(count: 3, total: 3_000)
        #expect(b.reduce(0, +) <= 3_000 && b.first == 1_500)
        #expect(b.allSatisfy { $0 >= 0 })
    }
}

@Suite("Wisp assistant: the chat in the panel")
struct WispChatTests {
    private let target = AssistantTarget(app: "com.apple.mail", pid: 42, windowTitle: "Re: plan",
                                         selection: "Please send the report.", field: "Hi Sam, thanks for the note.")

    final class Recorded {
        var asks: [String] = []
        var actions: [String] = []
        var sent: [String] = []
        var clock = Date(timeIntervalSince1970: 1_000)
    }

    private func model(ready: Bool = true, screen: Bool = true) -> (WispMenuModel, Recorded) {
        let m = WispMenuModel()
        let r = Recorded()
        m.assistant = WispAssistant(ready: ready, brain: "BOB built-in (local)", cloud: false, screen: screen)
        m.target = target
        m.onAsk = { id, text, chips, _ in r.asks.append("\(id):\(text):\(chips.screen ?? "-")") }
        m.sendAssistant = { id, kind in r.actions.append("\(id):\(kind)") }
        m.send = { kind, value in r.sent.append("\(kind):\(value ?? "-")") }
        m.now = { r.clock }
        return (m, r)
    }

    @Test func askingNeedsAReadyBrainAndAQuestion() {
        let (m, r) = model(ready: false)
        m.question = "what is this"
        #expect(!m.canAsk)
        m.ask()
        #expect(r.asks.isEmpty && m.turns.isEmpty)
        let (ready, r2) = model()
        ready.ask()
        #expect(r2.asks.isEmpty, "no question")
        ready.question = "what is this"
        ready.ask()
        #expect(r2.asks == ["1:what is this:-"])
        #expect(ready.current?.state == .thinking && ready.current?.question == "what is this")
        #expect(ready.question.isEmpty)
        ready.question = "another"
        #expect(!ready.canAsk, "one question at a time")
    }

    @Test func aSuggestionAsksAtOnce() {
        let (m, r) = model()
        m.useSuggestion("Summarize this")
        #expect(r.asks == ["1:Summarize this:-"])
    }

    @Test func answersStreamInAndTheChatKeepsTheLastQuestions() {
        let (m, _) = model()
        m.question = "q1"
        m.ask()
        m.showAnswer(id: 1, state: .streaming, text: "It is")
        #expect(m.current?.text == "It is" && m.busy)
        m.showAnswer(id: 1, state: .done, text: "It is an email.")
        #expect(!m.busy && m.current?.state == .done)
        for n in 2...8 {
            m.question = "q\(n)"
            m.ask()
            m.showAnswer(id: n, state: .done, text: "a\(n)")
        }
        #expect(m.turns.count == WispMenuModel.maxTurns)
        #expect(m.turns.first?.id == 3 && m.turns.last?.id == 8)
        m.showAnswer(id: 1, state: .done, text: "stale") // that question is gone: nothing happens
        #expect(m.turns.allSatisfy { $0.text != "stale" })
    }

    @Test func closingThePanelDoesNotStopAQuestionAndTheGhostSaysSo() {
        let (m, r) = model()
        m.visible = true
        m.question = "long one"
        m.ask()
        m.visible = false // the user clicked another app
        #expect(m.busy, "still running")
        #expect(r.actions.isEmpty, "nothing was stopped")
        #expect(!m.unseen)
        m.showAnswer(id: 1, state: .done, text: "Here it is.")
        #expect(m.unseen, "an answer waits for the user")
        m.visible = true
        #expect(!m.unseen && m.current?.text == "Here it is.", "the answer is still there when the panel opens")
    }

    @Test func anAnswerThatArrivesWhileOpenIsNotUnseen() {
        let (m, _) = model()
        m.visible = true
        m.question = "q"
        m.ask()
        m.showAnswer(id: 1, state: .done, text: "ok")
        #expect(!m.unseen)
    }

    @Test func stopInsertAndCopyActOnTheRightQuestion() {
        let (m, r) = model()
        m.question = "q1"
        m.ask()
        m.insertAnswer(1)
        m.copyAnswer(1)
        #expect(r.actions.isEmpty, "not before the answer is done")
        m.stop(1)
        m.showAnswer(id: 1, state: .done, text: "ok")
        m.question = "q2"
        m.ask()
        m.insertAnswer(1) // an earlier answer can still be inserted
        m.copyAnswer(1)
        m.stop(2)
        m.stop(1) // not busy any more
        m.showAnswer(id: 2, state: .error, text: "no")
        m.insertAnswer(2)
        #expect(r.actions == ["1:stop", "1:insert", "1:copy", "2:stop"], "\(r.actions)")
    }

    @Test func aQuestionThatGetsNoAnswerIsGivenUpOn() {
        let (m, r) = model()
        m.question = "q"
        m.ask()
        r.clock = r.clock.addingTimeInterval(WispMenuModel.stallLimit - 1)
        m.checkStalled()
        #expect(m.busy, "not yet")
        r.clock = r.clock.addingTimeInterval(5)
        m.checkStalled()
        #expect(!m.busy && m.current?.state == .error)
        #expect(m.current?.text.contains("did not answer") == true)
        #expect(r.actions == ["1:stop"], "the core is told to stop too")
        // An answer that has started streaming is never given up on.
        m.question = "q2"
        m.ask()
        m.showAnswer(id: 2, state: .streaming, text: "It")
        r.clock = r.clock.addingTimeInterval(500)
        m.checkStalled()
        #expect(m.busy)
    }

    @Test func aSpokenQuestionShowsAsThinkingWithTheCoresId() {
        let (m, _) = model()
        m.beginSpoken(id: 1_000_001, text: "what is this")
        #expect(m.current?.id == 1_000_001 && m.current?.spoken == true && m.busy)
    }

    @Test func newChatForgetsEverythingHereAndInTheCore() {
        let (m, r) = model()
        m.question = "q"
        m.ask()
        m.newChat()
        #expect(m.turns.isEmpty && !m.unseen)
        #expect(r.actions == ["1:stop"] && r.sent == ["new_chat:-"])
    }

    @Test func screenTextCanBeChosenOnlyWhenTheBrainMayReadIt() {
        let (off, _) = model(screen: false)
        off.setScreen("active_window")
        #expect(off.chips.screen == nil)
        let (on, _) = model()
        on.setScreen("active_window")
        #expect(on.chips.screen == "active_window")
        on.setScreen("all_windows")
        #expect(on.chips.screen == "all_windows")
        on.setScreen(nil)
        #expect(on.chips.screen == nil)
    }

    @Test func aLongChoiceNeverMakesTheDropdownLabelLong() {
        let (m, _) = model()
        #expect(m.attachShort == "Selected text +1")
        m.toggleAttachment("window")
        m.setScreen("all_windows")
        #expect(m.attachShort == "Selected text +3", "the label counts the rest instead of listing them")
        #expect(m.attachShort.count < 20)
        #expect(m.attachSummary.contains("screen text (all windows)"), "the full text stays for the tooltip")
        m.toggleAttachment("selection")
        m.toggleAttachment("field")
        m.toggleAttachment("window")
        m.setScreen(nil)
        #expect(m.attachShort == "Nothing attached")
        m.setScreen("active_window")
        #expect(m.attachShort == "Screen text (this window)")
    }

    @Test func dropdownsOpenAndCloseInsideThePanel() {
        let (m, _) = model()
        m.toggleMenu(.attach)
        #expect(m.menu == .attach)
        m.toggleMenu(.more)
        #expect(m.menu == .more, "opening another one replaces it")
        m.toggleMenu(.more)
        #expect(m.menu == nil)
        m.toggleMenu(.attach)
        m.question = "q"
        m.ask()
        #expect(m.menu == nil, "asking closes the dropdown")
    }

    @Test func aQuestionAboutTheScreenOffersToAttachItFirst() {
        let (m, r) = model()
        m.target = AssistantTarget(app: "com.apple.mail", pid: 42) // nothing selected, no field
        m.question = "What is on my screen right now?"
        m.ask()
        #expect(m.offer != nil && r.asks.isEmpty && m.turns.isEmpty, "nothing is sent before the user decides")
        m.acceptOffer()
        #expect(r.asks == ["1:What is on my screen right now?:active_window"])
        #expect(m.offer == nil && m.chips.screen == "active_window")
        m.showAnswer(id: 1, state: .done, text: "ok")
        // Declining sends it as it is.
        m.setScreen(nil)
        m.question = "What does this window show?"
        m.ask()
        m.declineOffer()
        #expect(r.asks.last == "2:What does this window show?:-")
    }

    @Test func noOfferWhenSomethingIsAttachedOrTheBrainMayNotReadTheScreen() {
        let (attached, r1) = model()
        attached.question = "What is on my screen right now?"
        attached.ask()
        #expect(attached.offer == nil && r1.asks.count == 1, "the selection is attached")
        let (blind, r2) = model(screen: false)
        blind.target = AssistantTarget(app: "a")
        blind.question = "What is on my screen right now?"
        blind.ask()
        #expect(blind.offer == nil && r2.asks.count == 1, "nothing to offer for this brain")
    }

    @Test func theUsedLineIsKeptWithTheQuestion() {
        let (m, _) = model()
        m.question = "q"
        m.ask()
        m.setUsed(id: 1, "Used: selected text (23 characters)")
        #expect(m.current?.used == "Used: selected text (23 characters)")
        m.setUsed(id: 99, "x") // a question that is gone changes nothing
        #expect(m.turns.count == 1)
    }

    @Test func theAttachmentLineSaysWhatIsIncluded() {
        let (m, _) = model()
        #expect(m.attachSummary == "Includes: selected text, text around the cursor")
        m.toggleAttachment("selection")
        m.toggleAttachment("field")
        #expect(m.attachSummary == "Nothing attached")
        m.toggleAttachment("window")
        #expect(m.attachSummary == "Includes: window title")
        m.setScreen("all_windows")
        #expect(m.attachSummary == "Includes: window title, screen text (all windows)")
        let items = m.attachments
        #expect(items.first { $0.id == "selection" }?.label == "Selected text · 23 characters")
        m.target = AssistantTarget(app: "com.apple.mail")
        #expect(m.attachments.allSatisfy { !$0.available && !$0.on })
    }
}

@Suite("Wisp assistant: tools in the panel (phase 3)")
struct WispToolsTests {
    final class Recorded {
        var confirmed: [String] = []
    }

    private func model() -> (WispMenuModel, Recorded) {
        let m = WispMenuModel()
        let r = Recorded()
        m.assistant = WispAssistant(ready: true, brain: "B", cloud: false, screen: true)
        m.sendConfirm = { id, call, allow in r.confirmed.append("\(id):\(call):\(allow)") }
        m.question = "q"
        m.ask()
        return (m, r)
    }

    @Test func stepsAreListedInOrderWhileTheQuestionRuns() {
        let (m, _) = model()
        m.addStep(id: 1, "Reading the selected text")
        m.addStep(id: 1, "Copying text to the clipboard")
        #expect(m.current?.steps == ["Reading the selected text", "Copying text to the clipboard"])
        m.showAnswer(id: 1, state: .done, text: "ok")
        m.addStep(id: 1, "late") // a finished question takes no more steps
        m.addStep(id: 99, "nobody")
        #expect(m.current?.steps.count == 2)
    }

    @Test func aStepThatNeedsAYesWaitsUntilTheUserAnswers() {
        let (m, r) = model()
        m.visible = false
        m.askConfirm(id: 1, call: 2, title: "Copy to the clipboard", detail: "Hello", warning: "Check it.")
        #expect(m.pendingConfirm && m.unseen, "the ghost can show that something waits")
        #expect(m.current?.confirm?.detail == "Hello")
        #expect(r.confirmed.isEmpty, "nothing is sent before the user answers")
        m.answerConfirm(id: 1, allow: false)
        #expect(r.confirmed == ["1:2:false"] && !m.pendingConfirm)
        m.answerConfirm(id: 1, allow: true) // answered once; a second tap does nothing
        #expect(r.confirmed.count == 1)
    }

    @Test func aStuckQuestionIsNotGivenUpOnWhileItWorksOrWaits() {
        let (m, _) = model()
        var clock = Date(timeIntervalSince1970: 0)
        m.now = { clock }
        m.addStep(id: 1, "Reading the selected text")
        clock = clock.addingTimeInterval(WispMenuModel.stallLimit + 10)
        m.checkStalled()
        #expect(m.busy, "it has taken a step")
    }

    @Test func aFinishedQuestionDropsAWaitingConfirmation() {
        let (m, _) = model()
        m.askConfirm(id: 1, call: 1, title: "t", detail: "d", warning: nil)
        m.showAnswer(id: 1, state: .error, text: "Stopped.")
        #expect(!m.pendingConfirm)
    }

    @Test func theWindowListIsShortAndDoesNotRepeat() {
        let text = WindowLister.format([("Mail", "Re: plan"), ("Mail", "Re: plan"), ("Finder", ""), ("Kiro", "  plan.md  ")])
        #expect(text == "Mail — Re: plan\nFinder\nKiro — plan.md")
        let many = (1...50).map { (app: "App \($0)", title: "t") }
        #expect(WindowLister.format(many).split(separator: "\n").count == WindowLister.maxLines)
        #expect(WindowLister.format([]).isEmpty)
    }
    @Test func aQuietAppIsNeverReadAndNeverSkippedPast() {
        let bob = "dev.bob.assistant"
        let own: Set<String> = [bob]
        let quiet: Set<String> = ["com.1password.1password"]
        let mail = (bundle: "com.apple.mail", pid: pid_t(10))
        let vault = (bundle: "com.1password.1password", pid: pid_t(11))
        let me = (bundle: bob, pid: pid_t(12))
        func pick(front: (bundle: String, pid: pid_t)?, _ windows: [(bundle: String, pid: pid_t)]) -> String? {
            AssistantReader.pickTarget(front: front, windows: windows, exclude: quiet, own: own)?.bundle
        }
        #expect(pick(front: mail, [mail, vault]) == "com.apple.mail")
        #expect(pick(front: vault, [vault, mail]) == nil, "a quiet app in front gives nothing, not the app behind it")
        #expect(pick(front: me, [me, mail, vault]) == "com.apple.mail", "BOB in front: the app the user came from")
        #expect(pick(front: me, [me, vault, mail]) == nil, "a quiet window above the other app is not skipped")
        #expect(pick(front: me, [me]) == nil)
        #expect(pick(front: nil, []) == nil)
    }
}

@Suite("Wisp assistant: tasks and watches (phase 4)")
struct WispTaskTests {
    private let target = AssistantTarget(app: "com.apple.mail", pid: 42, windowTitle: "Re: plan")
    final class Recorded {
        var actions: [String] = []
        var sent: [String] = []
    }
    private func model(screen: Bool = true) -> (WispMenuModel, Recorded) {
        let m = WispMenuModel()
        let r = Recorded()
        m.assistant = WispAssistant(ready: true, brain: "B", cloud: false, screen: screen)
        m.target = target
        m.sendAssistant = { id, kind in r.actions.append("\(id):\(kind)") }
        m.send = { kind, value in r.sent.append("\(kind):\(value ?? "-")") }
        return (m, r)
    }

    private final class TaskLog {
        var started: [String] = []
        var confirmed: [String] = []
    }
    private func taskModel(tools: Bool = true, screen: Bool = true) -> (WispMenuModel, Recorded, TaskLog) {
        let (m, r) = model(screen: screen)
        m.assistant = WispAssistant(ready: true, brain: "B", cloud: false, screen: screen, tools: tools)
        let log = TaskLog()
        m.onTask = { id, text, kind, _ in log.started.append("\(id):\(kind):\(text)") }
        m.sendConfirm = { id, call, allow in log.confirmed.append("\(id):\(call):\(allow)") }
        return (m, r, log)
    }
    @Test func aTaskNeedsToolsAndRunsOneAtATime() {
        let (off, _, offLog) = taskModel(tools: false)
        off.taskText = "tidy my notes"
        #expect(!off.canStartTask && off.taskBlocker.contains("Turn on tools"))
        off.startTask()
        #expect(offLog.started.isEmpty && off.tasks.isEmpty)
        let (m, r, log) = taskModel()
        m.taskText = "list my windows"
        #expect(m.canStartTask && m.taskBlocker.isEmpty)
        m.startTask()
        #expect(log.started == ["500000:task:list my windows"])
        #expect(m.taskText.isEmpty && m.tasks.count == 1 && m.runningTask?.id == 500_000)
        m.taskText = "second"
        #expect(!m.canStartTask && m.taskBlocker.contains("One task runs at a time"))
        m.stopTask(500_000)
        #expect(r.actions == ["500000:stop"])
        m.showAnswer(id: 500_000, state: .error, text: "Stopped.")
        #expect(m.runningTask == nil && m.canStartTask)
    }
    @Test func aWatchNeedsTheScreenOptionAndTheWindowItWatches() {
        let (m, _, log) = taskModel(screen: false)
        m.taskKind = .watch
        m.taskText = "tell me when the build is done"
        #expect(!m.canStartTask && m.taskBlocker.contains("reads text on your screen"))
        let (ok, _, okLog) = taskModel()
        ok.taskKind = .watch
        ok.taskText = "tell me when the build is done"
        ok.target = AssistantTarget()
        #expect(!ok.canStartTask && ok.taskBlocker.contains("from the window you want to watch"))
        ok.target = AssistantTarget(app: "com.apple.mail", pid: 42)
        ok.startTask()
        #expect(okLog.started == ["500000:watch:tell me when the build is done"])
        #expect(log.started.isEmpty)
    }
    @Test func aTaskShowsItsStepsStatusConfirmationAndResult() {
        let (m, _, log) = taskModel()
        m.taskText = "copy my plan"
        m.startTask()
        let id = 500_000
        m.addStep(id: id, "Reading the selected text")
        m.showAnswer(id: id, state: .streaming, text: "Watching. Looked 3 times")
        m.askConfirm(id: id, call: 2, title: "Copy this text?", detail: "plan", warning: nil)
        #expect(m.pendingConfirm && m.tasks[0].steps == ["Reading the selected text"] && m.working)
        m.answerConfirm(id: id, allow: true)
        #expect(log.confirmed == ["500000:2:true"] && !m.pendingConfirm)
        m.visible = false
        m.showAnswer(id: id, state: .done, text: "Copied your plan.")
        #expect(m.unseen && !m.unseenFailed && !m.working && m.tasks[0].result == "Copied your plan.")
        m.insertTask(id)
        m.copyTask(id)
    }
    @Test func aFailedTaskWhileClosedIsMarkedFailedAndTheChatIsUntouched() {
        let (m, r, _) = taskModel()
        m.taskText = "x task"
        m.startTask()
        m.showAnswer(id: 500_000, state: .error, text: "The task stopped after 10 minutes.")
        #expect(m.unseen && m.unseenFailed)
        m.visible = true
        #expect(!m.unseen && !m.unseenFailed)
        #expect(m.turns.isEmpty && !m.busy, "the chat does not see tasks")
        #expect(r.sent.contains("panel_state:open"))
        m.visible = false
        #expect(r.sent.last == "panel_state:closed")
    }
    @Test func theTaskListIsBounded() {
        let (m, _, _) = taskModel()
        for n in 0..<(WispMenuModel.maxTasks + 4) {
            m.taskText = "job \(n)"
            m.startTask()
            m.showAnswer(id: 500_000 + n, state: .done, text: "ok")
        }
        #expect(m.tasks.count == WispMenuModel.maxTasks)
        m.taskText = String(repeating: "a", count: 2_000)
        m.startTask()
        #expect(m.tasks.last?.text.count == WispMenuModel.maxTaskChars)
    }
    @Test func aWatchReadsOnlyAVisibleWindowOfAnAppThatIsNotQuiet() {
        let own: Set<String> = ["dev.bob.assistant"]
        let quiet: Set<String> = ["com.1password.1password"]
        func may(_ bundle: String?, _ pid: pid_t, onScreen: [pid_t]) -> Bool {
            WatchGuard.mayRead(bundle: bundle, pid: pid, exclude: quiet, own: own, onScreen: onScreen)
        }
        #expect(may("com.apple.mail", 10, onScreen: [3, 10]))
        #expect(!may("com.apple.mail", 10, onScreen: [3]), "minimized, closed or on another Space")
        #expect(!may("com.1password.1password", 11, onScreen: [11]), "a quiet app is never read")
        #expect(!may("dev.bob.assistant", 12, onScreen: [12]), "BOB itself is never read")
        #expect(!may(nil, 13, onScreen: [13]))
    }
}
