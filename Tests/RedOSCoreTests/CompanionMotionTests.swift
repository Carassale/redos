import CoreGraphics
import Testing
@testable import RedOSCore

struct CompanionMotionTests {
    @Test func flightTimeGrowsWithDistanceWithinBounds() {
        let origin = CGPoint.zero
        let near = CompanionMotion.duration(from: origin, to: CGPoint(x: 30, y: 40), reduceMotion: false)
        let middle = CompanionMotion.duration(from: origin, to: CGPoint(x: 900, y: 0), reduceMotion: false)
        let far = CompanionMotion.duration(from: origin, to: CGPoint(x: 5000, y: 3000), reduceMotion: false)
        #expect(near == 0.12)
        #expect(middle == 0.25)
        #expect(far == 0.45)
        #expect(CompanionMotion.duration(from: origin, to: origin, reduceMotion: false) == 0)
    }

    @Test func reduceMotionMeansNoFlight() {
        #expect(CompanionMotion.duration(from: .zero, to: CGPoint(x: 900, y: 0), reduceMotion: true) == 0)
    }

    @Test func ringsAreNeverTiny() {
        let small = CompanionMotion.ring(around: CGRect(x: 100, y: 100, width: 4, height: 4))
        #expect(small.size == CGSize(width: 24, height: 24))
        #expect(small.midX == 102)
        let button = CompanionMotion.ring(around: CGRect(x: 10, y: 10, width: 80, height: 30))
        #expect(button == CGRect(x: 4, y: 4, width: 92, height: 42))
        #expect(CompanionMotion.landing(on: CGRect(x: 0, y: 0, width: 10, height: 20)) == CGPoint(x: 5, y: 10))
    }

    @Test func notesStayOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let size = CGSize(width: 200, height: 28)
        // Below the ring when there is room.
        let ring = CGRect(x: 100, y: 100, width: 50, height: 30)
        let below = CompanionMotion.noteOrigin(for: ring, size: size, in: screen)
        #expect(below == CGPoint(x: 100, y: 138))
        // Above it near the bottom edge, and pulled in from the right edge.
        let corner = CGRect(x: 950, y: 570, width: 40, height: 20)
        let above = CompanionMotion.noteOrigin(for: corner, size: size, in: screen)
        #expect(above == CGPoint(x: 792, y: 534))
    }
}
