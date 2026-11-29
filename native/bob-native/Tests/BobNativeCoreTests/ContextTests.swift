import CoreGraphics
import Foundation
import Testing
@testable import BobNativeCore

@Suite("TextWindow.afterCaret")
struct AfterCaretTests {
    @Test func returnsTheTextAfterTheCaretOrSelection() {
        #expect(TextWindow.afterCaret(value: "Hello world", caretUTF16: 5) == " world")
        #expect(TextWindow.afterCaret(value: "Hello world", caretUTF16: 0, selectionUTF16: 6) == "world")
    }

    @Test func clampsAndBounds() {
        #expect(TextWindow.afterCaret(value: "abc", caretUTF16: 99) == "")
        #expect(TextWindow.afterCaret(value: "abc", caretUTF16: -3) == "abc")
        #expect(TextWindow.afterCaret(value: "0123456789", caretUTF16: 2, maxChars: 3) == "234")
        #expect(TextWindow.afterCaret(value: "abc", caretUTF16: 0, maxChars: 0) == "")
    }

    @Test func neverSplitsAGraphemeCluster() {
        let family = "👨‍👩‍👧"
        #expect(TextWindow.afterCaret(value: "x" + family + "y", caretUTF16: 1, maxChars: 1) == family)
    }
}

@Suite("ScreenTextLayout")
struct ScreenTextLayoutTests {
    typealias Line = ScreenTextLayout.Line

    @Test func readsTopToBottomThenLeftToRight() {
        // Vision boxes use a bottom-left origin: larger y is higher on screen.
        let lines = [
            Line(text: "second row right", box: CGRect(x: 0.6, y: 0.50, width: 0.3, height: 0.04)),
            Line(text: "first row", box: CGRect(x: 0.1, y: 0.80, width: 0.3, height: 0.04)),
            Line(text: "second row left", box: CGRect(x: 0.1, y: 0.505, width: 0.3, height: 0.04)),
            Line(text: "   ", box: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04)),
        ]
        #expect(ScreenTextLayout.join(lines) == "first row\nsecond row left\nsecond row right")
    }

    @Test func capsAtALineBoundary() {
        let lines = (0..<10).map { i in
            Line(text: "line \(i)", box: CGRect(x: 0, y: 0.9 - Double(i) * 0.05, width: 0.2, height: 0.02))
        }
        let out = ScreenTextLayout.join(lines, maxChars: 20)
        #expect(out == "line 0\nline 1\nline 2")
        #expect(ScreenTextLayout.join([Line(text: String(repeating: "x", count: 50), box: .zero)], maxChars: 8) == "xxxxxxxx")
    }

    @Test func resultNeverExceedsTheLimitForRandomInput() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let n = Int.random(in: 0..<30, using: &rng)
            let lines = (0..<n).map { _ in
                Line(text: String(repeating: "a", count: Int.random(in: 0..<40, using: &rng)),
                     box: CGRect(x: .random(in: 0..<1, using: &rng), y: .random(in: 0..<1, using: &rng), width: 0.1, height: 0.02))
            }
            let limit = Int.random(in: 1..<200, using: &rng)
            #expect(ScreenTextLayout.join(lines, maxChars: limit).count <= limit)
        }
    }
}

@Suite("CapturePolicy")
struct CapturePolicyTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func accessibilityOnlyNeverCaptures() {
        let p = CapturePolicy()
        #expect(!p.shouldCapture(appBundleId: "com.apple.mail", windowTitle: "Inbox", secure: false, now: t0))
    }

    @Test func capturesOnChangeAndThenThrottles() {
        var p = CapturePolicy()
        p.scope = .activeWindow
        #expect(p.shouldCapture(appBundleId: "com.apple.mail", windowTitle: "Inbox", secure: false, now: t0))
        p.didCapture(appBundleId: "com.apple.mail", windowTitle: "Inbox", at: t0)
        #expect(!p.shouldCapture(appBundleId: "com.apple.mail", windowTitle: "Inbox", secure: false, now: t0 + 1))
        #expect(p.shouldCapture(appBundleId: "com.apple.mail", windowTitle: "Re: Dinner", secure: false, now: t0 + 1))
        #expect(p.shouldCapture(appBundleId: "com.apple.mail", windowTitle: "Inbox", secure: false,
                                now: t0 + CapturePolicy.minInterval))
    }

    @Test func neverCapturesSecureFieldsOrExcludedApps() {
        var p = CapturePolicy()
        p.scope = .allScreens
        p.exclude = ["com.1password.1password"]
        #expect(!p.shouldCapture(appBundleId: "com.apple.mail", windowTitle: nil, secure: true, now: t0))
        #expect(!p.shouldCapture(appBundleId: "com.1password.1password", windowTitle: nil, secure: false, now: t0))
        #expect(!p.shouldCapture(appBundleId: "", windowTitle: nil, secure: false, now: t0))
    }

    @Test func ownAppsAreAlwaysExcluded() {
        let s = ScreenContext()
        s.configure(scope: .allScreens, exclude: [])
        #expect(s.policy.exclude.contains("dev.bob.assistant"))
        #expect(s.policy.exclude.contains("dev.bob.assistant.native"))
    }
}

/// Code review GT-12: an app whose Accessibility was not ready when it came to the front is tried again.
@Suite("AttachRetry")
struct AttachRetryTests {
    @Test func retriesUntilBothTheAppAndAFieldAreObserved() {
        #expect(AttachRetry.needed(appSubscribed: false, elementObserved: true))
        #expect(AttachRetry.needed(appSubscribed: true, elementObserved: false))
        #expect(!AttachRetry.needed(appSubscribed: true, elementObserved: true))
    }
    @Test func delaysGrowAndStopWithinTenSeconds() {
        let d = AttachRetry.delaysMs
        #expect(zip(d, d.dropFirst()).allSatisfy { $0 < $1 })
        #expect(d.reduce(0, +) < 10_000)
    }
    @Test func alreadyRegisteredCountsAsSubscribed() {
        #expect(AttachRetry.subscribed(.success))
        #expect(AttachRetry.subscribed(.notificationAlreadyRegistered))
        #expect(!AttachRetry.subscribed(.cannotComplete))
        #expect(!AttachRetry.subscribed(.apiDisabled))
    }
}

/// Code review SEC-10: notification banners, password prompts and the login window are never captured.
@Suite("Screen capture exclusions")
struct ScreenExclusionTests {
    @Test func systemSurfacesAndBobAreAlwaysExcluded() {
        let ex = ScreenContext.excluded(quietApps: ["com.apple.Terminal"])
        for id in ["com.apple.notificationcenterui", "com.apple.SecurityAgent", "com.apple.loginwindow",
                   "com.apple.UserNotificationCenter", "dev.bob.assistant", "dev.bob.assistant.native",
                   "com.apple.Terminal"] {
            #expect(ex.contains(id), "\(id)")
        }
        var policy = CapturePolicy()
        policy.scope = .allScreens
        policy.exclude = ex
        #expect(!policy.shouldCapture(appBundleId: "com.apple.notificationcenterui", windowTitle: nil, secure: false, now: Date()))
        #expect(policy.shouldCapture(appBundleId: "com.apple.mail", windowTitle: nil, secure: false, now: Date()))
    }
}

/// Code review TEST-06: the privacy decisions of the helper runtime, without the OS.
@Suite("Helper decisions")
struct HelperDecisionTests {
    @Test func aPasswordFieldGetsAFocusNoteAndAnEmptyTextStateOnly() {
        let p = SnapshotPlan.make(reason: .focusChanged, editable: true, secure: true, selectionLen: 0)
        #expect(p == SnapshotPlan(sendFocus: true, sendTextState: true, checkTypo: false, sendContext: false,
                                  offerScreenCapture: false))
    }
    @Test func aFieldThatIsNotEditableGetsOnlyTheFocusNote() {
        let p = SnapshotPlan.make(reason: .appActivated, editable: false, secure: false, selectionLen: nil)
        #expect(p == SnapshotPlan(sendFocus: true, sendTextState: false, checkTypo: false, sendContext: false,
                                  offerScreenCapture: false))
        // A not-editable field that claims to be secure is still not read.
        let q = SnapshotPlan.make(reason: .valueChanged, editable: false, secure: true, selectionLen: 0)
        #expect(!q.sendTextState && !q.sendContext && !q.offerScreenCapture && !q.sendFocus)
    }
    @Test func anOrdinaryFieldGetsEverythingAndTypingOnlyWithoutASelection() {
        let typing = SnapshotPlan.make(reason: .valueChanged, editable: true, secure: false, selectionLen: 0)
        #expect(typing == SnapshotPlan(sendFocus: false, sendTextState: true, checkTypo: true, sendContext: true,
                                       offerScreenCapture: true))
        #expect(!SnapshotPlan.make(reason: .selectionChanged, editable: true, secure: false, selectionLen: 5).checkTypo)
    }
    @Test func noPlanLetsAPasswordFieldReachContextOrScreenCapture() {
        let reasons: [FocusObserver.Reason] = [.appActivated, .focusChanged, .valueChanged, .selectionChanged, .settled]
        for r in reasons {
            for editable in [true, false] {
                for sel in [nil, 0, 4] as [Int?] {
                    let p = SnapshotPlan.make(reason: r, editable: editable, secure: true, selectionLen: sel)
                    #expect(!p.checkTypo && !p.sendContext && !p.offerScreenCapture, "\(r) \(editable) \(String(describing: sel))")
                }
            }
        }
    }
    @Test func aTypoFixNeedsTheWordStillBeforeTheCaretAndNoPasswordField() {
        #expect(TypoFix.applies(secure: false, beforeCaret: "We will recieve ", expected: "recieve "))
        #expect(TypoFix.applies(secure: false, beforeCaret: "We will recieve\u{a0}", expected: "recieve "))
        #expect(!TypoFix.applies(secure: false, beforeCaret: "We will recieve t", expected: "recieve "))
        #expect(!TypoFix.applies(secure: true, beforeCaret: "We will recieve ", expected: "recieve "))
        #expect(!TypoFix.applies(secure: false, beforeCaret: nil, expected: "recieve "))
        #expect(!TypoFix.applies(secure: false, beforeCaret: "anything", expected: ""), "nothing to delete")
    }
    @Test func aVoiceEditNeverReadsAPasswordFieldOrAnEmptySelection() {
        #expect(VoiceEdit.selection(secure: false, selected: "see you") == "see you")
        #expect(VoiceEdit.selection(secure: true, selected: "hunter2") == nil)
        #expect(VoiceEdit.selection(secure: false, selected: "") == nil)
        #expect(VoiceEdit.selection(secure: false, selected: nil) == nil)
        #expect(VoiceEdit.selection(secure: false, selected: String(repeating: "a", count: 50), maxChars: 10)?.count == 11)
    }
}
