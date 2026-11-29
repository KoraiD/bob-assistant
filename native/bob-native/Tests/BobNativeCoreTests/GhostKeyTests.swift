import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
@testable import BobNativeCore

/// Remappable Ghost keys (protocol v6). The defaults are covered in `KeyDecisionTests`.
@Suite("Ghost key bindings")
struct GhostKeyTests {
    private static let optionTab = KeyBinding(keyCode: 48, option: true)
    private static let f5 = KeyBinding(keyCode: 96)
    private static let remapped = GhostKeyBindings(
        acceptWord: optionTab, acceptAll: KeyBinding(keyCode: 48, shift: true, option: true), dismiss: f5)

    @Test func aRemappedKeyIsSwallowedOnlyOnTheExactModifiers() {
        let b = Self.remapped
        #expect(KeyDecision.decide(keyCode: 48, flags: .maskAlternate, capturing: true, bindings: b) == .swallow(.tab))
        #expect(KeyDecision.decide(keyCode: 48, flags: [.maskAlternate, .maskShift], capturing: true, bindings: b)
            == .swallow(.shiftTab))
        // F5 carries the Fn flag on a Mac keyboard; it still matches.
        #expect(KeyDecision.decide(keyCode: 96, flags: .maskSecondaryFn, capturing: true, bindings: b) == .swallow(.escape))
        #expect(KeyDecision.decide(keyCode: 96, flags: [], capturing: true, bindings: b) == .swallow(.escape))
        // Caps Lock does not change the match.
        #expect(KeyDecision.decide(keyCode: 48, flags: [.maskAlternate, .maskAlphaShift], capturing: true, bindings: b)
            == .swallow(.tab))
    }

    @Test func theOldDefaultKeysPassOnceTheyAreRemapped() {
        let b = Self.remapped
        #expect(KeyDecision.decide(keyCode: 48, flags: [], capturing: true, bindings: b) == .pass)
        #expect(KeyDecision.decide(keyCode: 48, flags: .maskShift, capturing: true, bindings: b) == .pass)
        #expect(KeyDecision.decide(keyCode: 53, flags: [], capturing: true, bindings: b) == .pass)
    }

    @Test func exactMatchRefusesNearMisses() {
        let b = GhostKeyBindings.defaults
        // Cmd+Tab, Cmd+Shift+Tab, Ctrl+Tab and Option+Esc are not the Tab bindings.
        for flags: CGEventFlags in [.maskCommand, [.maskCommand, .maskShift], .maskControl, .maskAlternate] {
            #expect(KeyDecision.decide(keyCode: 48, flags: flags, capturing: true, bindings: b) == .pass)
            #expect(KeyDecision.decide(keyCode: 53, flags: flags, capturing: true, bindings: b) == .pass)
        }
        // A bound Option+Tab does not catch Option+Shift+Tab or plain Tab.
        let only = GhostKeyBindings(acceptWord: Self.optionTab)
        #expect(KeyDecision.decide(keyCode: 48, flags: [.maskAlternate, .maskShift], capturing: true, bindings: only) == .pass)
        #expect(KeyDecision.decide(keyCode: 48, flags: [], capturing: true, bindings: only) == .pass)
        // Fn on a key that is not a function key is another shortcut.
        #expect(KeyDecision.decide(keyCode: 48, flags: .maskSecondaryFn, capturing: true, bindings: b) == .pass)
    }

    @Test func aDisabledRoleNeverSwallows() {
        let b = GhostKeyBindings()
        for code: Int64 in [48, 53, 96] {
            for flags: CGEventFlags in [[], .maskShift, .maskAlternate] {
                #expect(KeyDecision.decide(keyCode: code, flags: flags, capturing: true, bindings: b) == .pass)
            }
        }
        // Only the dismiss role off: Tab still works, Esc passes.
        let noDismiss = GhostKeyBindings(
            acceptWord: GhostKeyBindings.defaults.acceptWord, acceptAll: GhostKeyBindings.defaults.acceptAll, dismiss: nil)
        #expect(KeyDecision.decide(keyCode: 48, flags: [], capturing: true, bindings: noDismiss) == .swallow(.tab))
        #expect(KeyDecision.decide(keyCode: 53, flags: [], capturing: true, bindings: noDismiss) == .pass)
    }

    @Test func nothingIsSwallowedWithoutACapturingChipOrForSyntheticEvents() {
        let b = Self.remapped
        #expect(KeyDecision.decide(keyCode: 96, flags: [], capturing: false, bindings: b) == .pass)
        #expect(KeyDecision.decide(keyCode: 96, flags: [], capturing: true, synthetic: true, bindings: b) == .pass)
    }

    @Test func theMenuKeepsPrecedenceWhileItIsOpen() {
        // Esc dismisses the Ghost chip by default, but with the menu open it closes the menu.
        let d = KeyDecision.decide(keyCode: 53, flags: [], capturing: true, menuOpen: true, bindings: .defaults)
        #expect(d == .menu(.escape))
        // A remapped F5 is not a menu key: it passes while the menu is open.
        #expect(KeyDecision.decide(keyCode: 96, flags: [], capturing: true, menuOpen: true, bindings: Self.remapped) == .pass)
    }

    @Test func shiftPlusALetterIsNeverSwallowedByAnyRealisticBinding() {
        var rng = SeededGenerator(seed: 11)
        let b = Self.remapped
        let mods: [CGEventFlags] = [.maskShift, .maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn, .maskAlphaShift]
        for _ in 0..<2000 {
            let code = Int64.random(in: 0...127, using: &rng)
            var flags: CGEventFlags = []
            for m in mods where Bool.random(using: &rng) { flags.insert(m) }
            if case .swallow = KeyDecision.decide(keyCode: code, flags: flags, capturing: true, bindings: b) {
                #expect([48, 96].contains(code))
            }
        }
        // Letters (A is 0) with Shift pass.
        #expect(KeyDecision.decide(keyCode: 0, flags: .maskShift, capturing: true, bindings: b) == .pass)
    }

    @Test func bindingsComeFromTheWireForm() {
        #expect(KeyBinding(Hotkey(keyCode: 48, modifiers: ["shift"])) == KeyBinding(keyCode: 48, shift: true))
        #expect(KeyBinding(Hotkey(keyCode: 48, modifiers: ["Option", "ctrl"])) == KeyBinding(keyCode: 48, ctrl: true, option: true))
        #expect(KeyBinding(Hotkey(keyCode: 48, modifiers: ["hyper"])) == nil)
        #expect(KeyBinding(Hotkey(keyCode: 999, modifiers: [])) == nil)
        let b = GhostKeyBindings(acceptWord: Hotkey(keyCode: 48, modifiers: []), acceptAll: nil, dismiss: Hotkey(keyCode: 53, modifiers: []))
        #expect(b.acceptAll == nil)
        #expect(b.acceptWord == GhostKeyBindings.defaults.acceptWord)
    }

    @Test func postKeyFallsBackToTheDefaultWhenARoleIsOff() {
        let none = GhostKeyBindings()
        #expect(none.binding(for: .tab) == GhostKeyBindings.defaults.acceptWord)
        #expect(none.binding(for: .shiftTab) == GhostKeyBindings.defaults.acceptAll)
        #expect(none.binding(for: .escape) == GhostKeyBindings.defaults.dismiss)
        let b = Self.remapped
        #expect(b.binding(for: .tab) == Self.optionTab)
        #expect(b.binding(for: .tab).cgFlags == .maskAlternate)
        #expect(b.binding(for: .shiftTab).cgFlags == [.maskShift, .maskAlternate])
        #expect(b.binding(for: .escape).keyCode == 96)
    }

    @Test func aBoundKeyCountsAsAnEditThatMovesTheCaret() {
        // Default: Tab is "other". A remapped F5 that is not swallowed (wrong modifiers) is "other" too.
        let result = EditDecision.classify(keyCode: 96, flags: .maskShift, text: "", bindings: Self.remapped)
        #expect(result?.0 == .other)
        #expect(EditDecision.classify(keyCode: 96, flags: .maskShift, text: "") == nil)
    }

    @Test func theKeyTapStoresAndReturnsTheBindings() {
        let tap = KeyTap()
        #expect(tap.currentBindings == .defaults)
        tap.setBindings(Self.remapped)
        #expect(tap.currentBindings == Self.remapped)
    }

    @Test func protocolRoundTripsSetGhostKeysAndANullHotkey() throws {
        let line = #"{"type":"set_ghost_keys","accept_word":{"key_code":48,"modifiers":["option"]},"accept_all":null,"dismiss":null}"#
        let command = try ProtocolCodec.decodeCommand(line)
        #expect(command == .setGhostKeys(acceptWord: Hotkey(keyCode: 48, modifiers: ["option"]), acceptAll: nil, dismiss: nil))
        #expect(try ProtocolCodec.decodeCommand(#"{"type":"set_hotkey","hotkey":null}"#) == .setHotkey(nil))
        #expect(try ProtocolCodec.decodeCommand(#"{"type":"set_hotkey"}"#) == .setHotkey(nil))
        let again = try ProtocolCodec.encodeLine(command)
        #expect(jsonEqual(again, Data(line.utf8)))
    }

    @Test func turningTheSelectionHotkeyOffFreesItsKey() {
        let center = HotkeyCenter()
        let hotkey = Hotkey(keyCode: kVK_ANSI_F, modifiers: ["control", "option", "cmd"])
        #expect(center.register(hotkey, slot: .selection))
        center.unregister(.selection)
        // The key is free again: a second center can take it, and unregistering twice is harmless.
        let other = HotkeyCenter()
        #expect(other.register(hotkey, slot: .selection))
        other.unregister(.selection)
        center.unregister(.selection)
    }
}
