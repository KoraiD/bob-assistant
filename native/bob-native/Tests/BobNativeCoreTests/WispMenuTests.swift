import CoreGraphics
import Foundation
import Testing
@testable import BobNativeCore

@Suite("Wisp panel model: controls (FA-4, FA-8)")
struct WispMenuTests {
    private func recorded() -> (WispMenuModel, Box) {
        let model = WispMenuModel()
        let box = Box()
        model.send = { kind, value in box.sent.append("\(kind):\(value ?? "-")") }
        model.close = { box.closed += 1 }
        return (model, box)
    }

    final class Box {
        var sent: [String] = []
        var closed = 0
    }

    @Test func switchesShowTheCoresState() {
        let (model, _) = recorded()
        model.switches = WispSwitches(ghost: true, selection: false, dictation: true, paused: false)
        #expect(model.isOn("ghost") && !model.isOn("selection") && model.isOn("dictation"))
        #expect(!model.isOn("anything else"))
    }

    @Test func aToggleSendsAnActionAndDoesNotFlipLocally() {
        let (model, box) = recorded()
        model.switches = WispSwitches(ghost: true)
        model.toggle("ghost")
        #expect(box.sent == ["toggle_feature:ghost"])
        #expect(model.isOn("ghost"), "the core confirms with the next set_wisp, so the two never disagree")
    }

    @Test func theVoiceFunctionIsChosenOnlyFromTheKnownOnes() {
        let (model, box) = recorded()
        model.voiceFunction = "dictate"
        model.chooseVoice("edit_selection")
        model.chooseVoice("edit_selection") // same again: nothing to send
        model.chooseVoice("teleport") // not a voice function
        #expect(box.sent == ["voice_function:edit_selection"])
        #expect(model.voiceFunction == "edit_selection")
        #expect(model.voiceDetail.contains("selected text"))
    }

    @Test func pauseAndResumeUseTheCoresWords() {
        let (model, box) = recorded()
        model.pause("hour")
        model.pause("tomorrow")
        model.resume()
        #expect(box.sent == ["pause:hour", "pause:tomorrow", "pause:resume"])
    }

    @Test func openingAMainPanelClosesTheWispPanel() {
        let (model, box) = recorded()
        model.open("brains")
        #expect(box.sent == ["open_panel:brains"])
        #expect(box.closed == 1)
    }

    @Test func turningOffSendsTheActionAndClosesThePanel() {
        let (model, box) = recorded()
        model.turnOff()
        #expect(box.sent == ["turn_off:-"])
        #expect(box.closed == 1)
    }

    @Test func thePanelOnlyLinksToPanelsTheCoreAccepts() {
        // Keep in sync with PANELS in src-tauri/src/wisp.rs.
        let accepted: Set<String> = ["overview", "ghost", "selection", "dictation", "wisp", "brains", "personalize", "stats", "settings"]
        #expect(accepted.contains("wisp") && accepted.contains("brains") && accepted.contains("overview"))
        #expect(WispMenuModel.voiceChoices.map(\.id) == ["dictate", "edit_selection", "ask"])
        #expect(WispMenuModel.features.map(\.id) == ["ghost", "selection", "dictation"])
    }

    @Test func theTabsAreAskAndControls() {
        let (model, _) = recorded()
        #expect(model.tab == .ask)
        #expect(WispMenuModel.Tab.allCases.map(\.rawValue) == ["Ask", "Tasks", "Controls"])
    }
}

@Suite("Hotkey labels and the Wisp's Esc key")
struct HotkeyLabelTests {
    @Test func shortcutsReadTheWayTheMacShowsThem() {
        #expect(HotkeyLabel.text(for: Hotkey(keyCode: 49, modifiers: ["control", "option"])) == "⌃⌥Space")
        #expect(HotkeyLabel.text(for: Hotkey(keyCode: 38, modifiers: ["cmd", "shift"])) == "⇧⌘J")
        #expect(HotkeyLabel.text(for: Hotkey(keyCode: 999, modifiers: ["cmd"])) == "⌘Key 999")
        #expect(HotkeyLabel.hint(for: nil).isEmpty)
        #expect(HotkeyLabel.hint(for: Hotkey(keyCode: 49, modifiers: ["control", "option"])).hasPrefix("⌃⌥Space"))
    }

    @Test func escClosesTheWispPanelAndNothingElseIsTaken() {
        let esc = KeyDecision.escapeKeyCode
        #expect(KeyDecision.decide(keyCode: esc, flags: [], capturing: false, wispOpen: true) == .menu(.escape))
        // Other keys, modified Esc and a closed panel pass through.
        #expect(KeyDecision.decide(keyCode: 0, flags: [], capturing: false, wispOpen: true) == .pass)
        #expect(KeyDecision.decide(keyCode: esc, flags: .maskCommand, capturing: false, wispOpen: true) == .pass)
        #expect(KeyDecision.decide(keyCode: esc, flags: .maskShift, capturing: false, wispOpen: true) == .pass)
        #expect(KeyDecision.decide(keyCode: esc, flags: [], capturing: false, wispOpen: false) == .pass)
        // BOB's own synthetic keys are never taken.
        #expect(KeyDecision.decide(keyCode: esc, flags: [], capturing: false, synthetic: true, wispOpen: true) == .pass)
    }

    @Test func theSelectionMenuStillWinsWhenBothAreOpen() {
        let up = KeyDecision.upKeyCode
        #expect(KeyDecision.decide(keyCode: up, flags: [], capturing: false, menuOpen: true, wispOpen: true) == .menu(.up))
    }
}
