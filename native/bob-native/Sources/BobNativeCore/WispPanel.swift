import AppKit
import QuartzCore

/// Draws what the dictation orb draws. Two implementations: `OrbPanel` (the default) and `WispPanel` (when the
/// Wisp is on, spec `floating-assistant` FA-10). The helper holds one of them at a time.
public protocol StatusSurface: AnyObject {
    func show(_ state: OrbState, text: String?, caretAX: Rect?)
    func setLevel(_ level: Float)
    func hideOrb()
}

extension OrbPanel: StatusSurface {}

/// What the assistant is doing, shown on the ghost while the panel is closed.
public enum WispTask: Equatable, Sendable {
    case none
    /// A question is being answered: the ring turns.
    case working
    /// An answer is waiting: a green dot.
    case ready
    /// The last question failed: an orange dot.
    case failed
    /// The assistant waits for the user's yes or no: an orange dot and the ring.
    case attention
}

/// Stable id of a display, the same for the whole run of the helper.
public enum DisplayIdentity {
    public static func id(of screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number.map { String($0.uint32Value) } ?? "main"
    }
    public static func current() -> [DisplayFrame] {
        NSScreen.screens.map { DisplayFrame(id: id(of: $0), frame: $0.visibleFrame) }
    }
}

/// The ghost view: draws the circle and tells the panel about clicks and drags.
final class WispGhostView: NSView {
    var onPress: (() -> Void)?
    var onDrag: ((CGPoint) -> Void)?
    var onRelease: ((Bool) -> Void)?
    /// The pointer entered or left the ghost (shows the close badge).
    var onHover: ((Bool) -> Void)?
    private var downAt: CGPoint = .zero
    private var panelOriginAtDown: CGPoint = .zero
    private var dragged = false
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        downAt = NSEvent.mouseLocation
        panelOriginAtDown = window?.frame.origin ?? .zero
        dragged = false
        onPress?()
    }
    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        let dx = now.x - downAt.x
        let dy = now.y - downAt.y
        if !dragged && (dx * dx + dy * dy).squareRoot() < 4 { return }
        dragged = true
        onDrag?(CGPoint(x: panelOriginAtDown.x + dx, y: panelOriginAtDown.y + dy))
    }
    override func mouseUp(with event: NSEvent) { onRelease?(dragged) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

/// The Wisp's ghost (FA-2 to FA-7): a small floating ghost above other apps, on every Space and over full-screen
/// apps. It is a non-activating panel, so clicking it never takes keyboard focus from the app you are typing in.
/// It shows the same states as the dictation orb. Nothing animates while it is idle (no timers, FA-23).
public final class WispPanel: NSPanel, StatusSurface {
    private let circle = CALayer()
    private let ring = CAShapeLayer()
    private let face = CATextLayer()
    private let ghostView = WispGhostView()
    private let bubble = WispBubble()
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    public private(set) var state: OrbState = .hidden
    private let closeBadge = WispCloseBadge()
    private let taskDot = CALayer()
    private var task: WispTask = .none
    /// The close badge was clicked: turn the Wisp off.
    public var onClose: (() -> Void)?
    /// A click that was not a drag.
    public var onClick: (() -> Void)?
    /// The ghost came to rest: its display-relative position, to be remembered.
    public var onMoved: ((WispPosition) -> Void)?
    private var positions: [WispPosition] = []
    private var enabled = false

    public init() {
        let size = WispLayout.ghostSize
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ghostView.wantsLayer = true
        ghostView.frame = NSRect(origin: .zero, size: size)
        circle.frame = CGRect(x: 4, y: 4, width: size.width - 8, height: size.height - 8)
        circle.cornerRadius = (size.width - 8) / 2
        circle.backgroundColor = Palette.midnight.withAlphaComponent(0.92).cgColor
        circle.borderWidth = 2
        circle.borderColor = Palette.ectoplasm.cgColor
        circle.shadowColor = Palette.ectoplasm.cgColor
        circle.shadowRadius = 7
        circle.shadowOpacity = 0.55
        circle.shadowOffset = .zero
        ring.frame = CGRect(origin: .zero, size: size)
        ring.path = CGPath(ellipseIn: CGRect(x: 2, y: 2, width: size.width - 4, height: size.height - 4), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = Palette.ectoplasm.cgColor
        ring.lineWidth = 2
        ring.strokeEnd = 0.3
        ring.lineCap = .round
        ring.isHidden = true
        face.string = "👻"
        face.fontSize = 22
        face.alignmentMode = .center
        face.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        face.frame = CGRect(x: 0, y: (size.height - 28) / 2, width: size.width, height: 28)
        ghostView.layer?.addSublayer(circle)
        ghostView.layer?.addSublayer(ring)
        ghostView.layer?.addSublayer(face)
        taskDot.frame = CGRect(x: 2, y: size.height - 16, width: 12, height: 12)
        taskDot.cornerRadius = 6
        taskDot.borderWidth = 2
        taskDot.borderColor = Palette.midnight.cgColor
        taskDot.isHidden = true
        ghostView.layer?.addSublayer(taskDot)
        contentView = ghostView
        closeBadge.frame = NSRect(x: size.width - WispCloseBadge.diameter - 1, y: size.height - WispCloseBadge.diameter - 1,
                                  width: WispCloseBadge.diameter, height: WispCloseBadge.diameter)
        closeBadge.onClick = { [weak self] in self?.onClose?() }
        closeBadge.isHidden = true
        ghostView.addSubview(closeBadge)
        ghostView.onHover = { [weak self] inside in self?.closeBadge.isHidden = !inside }
        ghostView.onDrag = { [weak self] origin in self?.dragTo(origin) }
        ghostView.onRelease = { [weak self] dragged in self?.released(dragged: dragged) }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.keepOnADisplay()
        }
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    /// Apply the core's `set_wisp`: show or remove the ghost, and place it.
    public func configure(enabled: Bool, hideForSharing: Bool, positions: [WispPosition]) {
        self.enabled = enabled
        self.positions = positions
        sharingType = hideForSharing ? .none : .readOnly
        guard enabled else {
            bubble.hideBubble()
            state = .hidden
            resetLook()
            orderOut(nil)
            return
        }
        if !isVisible, let placed = WispLayout.restore(saved: positions, displays: DisplayIdentity.current()) {
            setFrameOrigin(placed.origin)
        }
        orderFrontRegardless()
    }

    /// The ghost's frame in AppKit coordinates (the panel opens next to it).
    public var ghostFrame: CGRect { frame }

    // MARK: StatusSurface

    public func show(_ state: OrbState, text: String?, caretAX: Rect?) {
        guard enabled else { return }
        self.state = state
        guard state != .hidden else {
            resetLook()
            bubble.hideBubble()
            return
        }
        let color: NSColor = state == .error ? Palette.pumpkin : Palette.ectoplasm
        circle.borderColor = color.cgColor
        circle.shadowColor = color.cgColor
        ring.strokeColor = color.cgColor
        ring.removeAllAnimations()
        circle.removeAllAnimations()
        ring.isHidden = state != .thinking
        if state == .thinking && !reduceMotion {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = 0.9
            spin.repeatCount = .infinity
            ring.add(spin, forKey: "spin")
        }
        if state == .done && !reduceMotion {
            let pop = CABasicAnimation(keyPath: "transform.scale")
            pop.fromValue = 1.25
            pop.toValue = 1
            pop.duration = 0.25
            circle.add(pop, forKey: "pop")
        }
        face.string = state == .done ? "✓" : state == .error ? "!" : "👻"
        if state == .error, let text, !text.isEmpty {
            bubble.show(text, beside: frame, in: DisplayIdentity.current())
        } else {
            bubble.hideBubble()
        }
        orderFrontRegardless()
    }

    public func setLevel(_ level: Float) {
        guard state == .listening else { return }
        let scale = reduceMotion ? 1 : 1 + CGFloat(level) * 0.2
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.08)
        circle.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        circle.shadowRadius = 6 + CGFloat(level) * 14
        CATransaction.commit()
    }

    /// Back to the idle look; the ghost itself stays on screen.
    public func hideOrb() {
        state = .hidden
        resetLook()
        bubble.hideBubble()
    }

    private func resetLook() {
        ring.removeAllAnimations()
        circle.removeAllAnimations()
        ring.isHidden = true
        circle.setAffineTransform(.identity)
        circle.borderColor = Palette.ectoplasm.cgColor
        circle.shadowColor = Palette.ectoplasm.cgColor
        circle.shadowRadius = 7
        face.string = "👻"
        applyTaskLook()
    }

    /// Show what the assistant is doing. A dictation state on the ghost wins while it lasts.
    public func setTask(_ task: WispTask) {
        guard task != self.task else { return }
        self.task = task
        if state == .hidden { applyTaskLook() }
    }

    /// Idle look: a turning ring while a question is being answered, a dot when an answer waits.
    private func applyTaskLook() {
        ring.removeAllAnimations()
        ring.isHidden = task != .working && task != .attention
        ring.strokeColor = Palette.ectoplasm.cgColor
        if task == .attention { ring.strokeColor = Palette.pumpkin.cgColor }
        if task == .working && !reduceMotion {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = 1.4
            spin.repeatCount = .infinity
            ring.add(spin, forKey: "spin")
        }
        switch task {
        case .ready:
            taskDot.backgroundColor = Palette.ectoplasm.cgColor
            taskDot.isHidden = false
        case .failed, .attention:
            taskDot.backgroundColor = Palette.pumpkin.cgColor
            taskDot.isHidden = false
        default:
            taskDot.isHidden = true
        }
    }

    // MARK: dragging

    private func dragTo(_ origin: CGPoint) {
        setFrameOrigin(origin)
        bubble.hideBubble()
    }

    private func released(dragged: Bool) {
        guard dragged else { onClick?(); return }
        let displays = DisplayIdentity.current()
        guard let display = WispLayout.display(for: frame, in: displays) else { return }
        let rest = WispLayout.snap(origin: frame.origin, size: frame.size, in: display.frame)
        if reduceMotion {
            setFrameOrigin(rest)
        } else {
            setFrame(NSRect(origin: rest, size: frame.size), display: true, animate: true)
        }
        onMoved?(WispLayout.relativePosition(origin: rest, display: display))
    }

    /// A display was added, removed or resized: keep the ghost reachable.
    private func keepOnADisplay() {
        guard enabled, isVisible else { return }
        let displays = DisplayIdentity.current()
        if let display = WispLayout.display(for: frame, in: displays),
           display.frame.intersects(frame) {
            setFrameOrigin(WispLayout.clamp(origin: frame.origin, size: frame.size, in: display.frame))
        } else if let placed = WispLayout.restore(saved: positions, displays: displays) {
            setFrameOrigin(placed.origin)
        }
    }
}

/// The small round "x" that appears on the ghost while the pointer is over it: turns the Wisp off at once.
final class WispCloseBadge: NSView {
    static let diameter: CGFloat = 18
    var onClick: (() -> Void)?
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
        Palette.midnight.withAlphaComponent(0.96).setFill()
        circle.fill()
        Palette.pumpkin.setStroke()
        circle.lineWidth = 1.5
        circle.stroke()
        let cross = NSBezierPath()
        let inset: CGFloat = 6
        cross.move(to: NSPoint(x: inset, y: inset))
        cross.line(to: NSPoint(x: bounds.width - inset, y: bounds.height - inset))
        cross.move(to: NSPoint(x: inset, y: bounds.height - inset))
        cross.line(to: NSPoint(x: bounds.width - inset, y: inset))
        cross.lineWidth = 1.6
        cross.lineCapStyle = .round
        NSColor.white.setStroke()
        cross.stroke()
    }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Turn off the Wisp" }
    override func isAccessibilityElement() -> Bool { true }
}

/// A short message next to the ghost (errors). Click-through, never takes focus.
final class WispBubble: NSPanel {
    private let label = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        label.font = .systemFont(ofSize: 12)
        label.textColor = .white
        label.preferredMaxLayoutWidth = 240
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = Palette.midnight.withAlphaComponent(0.95).cgColor
        box.layer?.cornerRadius = 8
        box.addSubview(label)
        contentView = box
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ text: String, beside ghost: CGRect, in displays: [DisplayFrame]) {
        label.stringValue = text
        let fit = label.sizeThatFits(NSSize(width: 240, height: 200))
        let pad: CGFloat = 8
        let size = CGSize(width: fit.width + 2 * pad, height: fit.height + 2 * pad)
        label.frame = NSRect(x: pad, y: pad, width: fit.width, height: fit.height)
        let frame = WispLayout.display(for: ghost, in: displays)?.frame ?? ghost.insetBy(dx: -400, dy: -400)
        let onRight = ghost.midX > frame.midX
        let x = onRight ? ghost.minX - WispLayout.panelGap - size.width : ghost.maxX + WispLayout.panelGap
        let origin = WispLayout.clamp(origin: CGPoint(x: x, y: ghost.midY - size.height / 2), size: size, in: frame)
        setFrame(NSRect(origin: origin, size: size), display: true)
        orderFrontRegardless()
    }

    func hideBubble() { orderOut(nil) }
}
