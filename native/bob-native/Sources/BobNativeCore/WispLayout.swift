import CoreGraphics
import Foundation

/// One display's usable area (the visible frame, without the menu bar and the Dock), in AppKit screen
/// coordinates (origin at the bottom left).
public struct DisplayFrame: Equatable, Sendable {
    public var id: String
    public var frame: CGRect
    public init(id: String, frame: CGRect) {
        self.id = id
        self.frame = frame
    }
}

/// Where the Wisp sits and where its panel opens (spec `floating-assistant`, FA-3). Pure, so it is unit-tested.
///
/// Saved positions are **relative to the display's visible frame** (distance from its bottom-left corner), so
/// they survive a rearranged display layout.
public enum WispLayout {
    /// The ghost's size in points.
    public static let ghostSize = CGSize(width: 52, height: 52)
    /// Gap kept between the ghost and a screen edge.
    public static let margin: CGFloat = 10
    /// Gap between the ghost and its open panel.
    public static let panelGap: CGFloat = 8
    /// Where a first-time ghost sits: this far above the bottom of the display.
    public static let defaultLift: CGFloat = 140

    /// Keep `origin` so the whole ghost is inside `frame`.
    public static func clamp(origin: CGPoint, size: CGSize, in frame: CGRect) -> CGPoint {
        let maxX = max(frame.minX, frame.maxX - size.width)
        let maxY = max(frame.minY, frame.maxY - size.height)
        return CGPoint(x: min(max(origin.x, frame.minX), maxX), y: min(max(origin.y, frame.minY), maxY))
    }

    /// Where a dropped ghost comes to rest: against the nearer left or right edge, with a margin, and
    /// inside the frame vertically.
    public static func snap(origin: CGPoint, size: CGSize, in frame: CGRect) -> CGPoint {
        let center = origin.x + size.width / 2
        let x = center < frame.midX ? frame.minX + margin : frame.maxX - size.width - margin
        let limited = clamp(origin: CGPoint(x: x, y: origin.y), size: size, in: frame)
        let lowest = frame.minY + margin
        let highest = max(lowest, frame.maxY - size.height - margin)
        return CGPoint(x: limited.x, y: min(max(limited.y, lowest), highest))
    }

    /// The display holding most of `rect`; the nearest one when it is off every display.
    public static func display(for rect: CGRect, in displays: [DisplayFrame]) -> DisplayFrame? {
        guard !displays.isEmpty else { return nil }
        var best: (DisplayFrame, CGFloat)?
        for d in displays {
            let inter = d.frame.intersection(rect)
            let area = inter.isNull ? 0 : inter.width * inter.height
            if area > (best?.1 ?? 0) { best = (d, area) }
        }
        if let best { return best.0 }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return displays.min { distance(center, to: $0.frame) < distance(center, to: $1.frame) }
    }

    private static func distance(_ p: CGPoint, to frame: CGRect) -> CGFloat {
        let dx = max(frame.minX - p.x, 0, p.x - frame.maxX)
        let dy = max(frame.minY - p.y, 0, p.y - frame.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// The default place: the bottom-right of the first (main) display.
    public static func defaultPlacement(displays: [DisplayFrame], size: CGSize = ghostSize) -> (display: String, origin: CGPoint)? {
        guard let main = displays.first else { return nil }
        let origin = snap(origin: CGPoint(x: main.frame.maxX, y: main.frame.minY + defaultLift), size: size, in: main.frame)
        return (main.id, origin)
    }

    /// Where to put the ghost now: the saved position on its display, or the default when that display is
    /// gone or nothing was saved. `saved` holds display-relative offsets.
    public static func restore(saved: [WispPosition], displays: [DisplayFrame], size: CGSize = ghostSize)
        -> (display: String, origin: CGPoint)? {
        for position in saved.reversed() {
            guard let d = displays.first(where: { $0.id == position.display }),
                  position.x.isFinite, position.y.isFinite else { continue }
            let absolute = CGPoint(x: d.frame.minX + position.x, y: d.frame.minY + position.y)
            return (d.id, clamp(origin: absolute, size: size, in: d.frame))
        }
        return defaultPlacement(displays: displays, size: size)
    }

    /// The display-relative position to save for a ghost at `origin`.
    public static func relativePosition(origin: CGPoint, display: DisplayFrame) -> WispPosition {
        WispPosition(display: display.id, x: Double(origin.x - display.frame.minX), y: Double(origin.y - display.frame.minY))
    }

    /// Where the open panel goes: it grows toward the middle of the display, stays level with the ghost's
    /// outer edge, and is kept inside the frame.
    public static func panelOrigin(ghost: CGRect, panelSize: CGSize, in frame: CGRect) -> CGPoint {
        let x = ghost.midX > frame.midX ? ghost.maxX - panelSize.width : ghost.minX
        let y = ghost.midY > frame.midY ? ghost.minY - panelGap - panelSize.height : ghost.maxY + panelGap
        return clamp(origin: CGPoint(x: x, y: y), size: panelSize, in: frame)
    }
}
