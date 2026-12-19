import Foundation
import Testing
@testable import RedOSCore

private struct FixedRouter: CommandRouting {
    let decision: RouteDecision
    func prepare() async {}
    func route(_ input: String) async throws -> RouteDecision { decision }
}

/// A tracker behind a reference, so `#expect` can call its mutating methods.
private final class Tracker {
    var tracker = EarlyStartTracker()
    func heard(_ text: String, at instant: ContinuousClock.Instant) { tracker.heard(text, at: instant) }
    func candidate(at instant: ContinuousClock.Instant) -> String? { tracker.candidate(at: instant) }
}

struct EarlyStartTests {
    @Test func completeLookingPartials() {
        for complete in ["apri Safari", "cerca pizza su Maps", "open Xcode, please", "scrivi a Luca che arrivo"] {
            #expect(EarlyStartGate.looksComplete(complete), "\(complete)")
        }
        for open in ["apri", "manda una mail a", "apri Safari e", "cerca pizza su", "open the", "scrivi,",
                     "che tempo fa?", "no, a Luca", "stop adesso", "ehm apri", "and then open"] {
            #expect(!EarlyStartGate.looksComplete(open), "\(open)")
        }
    }

    @Test func onlySureThingsToDoStartEarly() {
        let press = ActionRequest("ui.press", ["target": "OK"])
        #expect(EarlyStartGate.allows(.action(press, confidence: 0.95)))
        #expect(!EarlyStartGate.allows(.action(press, confidence: 0.8)))
        #expect(EarlyStartGate.allows(.screenTask(confidence: 0.9)))
        #expect(EarlyStartGate.allows(.multiStep(confidence: 0.92)))
        #expect(!EarlyStartGate.allows(.research(confidence: 0.99)))
        #expect(!EarlyStartGate.allows(.screenQuestion(confidence: 0.99)))
        #expect(!EarlyStartGate.allows(.noAction(confidence: 0.99)))
        #expect(!EarlyStartGate.allows(.uncertain(actionID: "ui.press", confidence: 0.99)))
    }

    @Test func trackerWaitsForAStillPartialAndChecksItOnce() {
        let tracker = Tracker()
        let start = ContinuousClock.now
        tracker.heard("apri", at: start)
        #expect(tracker.candidate(at: start + .milliseconds(500)) == nil)
        tracker.heard("apri Safari", at: start + .milliseconds(600))
        #expect(tracker.candidate(at: start + .milliseconds(800)) == nil)
        #expect(tracker.candidate(at: start + .milliseconds(950)) == "apri Safari")
        #expect(tracker.candidate(at: start + .milliseconds(1500)) == nil)
        #expect(tracker.tracker.isCurrent("apri Safari"))
        tracker.heard("apri Safari e vai su apple.com", at: start + .milliseconds(1600))
        #expect(!tracker.tracker.isCurrent("apri Safari"))
        #expect(tracker.candidate(at: start + .milliseconds(2000)) == "apri Safari e vai su apple.com")
    }

    @Test func fastPathAndSystemOneDecide() async {
        let audit = MemoryAuditLog()
        let sure = CommandEngine(
            registry: ActionRegistry([]), router: FixedRouter(decision: .screenTask(confidence: 0.95)), audit: audit
        )
        let unsure = CommandEngine(
            registry: ActionRegistry([]), router: FixedRouter(decision: .noAction(confidence: 0.9)), audit: audit
        )
        #expect(await unsure.isCompleteRequest("apri Safari"))
        #expect(await sure.isCompleteRequest("cerca pizza su Maps"))
        #expect(!(await unsure.isCompleteRequest("cerca pizza su Maps")))
        #expect(!(await sure.isCompleteRequest("cerca pizza su")))
        // Corrections said while working are not new requests.
        #expect(!(await sure.isCompleteRequest("no, a Luca")))
        #expect(!(await sure.isCompleteRequest("stop")))
        #expect(await audit.entries.isEmpty)
    }
}
