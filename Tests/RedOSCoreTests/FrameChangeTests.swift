import Foundation
import Testing
@testable import RedOSCore

/// A BGRA image filled with `gray`, with an optional rectangle of another gray.
private func frame(
    width: Int = 320, height: Int = 200, gray: UInt8 = 240, patch: (rect: CGRect, gray: UInt8)? = nil
) -> FrameThumbnail {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let inPatch = patch.map { $0.rect.contains(CGPoint(x: x, y: y)) } ?? false
            let value = inPatch ? patch?.gray ?? gray : gray
            let offset = (y * width + x) * 4
            pixels[offset] = value
            pixels[offset + 1] = value
            pixels[offset + 2] = value
        }
    }
    return pixels.withUnsafeBytes { FrameThumbnail(bgra: $0, width: width, height: height, bytesPerRow: width * 4) }
}

/// The filter behind a reference, so `#expect` can call it.
private final class Gate {
    var filter = FrameChangeFilter()
    func accept(_ thumbnail: FrameThumbnail) -> Bool { filter.accept(thumbnail) }
    func reset() { filter.reset() }
}

struct FrameChangeTests {
    @Test func thumbnailAveragesCells() {
        let white = frame(gray: 255)
        #expect(white.luma.allSatisfy { $0 == 255 })
        // The left half black: the left 16 columns of every row.
        let half = frame(gray: 255, patch: (CGRect(x: 0, y: 0, width: 160, height: 200), 0))
        #expect(half.luma[0] == 0)
        #expect(half.luma[31] == 255)
        #expect(half.luma.filter { $0 == 0 }.count == 16 * 20)
    }

    @Test func identicalFramesAreSkippedByHash() {
        let filter = Gate()
        #expect(filter.accept(frame()))
        #expect(!filter.accept(frame()))
        #expect(frame().hash == frame().hash)
        #expect(frame().hash != frame(gray: 10).hash)
    }

    @Test func caretBlinkIsNoise() {
        let filter = Gate()
        #expect(filter.accept(frame()))
        // A 2-pixel caret, blinking.
        #expect(!filter.accept(frame(patch: (CGRect(x: 50, y: 40, width: 2, height: 12), 0))))
        #expect(!filter.accept(frame()))
    }

    @Test func menuOpeningIsAChange() {
        let filter = Gate()
        #expect(filter.accept(frame()))
        let menu = frame(patch: (CGRect(x: 10, y: 10, width: 60, height: 80), 40))
        #expect(filter.accept(menu))
        // The new frame is the reference: the same menu again is no change.
        #expect(!filter.accept(menu))
        filter.reset()
        #expect(filter.accept(menu))
    }

    @Test func slowDriftAddsUpAgainstTheLastAcceptedFrame() {
        let filter = Gate()
        #expect(filter.accept(frame(gray: 200)))
        #expect(!filter.accept(frame(gray: 190)))
        #expect(!filter.accept(frame(gray: 185)))
        #expect(filter.accept(frame(gray: 175)))
    }

    @Test func settleWaitsForStillnessAfterAChange() {
        let rule = ScreenSettle(quiet: .milliseconds(150), grace: .milliseconds(250), limit: .milliseconds(600))
        let start = ContinuousClock.now
        func at(_ millis: Int) -> ContinuousClock.Instant { start + .milliseconds(millis) }
        // Nothing changes: done after the grace period.
        #expect(!rule.isSettled(start: start, lastChange: nil, now: at(100)))
        #expect(rule.isSettled(start: start, lastChange: nil, now: at(250)))
        // A change before the action does not count.
        #expect(!rule.isSettled(start: start, lastChange: at(-50), now: at(100)))
        // A change at 100 ms: still at 250, settled at 260.
        #expect(!rule.isSettled(start: start, lastChange: at(100), now: at(240)))
        #expect(rule.isSettled(start: start, lastChange: at(100), now: at(260)))
        // A page that keeps animating: the limit ends the wait.
        #expect(rule.isSettled(start: start, lastChange: at(590), now: at(600)))
    }

    @Test func screenshotsCarryTheirCaptureTime() {
        let when = Date(timeIntervalSince1970: 100)
        let shot = Screenshot(jpeg: Data(), width: 1, height: 1, frame: .zero, capturedAt: when)
        #expect(shot.capturedAt == when)
    }
}
