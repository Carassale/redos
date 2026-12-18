import Foundation

/// A tiny grayscale copy of a screen frame (32×20 cells), enough to tell a real change (a menu, a new page) from
/// noise (a blinking caret, a clock ticking in a corner).
public struct FrameThumbnail: Sendable, Equatable {
    public static let width = 32
    public static let height = 20

    /// Average luma of each cell, row by row.
    public let luma: [UInt8]

    public init(luma: [UInt8]) {
        precondition(luma.count == Self.width * Self.height)
        self.luma = luma
    }

    /// From 32-bit BGRA pixels (ScreenCaptureKit's format), sampling at most 8×8 pixels per cell.
    public init(bgra: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int) {
        var cells = [UInt8](repeating: 0, count: Self.width * Self.height)
        guard width > 0, height > 0, bgra.count >= bytesPerRow * height else {
            self.luma = cells
            return
        }
        for row in 0..<Self.height {
            let top = row * height / Self.height
            let bottom = max(top + 1, (row + 1) * height / Self.height)
            for column in 0..<Self.width {
                let left = column * width / Self.width
                let right = max(left + 1, (column + 1) * width / Self.width)
                cells[row * Self.width + column] = Self.average(
                    bgra, bytesPerRow: bytesPerRow, rows: top..<min(bottom, height), columns: left..<min(right, width)
                )
            }
        }
        self.luma = cells
    }

    private static func average(
        _ bgra: UnsafeRawBufferPointer, bytesPerRow: Int, rows: Range<Int>, columns: Range<Int>
    ) -> UInt8 {
        let rowStep = max(1, rows.count / 8)
        let columnStep = max(1, columns.count / 8)
        var total = 0
        var samples = 0
        for y in stride(from: rows.lowerBound, to: rows.upperBound, by: rowStep) {
            for x in stride(from: columns.lowerBound, to: columns.upperBound, by: columnStep) {
                let offset = y * bytesPerRow + x * 4
                let blue = Int(bgra[offset]), green = Int(bgra[offset + 1]), red = Int(bgra[offset + 2])
                // Rec. 601 luma in integers.
                total += (299 * red + 587 * green + 114 * blue) / 1000
                samples += 1
            }
        }
        return UInt8(clamping: samples == 0 ? 0 : total / samples)
    }

    /// FNV-1a: identical frames are skipped without comparing cells.
    public var hash: UInt64 {
        luma.reduce(0xCBF2_9CE4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
    }

    /// The share of cells (0…1) whose luma moved by more than `threshold`.
    public func changedFraction(from other: FrameThumbnail, threshold: UInt8) -> Double {
        let changed = zip(luma, other.luma).count { abs(Int($0) - Int($1)) > Int(threshold) }
        return Double(changed) / Double(luma.count)
    }
}

/// Passes only frames that differ enough from the last one passed: the agent and the settle wait react to real
/// changes, not to every frame the stream delivers.
public struct FrameChangeFilter: Sendable {
    /// A cell counts as changed past this luma difference (0…255).
    public var cellThreshold: UInt8
    /// …and the frame past this share of changed cells (2 of 640 cells: a caret blink stays inside one).
    public var minimumChangedFraction: Double
    private var last: FrameThumbnail?
    private var lastHash: UInt64?

    public init(cellThreshold: UInt8 = 20, minimumChangedFraction: Double = 0.003) {
        self.cellThreshold = cellThreshold
        self.minimumChangedFraction = minimumChangedFraction
    }

    /// true for the first frame and for frames that changed significantly; those become the new reference.
    public mutating func accept(_ thumbnail: FrameThumbnail) -> Bool {
        let hash = thumbnail.hash
        if let last {
            guard hash != lastHash,
                  thumbnail.changedFraction(from: last, threshold: cellThreshold) >= minimumChangedFraction
            else { return false }
        }
        last = thumbnail
        lastHash = hash
        return true
    }

    public mutating func reset() {
        last = nil
        lastHash = nil
    }
}

/// When the screen has settled after an action: it changed and has been still for `quiet`, it did not change
/// within `grace` (nothing to wait for), or `limit` passed. Without a stream the agent waits `limit`.
public struct ScreenSettle: Sendable {
    public var quiet: Duration
    public var grace: Duration
    public var limit: Duration

    public init(
        quiet: Duration = .milliseconds(150), grace: Duration = .milliseconds(250), limit: Duration = .milliseconds(600)
    ) {
        self.quiet = quiet
        self.grace = grace
        self.limit = limit
    }

    /// `lastChange`: the last significant frame after `start`, if any.
    public func isSettled(
        start: ContinuousClock.Instant, lastChange: ContinuousClock.Instant?, now: ContinuousClock.Instant
    ) -> Bool {
        if now - start >= limit { return true }
        guard let lastChange, lastChange >= start else { return now - start >= grace }
        return now - lastChange >= quiet
    }
}
