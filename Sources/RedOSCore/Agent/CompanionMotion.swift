import CoreGraphics
import Foundation

/// How the companion cursor moves to a target and where its note goes; the drawing lives in the app.
public enum CompanionMotion {
    /// Points per second of flight: across a 1500-point screen in about 0.4 s.
    static let speed = 3600.0
    static let shortest = 0.12
    static let longest = 0.45

    /// Flight time; zero with Reduce Motion (the cursor appears at the target instead).
    public static func duration(from start: CGPoint, to end: CGPoint, reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 0 }
        let distance = hypot(end.x - start.x, end.y - start.y)
        guard distance > 1 else { return 0 }
        return min(longest, max(shortest, distance / speed))
    }

    /// Where the cursor lands on a target: its center, or a point for small targets.
    public static func landing(on rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    /// The ring around a target, a little larger than it, never smaller than 24 points.
    public static func ring(around rect: CGRect) -> CGRect {
        let grown = rect.insetBy(dx: -6, dy: -6)
        let width = max(24, grown.width), height = max(24, grown.height)
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    /// The note's top-left corner: below the ring, or above it when there is no room, kept inside `bounds`.
    /// All rectangles are top-left origin.
    public static func noteOrigin(for ring: CGRect, size: CGSize, in bounds: CGRect) -> CGPoint {
        let gap = 8.0
        var y = ring.maxY + gap
        if y + size.height > bounds.maxY { y = ring.minY - gap - size.height }
        let x = min(max(bounds.minX + gap, ring.minX), bounds.maxX - size.width - gap)
        return CGPoint(x: x, y: max(bounds.minY + gap, y))
    }
}
