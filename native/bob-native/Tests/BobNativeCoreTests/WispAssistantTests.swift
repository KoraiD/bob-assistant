import Testing
@testable import BobNativeCore

@Suite("Wisp assistant: context and model (FA-11 to FA-15)")
struct WispAssistantTests {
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

    private func model(ready: Bool = true, screen: Bool = true) -> (WispMenuModel, Recorded) {
        let m = WispMenuModel()
        m.assistant = WispAssistant(ready: ready, brain: "BOB built-in (local)", cloud: false, screen: screen)
        m.target = target
        let r = Recorded()
        m.onAsk = { id, text, chips, _ in r.asks.append("\(id):\(text):\(chips.screen ?? "-")") }
        m.sendAssistant = { id, kind in r.actions.append("\(id):\(kind)") }
        return (m, r)
    }

    final class Recorded {
        var asks: [String] = []
        var actions: [String] = []
    }

    @Test func askingNeedsAReadyBrainAndAQuestion() {
        let (m, r) = model(ready: false)
        m.question = "what is this"
        #expect(!m.canAsk)
        m.ask()
        #expect(r.asks.isEmpty && m.answer == nil)
        let (ready, r2) = model()
        ready.ask()
        #expect(r2.asks.isEmpty, "no question")
        ready.question = "what is this"
        ready.ask()
        #expect(r2.asks == ["1:what is this:-"])
        #expect(ready.answer == WispMenuModel.Answer(id: 1, state: .thinking, text: ""))
        #expect(ready.question.isEmpty)
        // One question at a time.
        ready.question = "another"
        #expect(!ready.canAsk)
    }

    @Test func answersStreamInAndOlderOnesNeverReplaceNewerOnes() {
        let (m, _) = model()
        m.question = "q"
        m.ask()
        m.showAnswer(id: 1, state: .streaming, text: "It is")
        #expect(m.answer?.text == "It is" && m.busy)
        m.showAnswer(id: 1, state: .done, text: "It is an email.")
        #expect(!m.busy && m.answer?.state == .done)
        m.question = "next"
        m.ask()
        m.showAnswer(id: 1, state: .done, text: "stale")
        #expect(m.answer?.id == 2 && m.answer?.text == "", "a late update of question 1 is ignored")
    }

    @Test func insertAndCopyOnlyAfterTheAnswerIsDone() {
        let (m, r) = model()
        m.question = "q"
        m.ask()
        m.insertAnswer()
        m.copyAnswer()
        #expect(r.actions.isEmpty)
        m.stop()
        m.showAnswer(id: 1, state: .done, text: "ok")
        m.insertAnswer()
        m.copyAnswer()
        m.stop() // not busy any more
        #expect(r.actions == ["1:stop", "1:insert", "1:copy"])
        m.showAnswer(id: 1, state: .error, text: "no")
        m.insertAnswer()
        #expect(r.actions.count == 3, "an error is never inserted")
    }

    @Test func aSpokenQuestionShowsAsThinkingWithTheCoresId() {
        let (m, _) = model()
        m.beginSpoken(id: 1_000_001)
        #expect(m.answer == WispMenuModel.Answer(id: 1_000_001, state: .thinking, text: ""))
        #expect(m.busy)
    }

    @Test func screenTextCyclesOnlyWhenTheBrainMayReadIt() {
        let (off, _) = model(screen: false)
        off.toggleChip("screen")
        #expect(off.chips.screen == nil)
        #expect(off.chipViews.first { $0.id == "screen" }?.available == false)
        let (on, _) = model()
        on.toggleChip("screen")
        #expect(on.chips.screen == "active_window")
        on.toggleChip("screen")
        #expect(on.chips.screen == "all_screens")
        on.toggleChip("screen")
        #expect(on.chips.screen == nil)
    }

    @Test func chipsShowWhatIsThere() {
        let (m, _) = model()
        let views = m.chipViews
        #expect(views.first { $0.id == "selection" }?.label == "Selection · 23 characters")
        #expect(views.first { $0.id == "selection" }?.on == true)
        m.target = AssistantTarget(app: "com.apple.mail")
        let empty = m.chipViews
        #expect(empty.filter { $0.id != "screen" }.allSatisfy { !$0.available && !$0.on })
        m.toggleChip("selection")
        #expect(!m.chips.selection)
    }
}
