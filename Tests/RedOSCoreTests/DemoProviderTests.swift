import CoreGraphics
import Foundation
import Testing
import RedOSActions
@testable import RedOSCore

@Suite struct DemoProviderTests {
    @Test func theDemoProviderNeedsNoKeyAndHasItsClient() throws {
        #expect(!SystemTwoProvider.demo.needsAPIKey)
        let configuration = SystemTwoConfiguration(provider: .demo, model: SystemTwoProvider.demo.defaultModel)
        #expect(try configuration.client() is DemoClient)
    }

    @Test func questionsGetTheHandWrittenAnswerAlsoAsAPlan() async throws {
        let client = DemoClient()
        let text = try await client.chat([.user("che tempo fa?")], format: nil, maxTokens: nil, topLogprobs: nil)
        #expect(text.message.content.contains("Demo"))
        let plan = try await ModelPlanner(client: client).plan("scrivi una poesia", registry: ActionRegistry([]))
        #expect(plan.steps.isEmpty)
        #expect(plan.answer?.contains("Demo") == true)
    }

    @Test func theAgentPressesTheBestMatchingElementThenStops() {
        let message = LineAgent.message(
            task: "crea una nuova cartella", history: [], screen: DemoScreen.text, screenshot: nil
        )
        let lines = DemoClient.agentLines(for: message).split(separator: "\n").map(String.init)
        #expect(lines.first == "press #2")
        let first = AgentGrammar.parse(lines[0])
        #expect(first == .step(.act(ActionRequest("ui.press", ["target": "#2"]))))
        guard case .step(.done) = AgentGrammar.parse(lines[1]) else {
            Issue.record("the second line is not done: \(lines[1])")
            return
        }
    }

    @Test func italianWordsFindEnglishLabels() {
        let elements = DemoScreen.elements(in: DemoScreen.text)
        #expect(elements.count == DemoScreen.elements.count)
        #expect(DemoScreen.bestMatch(for: "apri la lista della spesa", in: elements)?.index == 5)
        #expect(DemoScreen.bestMatch(for: "condividi", in: elements)?.index == 3)
        #expect(DemoScreen.bestMatch(for: "prenota un volo", in: elements) == nil)
    }

    @Test func streamedRepliesAddUpToTheWholeReply() async throws {
        let client = DemoClient()
        var text = ""
        for try await piece in client.streamChat([.user("ciao")], maxTokens: nil) { text += piece }
        #expect(text == client.reply(to: [.user("ciao")], wantsJSON: false))
    }

    @MainActor
    @Test func theAgentDemoPlansAndPointsWithoutRunningAnything() async {
        let audit = MemoryAuditLog()
        let observer = DemoObserver { CGRect(x: $0.minX + 1000, y: $0.minY + 500, width: $0.width, height: $0.height) }
        let engine = CommandEngine(
            registry: ActionRegistry(SystemActions.all), agent: LineAgent(client: DemoClient()), observer: observer,
            audit: audit
        )
        let shown = Shown()
        let hooks = AgentHooks(confirm: nil) { shown.targets.append($0) }
        let result = await engine.runAgent("crea una nuova cartella", mode: .dryRun, hooks: hooks, onStep: nil)
        guard case .success(let summary?) = result else {
            Issue.record("unexpected \(result)")
            return
        }
        #expect(summary.contains("press #2"))
        #expect(shown.targets.map(\.purpose) == [.dryRun])
        #expect(shown.targets.first?.rect == CGRect(x: 1120, y: 514, width: 104, height: 26))
        #expect(await audit.entries.allSatisfy { $0.outcome != .completed })
    }
}

@Suite struct TryItNowTests {
    private let registry = ActionRegistry(SystemActions.all)

    @Test func instantAnswersNeedNoModel() async {
        guard case .answer(let text) = await TryItNow.evaluate("15% di 240", registry: registry) else {
            Issue.record("no answer")
            return
        }
        #expect(text.contains("36"))
    }

    @Test func fastPathCommandsAreShownNotRun() async {
        let outcome = await TryItNow.evaluate("apri Safari", registry: registry)
        guard case .wouldRun(let action, _, _, _) = outcome else {
            Issue.record("unexpected \(outcome)")
            return
        }
        #expect(action == "app.open name=Safari")
    }

    @Test func everythingElseNeedsAnAssistant() async {
        #expect(await TryItNow.evaluate("chi ha vinto i mondiali del 2006", registry: registry) == .needsAssistant)
        #expect(await TryItNow.evaluate("   ", registry: registry) == .needsAssistant)
    }

    @Test func missingPermissionsSayWhy() {
        let message = ActionError.permissionMissing(.accessibility).localizedDescription
        #expect(message.contains(Permission.accessibility.name))
        #expect(message.contains(Permission.accessibility.why))
    }
}
