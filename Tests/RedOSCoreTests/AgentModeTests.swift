import CoreGraphics
import Foundation
import Testing
@testable import RedOSCore

/// One scripted turn, then done.
private struct OneTurn: StreamingActing {
    let lines: [AgentLine]
    let turns = TurnCounter()

    final class TurnCounter: @unchecked Sendable {
        var count = 0
        var modes: [AgentMode] = []
    }

    var streamsLines: Bool { true }

    func next(
        task: String, history: [String], screen: String, screenshot: Screenshot?, registry: ActionRegistry
    ) async throws -> AgentStep { .done(nil) }

    func lines(
        task: String, history: [String], screen: String, screenshot: Screenshot?, registry: ActionRegistry,
        mode: AgentMode
    ) -> AsyncThrowingStream<AgentLine, any Error> {
        let turn = turns.count == 0 ? lines : [.step(.done("fine"))]
        turns.count += 1
        turns.modes.append(mode)
        return AsyncThrowingStream { continuation in
            for line in turn { continuation.yield(line) }
            continuation.finish()
        }
    }
}

/// A mail window whose elements have frames.
private struct MailScreen: ScreenObserving {
    @MainActor func observe() throws -> String {
        "App: Mail, window \"Nuovo messaggio\"\n[1] field \"A\"\n[2] button \"Invia\"\n[3] password field \"Password\""
    }

    @MainActor func locate(_ target: String) -> CGRect? {
        target == "#2" ? CGRect(x: 100, y: 50, width: 60, height: 20) : nil
    }
}

@MainActor
final class Shown {
    var targets: [AgentTarget] = []
    var questions: [String] = []
}

@MainActor
struct AgentModeTests {
    let recorder = RunRecorder()
    let audit = MemoryAuditLog()
    let shown = Shown()

    private func engine(_ agent: any Acting) -> CommandEngine {
        CommandEngine(
            registry: ActionRegistry([
                FakeAction(
                    id: "ui.press", risk: .moderate, parameters: [ActionParameter("target")], recorder: recorder
                ),
                FakeAction(
                    id: "ui.fill", risk: .moderate,
                    parameters: [ActionParameter("target"), ActionParameter("text", sensitive: true)],
                    recorder: recorder
                ),
                FakeAction(
                    id: "text.type", risk: .moderate, parameters: [ActionParameter("text", sensitive: true)],
                    recorder: recorder
                ),
                FakeAction(id: "ui.read", recorder: recorder),
            ]),
            agent: agent, observer: MailScreen(), audit: audit
        )
    }

    private func hooks(answer: Bool?) -> AgentHooks {
        let shown = shown
        let confirm: (@MainActor @Sendable (String) async -> Bool)? = answer.map { yes in
            { @MainActor @Sendable question in
                shown.questions.append(question)
                return yes
            }
        }
        return AgentHooks(confirm: confirm, show: { @MainActor @Sendable in shown.targets.append($0) })
    }

    private static let send = AgentLine.step(.act(ActionRequest("ui.press", ["target": "#2"])))
    private static let fill = AgentLine.step(.act(ActionRequest("ui.fill", ["target": "#1", "text": "luca"])))
    private static let type = AgentLine.step(.act(ActionRequest("text.type", ["text": "ciao"])))

    @Test func onlyActingModesAct() {
        #expect(AgentMode.standard == .background)
        #expect(AgentMode.allCases.filter(\.acts) == [.background, .drive])
        #expect(AgentMode.allCases.filter(\.movesPointer) == [.drive])
        for mode in AgentMode.allCases {
            #expect(mode.permits("ui.read"))
            #expect(mode.permits("text.type") == mode.acts)
            #expect(mode.permits("mouse.click") == mode.acts)
        }
    }

    @Test func sensitiveActions() {
        let invia = " (button \"Invia\")"
        #expect(SensitiveAction.kind(of: ActionRequest("ui.press", ["target": "#2"]), element: invia, app: "Mail")
            == .send)
        #expect(SensitiveAction.kind(of: ActionRequest("ui.press", ["target": "Paga ora"]), element: "", app: nil)
            == .payment)
        #expect(SensitiveAction.kind(of: ActionRequest("ui.press", ["target": "#4"]), element: " (button \"Elimina\")",
                                     app: nil) == .delete)
        // Whole words only.
        #expect(SensitiveAction.kind(of: ActionRequest("ui.press", ["target": "Posta in arrivo"]), element: "",
                                     app: nil) == nil)
        #expect(SensitiveAction.kind(of: ActionRequest("ui.press", ["target": "Ordinamento"]), element: "", app: nil)
            == nil)
        let password = " (password field \"Password\")"
        #expect(SensitiveAction.kind(of: ActionRequest("ui.fill", ["target": "#3", "text": "x"]), element: password,
                                     app: nil) == .password)
        #expect(SensitiveAction.kind(of: ActionRequest("ui.fill", ["target": "#1", "text": "x"]),
                                     element: " (field \"Cerca\")", app: nil) == nil)
        let key = { (keys: String, app: String?) in
            SensitiveAction.kind(of: ActionRequest("key.press", ["keys": keys]), element: "", app: app)
        }
        #expect(key("cmd+return", "Notes") == .send)
        #expect(key("return", "Mail") == .send)
        #expect(key("return", "Safari") == nil)
        #expect(key("cmd+delete", "Finder") == .delete)
        #expect(key("cmd+t", "Safari") == nil)
        #expect(SensitiveAction.app(in: "App: Mail, window \"x\"\n[1] button") == "Mail")
        #expect(SensitiveAction.app(in: "[1] button") == nil)
    }

    @Test func pointLines() {
        let pointer = AgentPointer(target: "#2", label: "Premi qui")
        #expect(AgentGrammar.parse("point #2 \"Premi qui\"") == .step(.point(pointer)))
        #expect(AgentGrammar.parse("point 10 20") == .step(.point(AgentPointer(target: "10 20", label: ""))))
        #expect(AgentPointer(target: "10 20", label: "").pixel?.x == 10)
        guard case .invalid = AgentGrammar.parse("point here") else {
            Issue.record("point here parsed")
            return
        }
    }

    @Test func guideShowsAndNeverActs() async throws {
        let point = AgentLine.step(.point(AgentPointer(target: "#2", label: "Premi Invia")))
        let agent = OneTurn(lines: [point, Self.send, Self.type, .step(.done("Premi Invia in alto."))])
        let summary = try await engine(agent).runAgent("come invio?", mode: .guide, hooks: hooks(answer: true)).get()
        #expect(summary == "Premi Invia in alto.")
        #expect(recorder.runs.isEmpty)
        #expect(shown.questions.isEmpty)
        #expect(shown.targets.map(\.purpose) == [.guide, .guide])
        #expect(shown.targets.first?.label == "Premi Invia")
        #expect(agent.turns.modes == [.guide])
        #expect(await audit.entries.isEmpty)
    }

    @Test func dryRunListsWhatItWouldDoInOneTurn() async throws {
        let agent = OneTurn(lines: [Self.fill, Self.send])
        let summary = try await engine(agent).runAgent("scrivi a luca", mode: .dryRun, hooks: hooks(answer: true))
            .get()
        #expect(recorder.runs.isEmpty)
        #expect(agent.turns.count == 1)
        #expect(summary?.contains("1. fill #1 \"luca\"") == true)
        #expect(summary?.contains("2. press #2 (button \"Invia\")") == true)
        #expect(shown.targets.map(\.purpose) == [.dryRun])
    }

    @Test func sendingAsksFirst() async throws {
        let agent = OneTurn(lines: [Self.fill, Self.send])
        _ = try await engine(agent).runAgent("scrivi a luca", mode: .background, hooks: hooks(answer: true)).get()
        #expect(recorder.runs == [["target": "#1", "text": "luca"], ["target": "#2"]])
        #expect(shown.questions.count == 1)
        #expect(shown.questions.first?.contains("Invia") == true)
        // The companion is shown before the press.
        #expect(shown.targets.map(\.purpose) == [.act])
    }

    @Test func noMeansStop() async {
        let agent = OneTurn(lines: [Self.send, Self.type])
        let result = await engine(agent).runAgent("invia", mode: .drive, hooks: hooks(answer: false))
        #expect(throws: ActionError.cancelled) { try result.get() }
        #expect(recorder.runs.isEmpty)
        #expect(await audit.entries.map(\.outcome) == [.cancelled])
    }

    @Test func withoutAWayToAskSensitiveLinesAreRefused() async throws {
        let agent = OneTurn(lines: [Self.send, Self.type])
        _ = try await engine(agent).runAgent("invia").get()
        #expect(recorder.runs == [["text": "ciao"]])
    }

    @Test func typingNeedsAnActingMode() async throws {
        for mode in AgentMode.allCases {
            let recorder = RunRecorder()
            let engine = CommandEngine(
                registry: ActionRegistry([
                    FakeAction(
                        id: "text.type", risk: .moderate, parameters: [ActionParameter("text")], recorder: recorder
                    )
                ]),
                agent: OneTurn(lines: [Self.type]), observer: MailScreen(), audit: audit
            )
            _ = await engine.runAgent("scrivi ciao", mode: mode)
            #expect(recorder.runs.isEmpty == !mode.acts, "\(mode)")
        }
    }
}
