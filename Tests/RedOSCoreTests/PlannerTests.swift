import Foundation
import Testing
@testable import RedOSCore

private struct StaticPlanner: Planning {
    let result: PlanResult

    func plan(_ input: String, registry: ActionRegistry) async throws -> PlanResult { result }
}

private struct FixedRouter: CommandRouting {
    var decision = RouteDecision.multiStep(confidence: 0.9)

    func prepare() async {}
    func route(_ input: String) async throws -> RouteDecision { decision }
}

private struct FixedChat: ChatCompleting {
    let content: String

    func chat(
        _ messages: [ChatMessage], format: JSONValue?, maxTokens: Int?, topLogprobs: Int?
    ) async throws -> ChatResponse {
        ChatResponse(message: .init(content: content), logprobs: nil)
    }

    func preload() async {}
}

@MainActor
struct PlannerTests {
    let recorder = RunRecorder()
    let audit = MemoryAuditLog()

    private var actions: [any Action] {
        [
            FakeAction(id: "app.open", parameters: [ActionParameter("name")], recorder: recorder),
            FakeAction(
                id: "url.open",
                parameters: [ActionParameter("url"), ActionParameter("app", required: false)],
                recorder: recorder
            ),
            FakeAction(
                id: "mouse.move",
                parameters: [ActionParameter("x", .integer), ActionParameter("y", .integer)],
                recorder: recorder
            ),
            FakeAction(id: "text.type", risk: .moderate, parameters: [ActionParameter("text")], recorder: recorder),
        ]
    }

    private func engine(
        _ steps: [ActionRequest], answer: String? = nil, decision: RouteDecision = .multiStep(confidence: 0.9),
        assistant: PlanResult? = nil
    ) -> CommandEngine {
        CommandEngine(
            registry: ActionRegistry(actions),
            router: FixedRouter(decision: decision),
            planner: StaticPlanner(result: PlanResult(steps: steps, answer: answer)),
            assistant: assistant.map(StaticPlanner.init),
            audit: audit
        )
    }

    @Test func safeModelPlanRunsWithoutConfirmationAndInOrder() async throws {
        let steps = [ActionRequest("app.open", ["name": "Safari"]), ActionRequest("mouse.move", ["x": "1", "y": "2"])]
        let engine = engine(steps)
        let resolution = await engine.resolve("fammi vedere Safari col mouse in alto")
        let expected = ResolvedPlan(input: "fammi vedere Safari col mouse in alto", steps: steps)
        #expect(resolution == .plan(expected, needsConfirmation: false))

        _ = try await engine.execute(expected).get()
        #expect(recorder.runs == steps.map(\.arguments))
        #expect(await audit.entries.map(\.route) == [.systemTwo, .systemTwo])
    }

    @Test func modelPlanWithNonSafeStepNeedsConfirmation() async {
        let steps = [ActionRequest("app.open", ["name": "Notes"]), ActionRequest("text.type", ["text": "ciao"])]
        guard case .plan(_, let needsConfirmation) = await engine(steps).resolve("prendi nota: ciao") else {
            Issue.record("Expected a plan")
            return
        }
        #expect(needsConfirmation)
    }

    @Test func compositeFastPathCommandIsAnInstantPlan() async {
        let resolution = await engine([]).resolve("apri Note e scrivi ciao")
        let steps = [ActionRequest("app.open", ["name": "Note"]), ActionRequest("text.type", ["text": "ciao"])]
        #expect(resolution == .plan(
            ResolvedPlan(input: "apri Note e scrivi ciao", steps: steps, route: .fastPath), needsConfirmation: false
        ))
    }

    @Test func multiStepGoesToPlannerAndQuestionsToAssistant() async {
        let assistant = PlanResult(steps: [], answer: "391")
        let step = ActionRequest("app.open", ["name": "Safari"])
        let planned = await engine([step], decision: .multiStep(confidence: 0.9), assistant: assistant).resolve("x")
        #expect(planned == .plan(ResolvedPlan(input: "x", steps: [step]), needsConfirmation: false))
        let asked = await engine([step], decision: .noAction(confidence: 0.9), assistant: assistant).resolve("y")
        #expect(asked == .answer("391"))
    }

    @Test func emptyOrInvalidPlansAreNotRun() async {
        #expect(await engine([]).resolve("fai il caffè") == .unrecognized)

        let invalid = ActionRequest("mouse.move", ["x": "10"])
        #expect(await engine([invalid]).resolve("muovi") == .invalid(invalid, .missingArgument("y")))
        #expect(recorder.runs.isEmpty)
    }

    @Test func questionsAndUncertainCommandsGetSystemTwoAnswers() async {
        let answer = "17 × 23 = 391"
        let question = engine([], answer: answer, decision: .noAction(confidence: 0.9))
        #expect(await question.resolve("quanto è alto il Monte Bianco?") == .answer(answer))
        let uncertain = RouteDecision.uncertain(actionID: "app.open", confidence: 0.4)
        #expect(await engine([], answer: "?", decision: uncertain).resolve("boh") == .answer("?"))
        #expect(await audit.entries.map(\.outcome) == [.answered, .answered])
    }

    @Test func plannerReadsAnswersAndJSONWrappedInProse() async throws {
        let chat = FixedChat(content: """
            Here is the plan:
            ```json
            {"steps": [], "answer": "Non posso vedere il meteo."}
            ```
            """)
        let result = try await ModelPlanner(client: chat).plan("che tempo fa?", registry: ActionRegistry(actions))
        #expect(result == PlanResult(steps: [], answer: "Non posso vedere il meteo."))

        await #expect(throws: PlanError.unreadable) {
            try await ModelPlanner(client: FixedChat(content: "no json here"))
                .plan("x", registry: ActionRegistry(actions))
        }
    }

    @Test func cliTimeoutStopsTheProcess() async {
        await #expect(throws: ProviderError.self) {
            try await CopilotCLI.run(URL(filePath: "/bin/sleep"), ["5"], timeout: .milliseconds(200))
        }
    }

    /// Once, waiting for the process hung the whole run: many timeouts and quick exits at once, within a limit.
    @Test(.timeLimit(.minutes(1))) func cliWaitsForEveryProcessWithoutHanging() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask {
                    if index.isMultiple(of: 2) {
                        await #expect(throws: ProviderError.self) {
                            try await CopilotCLI.run(URL(filePath: "/bin/sleep"), ["5"], timeout: .milliseconds(100))
                        }
                    } else {
                        let output = try await CopilotCLI.run(URL(filePath: "/bin/echo"), ["ok"], timeout: .seconds(20))
                        #expect(output == "ok")
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    /// A process that ignores SIGTERM is killed after the grace period instead of holding the request.
    @Test(.timeLimit(.minutes(1))) func cliKillsAProcessThatIgnoresTerminate() async {
        let start = ContinuousClock.now
        await #expect(throws: ProviderError.self) {
            try await CopilotCLI.run(
                URL(filePath: "/bin/sh"), ["-c", "trap '' TERM; exec sleep 30"], timeout: .milliseconds(100)
            )
        }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func plannerParsesStepsAndDropsInventedNumbers() async throws {
        let chat = FixedChat(content: #"""
            {"steps": [{"action": "url.open", "arguments": {"url": "google.com"}},
                       {"action": "mouse.move", "arguments": {"x": 960, "y": 540}}]}
            """#)
        let result = try await ModelPlanner(client: chat)
            .plan("vai su google.com e al centro", registry: ActionRegistry(actions))

        #expect(result.steps == [ActionRequest("url.open", ["url": "google.com"]), ActionRequest("mouse.move")])
    }

    @Test func plannerRejectsOverlongPlans() async {
        let step = #"{"action": "app.open", "arguments": {"name": "Safari"}}"#
        let chat = FixedChat(content: #"{"steps": [\#(Array(repeating: step, count: 7).joined(separator: ","))]}"#)
        await #expect(throws: PlanError.tooManySteps(7)) {
            try await ModelPlanner(client: chat).plan("tante cose", registry: ActionRegistry(actions))
        }
    }
}
