import Foundation
import RedOSActions
import RedOSVoice
import Testing
@testable import RedOSCore

/// "Use the Mac": questions are searched in the browser on screen and app tasks go to the agent, instead of
/// answers from memory and "I can't".
private struct Researching: Planning {
    let query: String
    func plan(_ input: String, registry: ActionRegistry) async throws -> PlanResult {
        PlanResult(steps: [], research: query)
    }
}

private struct NoAgent: Acting {
    func next(
        task: String, history: [String], screen: String, screenshot: Screenshot?, registry: ActionRegistry
    ) async throws -> AgentStep { .done("") }
}

private struct SomeScreen: ScreenObserving {
    @MainActor func observe() throws -> String { "App: Safari" }
}

private struct Noop: CommandRouting {
    func prepare() async {}
    func route(_ input: String) async throws -> RouteDecision { .noAction(confidence: 0.9) }
}

@MainActor
@Suite struct WorkStyleTests {
    private let registry = ActionRegistry(SystemActions.all)
    private let question = "chi ha scritto i Promessi Sposi?"

    private func engine(_ style: WorkStyle, seesScreen: Bool = true) -> CommandEngine {
        CommandEngine(
            registry: registry, router: Noop(), assistant: Researching(query: "autore I Promessi Sposi"),
            agent: seesScreen ? NoAgent() : nil, observer: seesScreen ? SomeScreen() : nil,
            workStyle: style, audit: MemoryAuditLog()
        )
    }

    @Test func useTheMacSearchesInTheBrowserOnScreen() async {
        guard case .agent(let task) = await engine(.useTheMac).resolve(question) else {
            Issue.record("expected the screen agent")
            return
        }
        #expect(task.hasPrefix(question))
        #expect(task.contains("autore I Promessi Sposi"))
        #expect(task.contains("browser"))
    }

    @Test func answerKeepsTheQuestionOffTheScreen() async {
        if case .agent = await engine(.answer).resolve(question) { Issue.record("answer mode drove the Mac") }
    }

    @Test func withoutTheScreenAgentUseTheMacDoesNotPretend() async {
        if case .agent = await engine(.useTheMac, seesScreen: false).resolve(question) {
            Issue.record("no agent, yet the question went to it")
        }
    }

    @Test func thePlannerIsToldWhichStyle() {
        let mac = ModelPlanner.systemPrompt(for: registry, workStyle: .useTheMac)
        let answer = ModelPlanner.systemPrompt(for: registry, workStyle: .answer)
        #expect(mac.contains("work on their Mac"))
        #expect(!mac.contains("Answer stable general knowledge directly"))
        let slack = #""manda un messaggio a Luca su Slack: arrivo tra 10 minuti" -> {"steps":[],"agent":true}"#
        #expect(mac.contains(slack))
        #expect(answer.contains("Answer stable general knowledge directly"))
        #expect(!answer.contains("work on their Mac"))
    }

    @Test func theHUDShowsTheUsersWordsFirst() {
        let task = WorkStyle.browserTask("che tempo fa a Torino?", query: "meteo Torino")
        #expect(task.split(separator: "\n").first == "che tempo fa a Torino?")
        #expect(WorkStyle.browserTask("x", query: "").contains("(search:") == false)
    }

    @Test func vocabularyPutsTheUsersTermsFirstOnceEach() {
        let terms = SpeechVocabulary.terms(custom: "Vidiemme, Jira; merge request\nSlack", apps: ["Slack", "Safari"])
        #expect(terms == ["Vidiemme", "Jira", "merge request", "Slack", "Safari"])
        let many = SpeechVocabulary.terms(custom: "", apps: (1...100).map { "App \($0)" })
        #expect(many.count == SpeechVocabulary.limit)
    }
}
