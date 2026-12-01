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

    @Test func aQuestionIsTrimmedAndBounded() {
        #expect(AssistantContextBuilder.question("  hi  ") == "hi")
        #expect(AssistantContextBuilder.question(" \n ") == nil)
        #expect(AssistantContextBuilder.question(String(repeating: "q", count: 9_000))?.count == AssistantContextBuilder.maxQuestion)
        #expect(AssistantContextBuilder.chipLabel("Selection", text: "abc") == "Selection · 3 characters")
        #expect(AssistantContextBuilder.chipLabel("Selection", text: "a") == "Selection · 1 character")
        #expect(AssistantContextBuilder.chipLabel("Selection", text: nil) == "Selection")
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
        on.setScreen("all_screens")
        #expect(on.chips.screen == "all_screens")
        on.setScreen(nil)
        #expect(on.chips.screen == nil)
    }

    @Test func theAttachmentLineSaysWhatIsIncluded() {
        let (m, _) = model()
        #expect(m.attachSummary == "Includes: selected text, text around the cursor")
        m.toggleAttachment("selection")
        m.toggleAttachment("field")
        #expect(m.attachSummary == "Nothing attached")
        m.toggleAttachment("window")
        #expect(m.attachSummary == "Includes: window title")
        m.setScreen("all_screens")
        #expect(m.attachSummary == "Includes: window title, screen text (all screens)")
        let items = m.attachments
        #expect(items.first { $0.id == "selection" }?.label == "Selected text · 23 characters")
        m.target = AssistantTarget(app: "com.apple.mail")
        #expect(m.attachments.allSatisfy { !$0.available && !$0.on })
    }
}
