import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Vision

/// Orders and joins recognized text lines (pure, unit-tested).
public enum ScreenTextLayout {
    public static let defaultMaxChars = 4000

    /// A recognized line with its Vision bounding box (normalized, **bottom-left** origin).
    public struct Line: Equatable, Sendable {
        public var text: String
        public var box: CGRect
        public init(text: String, box: CGRect) {
            self.text = text
            self.box = box
        }
    }

    /// Reading order: top to bottom, then left to right among lines whose vertical centers are within
    /// half a line height of each other (same visual row). Blank lines are dropped and the result is
    /// capped at `maxChars` characters, cut at a line boundary when possible.
    public static func join(_ lines: [Line], maxChars: Int = defaultMaxChars) -> String {
        let kept = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let sorted = kept.sorted { a, b in
            let tolerance = max(min(a.box.height, b.box.height) / 2, 0.002)
            if abs(a.box.midY - b.box.midY) > tolerance { return a.box.midY > b.box.midY }
            return a.box.minX < b.box.minX
        }
        var out = ""
        for line in sorted {
            let piece = (out.isEmpty ? "" : "\n") + line.text
            if out.count + piece.count > maxChars {
                if out.isEmpty { out = String(line.text.prefix(maxChars)) }
                break
            }
            out += piece
        }
        return out
    }
}

/// When to capture (pure, unit-tested): never in Accessibility-only mode or for excluded apps; at once
/// when the app or window changes; otherwise at most every `minInterval` seconds while the user types.
public struct CapturePolicy: Sendable {
    public static let minInterval: TimeInterval = 8

    public var scope: ContextScope = .accessibility
    public var exclude: Set<String> = []
    public var lastKey: String?
    public var lastAt: Date = .distantPast

    public init() {}

    public func shouldCapture(appBundleId: String, windowTitle: String?, secure: Bool, now: Date) -> Bool {
        guard scope != .accessibility, !secure, !appBundleId.isEmpty, !exclude.contains(appBundleId) else { return false }
        let key = "\(appBundleId)\u{1}\(windowTitle ?? "")"
        return key != lastKey || now.timeIntervalSince(lastAt) >= Self.minInterval
    }

    public mutating func didCapture(appBundleId: String, windowTitle: String?, at now: Date) {
        lastKey = "\(appBundleId)\u{1}\(windowTitle ?? "")"
        lastAt = now
    }
}

/// Opt-in screen context (PC-4): one ScreenCaptureKit frame of the frontmost window or of every display,
/// then on-device Vision OCR. Needs the Screen Recording permission. Images never leave this process
/// and are never written to disk; only the recognized text is sent to the core.
/// State is only touched on the main thread (the capture task hops back with `MainActor.run`), hence
/// `@unchecked Sendable`.
public final class ScreenContext: @unchecked Sendable {
    /// BOB's own processes are never captured.
    static let ownBundleIds: Set<String> = ["dev.bob.assistant", "dev.bob.assistant.native"]
    /// System surfaces that often show codes and secrets: notification banners (2FA codes), password and
    /// Keychain prompts, the login window. Never captured, whatever the settings (code review SEC-10).
    static let systemBundleIds: Set<String> = [
        "com.apple.notificationcenterui",
        "com.apple.UserNotificationCenter",
        "com.apple.SecurityAgent",
        "com.apple.loginwindow",
    ]

    /// Everything that is never captured: the user's quiet apps, BOB, and the system surfaces above.
    public static func excluded(quietApps: [String]) -> Set<String> {
        Set(quietApps).union(ownBundleIds).union(systemBundleIds)
    }
    /// Longest side of a captured image, in pixels: enough for OCR, bounded cost.
    static let maxPixels = 2800

    public private(set) var policy = CapturePolicy()
    private var inFlight = false
    /// Called on the main thread with (scope, app bundle id, text, milliseconds).
    public var onText: ((ContextScope, String, String, Int) -> Void)?

    public init() {}

    public func configure(scope: ContextScope, exclude: [String]) {
        policy.scope = scope
        policy.exclude = Self.excluded(quietApps: exclude)
        policy.lastKey = nil  // capture fresh at the next event
    }

    public static var permitted: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system prompt (once per app; afterwards macOS only offers System Settings).
    @discardableResult
    public static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    /// Main thread. Starts a capture when the policy allows and none is running.
    public func maybeCapture(appBundleId: String, pid: pid_t, windowTitle: String?, secure: Bool) {
        let now = Date()
        guard !inFlight, policy.shouldCapture(appBundleId: appBundleId, windowTitle: windowTitle, secure: secure, now: now),
              Self.permitted else { return }
        policy.didCapture(appBundleId: appBundleId, windowTitle: windowTitle, at: now)
        inFlight = true
        let scope = policy.scope
        let exclude = policy.exclude
        Task.detached(priority: .utility) { [self] in  // lives as long as the helper
            let started = Date()
            let text = (try? await Self.capture(scope: scope, pid: pid, exclude: exclude)) ?? ""
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            await MainActor.run {
                self.inFlight = false
                // Drop results for a scope the user has turned off meanwhile.
                guard self.policy.scope == scope else { return }
                self.onText?(scope, appBundleId, text, ms)
            }
        }
    }

    // MARK: capture + OCR (background)

    static func capture(scope: ContextScope, pid: pid_t, exclude: Set<String>) async throws -> String {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        var images: [CGImage] = []
        switch scope {
        case .accessibility:
            return ""
        case .activeWindow:
            guard let windowID = frontWindowID(pid: pid),
                  let window = content.windows.first(where: { $0.windowID == windowID }) else { return "" }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            images.append(try await shot(filter))
        case .allScreens:
            let excluded = content.applications.filter { exclude.contains($0.bundleIdentifier) }
            for display in content.displays {
                let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
                images.append(try await shot(filter))
            }
        }
        return images.map { recognize($0) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            .prefix(ScreenTextLayout.defaultMaxChars).description
    }

    /// The frontmost normal-layer window of `pid` (CGWindowList is ordered front to back).
    static func frontWindowID(pid: pid_t) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        let match = list.first {
            ($0[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
        }
        return (match?[kCGWindowNumber as String] as? Int).map(CGWindowID.init)
    }

    static func shot(_ filter: SCContentFilter, maxPixels: Int = ScreenContext.maxPixels) async throws -> CGImage {
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        var width = filter.contentRect.width * scale
        var height = filter.contentRect.height * scale
        let longest = max(width, height)
        if longest > CGFloat(maxPixels) {
            let k = CGFloat(maxPixels) / longest
            width *= k
            height *= k
        }
        config.width = max(Int(width), 1)
        config.height = max(Int(height), 1)
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    static func recognize(_ image: CGImage, maxChars: Int = ScreenTextLayout.defaultMaxChars) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return ""
        }
        let lines = (request.results ?? []).compactMap { obs -> ScreenTextLayout.Line? in
            guard let top = obs.topCandidates(1).first else { return nil }
            return ScreenTextLayout.Line(text: top.string, box: obs.boundingBox)
        }
        return ScreenTextLayout.join(lines, maxChars: maxChars)
    }

    // MARK: the assistant's capture

    /// The most text one assistant capture returns; the core shortens it to what the brain can take.
    public static let assistantMaxChars = 24_000
    /// Windows read for "all windows", front to back.
    public static let assistantMaxWindows = 6
    /// Wider than the Ghost Text capture: a window's own text is small on a big display.
    static let assistantPixels = 3600

    /// How much text each window gets (pure, unit-tested): the front window gets up to half the budget, the rest
    /// share what is left, never less than `floor` characters unless the budget is gone.
    public static func windowBudgets(count: Int, total: Int, floor: Int = 2_000) -> [Int] {
        guard count > 0 else { return [] }
        var remaining = total
        var out: [Int] = []
        for i in 0..<count {
            let left = count - i
            let share = i == 0 && count > 1 ? total / 2 : max(remaining / left, min(floor, remaining))
            let take = min(max(share, 0), remaining)
            out.append(take)
            remaining -= take
        }
        return out
    }

    /// Window ids from front to back (CGWindowList is ordered that way).
    static func frontToBackIDs() -> [CGWindowID] {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        return list.compactMap { ($0[kCGWindowNumber as String] as? Int).map(CGWindowID.init) }
    }

    /// Text for the assistant: the content of the windows the user is working in, front first, with a header per
    /// window. It reads each window itself (not the whole display), so the menu bar, the Dock and the desktop never
    /// take the budget, and a window that is covered by another is still read. Quiet apps, BOB and the system
    /// surfaces are skipped. `activeWindow`: the window of `pid` (else the front one). `allScreens`: up to
    /// `assistantMaxWindows` windows.
    static func assistantCapture(scope: ContextScope, pid: pid_t, exclude: Set<String>) async throws -> String {
        guard scope != .accessibility else { return "" }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let order = frontToBackIDs()
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        var windows = content.windows.filter {
            $0.windowLayer == 0 && $0.frame.width >= 200 && $0.frame.height >= 120
                && !exclude.contains($0.owningApplication?.bundleIdentifier ?? "")
        }
        windows.sort { (rank[$0.windowID] ?? Int.max) < (rank[$1.windowID] ?? Int.max) }
        var chosen: [SCWindow]
        let total: Int
        if scope == .activeWindow {
            let mine = windows.first { $0.owningApplication?.processID == pid }
            chosen = (mine ?? windows.first).map { [$0] } ?? []
            total = 12_000
        } else {
            chosen = Array(windows.prefix(assistantMaxWindows))
            total = assistantMaxChars
        }
        let budgets = windowBudgets(count: chosen.count, total: total)
        var out: [String] = []
        for (window, budget) in zip(chosen, budgets) where budget > 0 {
            let image = try await shot(SCContentFilter(desktopIndependentWindow: window), maxPixels: assistantPixels)
            let text = recognize(image, maxChars: budget)
            guard !text.isEmpty else { continue }
            let app = window.owningApplication?.applicationName ?? "App"
            let title = (window.title ?? "").prefix(80)
            out.append("### \(app)\(title.isEmpty ? "" : " · \(title)")\n\(text)")
        }
        return out.joined(separator: "\n\n")
    }
}
