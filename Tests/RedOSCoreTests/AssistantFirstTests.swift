import Foundation
import Testing
import RedOSActions
@testable import RedOSCore

/// Ollama is optional: without a model for fast decisions, requests go to the assistant instead of failing.
private struct OllamaDown: CommandRouting {
    func prepare() async {}
    func route(_ input: String) async throws -> RouteDecision { throw ProviderError.unreachable("Ollama") }
}

private struct Replying: ChatCompleting {
    let text: String
    func chat(_ messages: [ChatMessage], format: JSONValue?, maxTokens: Int?, topLogprobs: Int?) async throws
        -> ChatResponse {
        ChatResponse(message: .init(content: text), logprobs: nil)
    }
    func preload() async {}
}

private struct Failing: ChatCompleting {
    let error: ProviderError
    func chat(_ messages: [ChatMessage], format: JSONValue?, maxTokens: Int?, topLogprobs: Int?) async throws
        -> ChatResponse {
        throw error
    }
    func preload() async {}
}

@Suite struct AssistantFirstTests {
    private let registry = ActionRegistry(SystemActions.all)

    private func answer(of resolution: Resolution) -> String? {
        if case .answer(let text) = resolution { return text }
        return nil
    }

    @Test func withoutOllamaTheAssistantAnswers() async {
        let engine = CommandEngine(
            registry: registry, router: OllamaDown(), assistant: ModelPlanner(client: DemoClient()),
            audit: MemoryAuditLog()
        )
        let resolution = await engine.resolve("chi ha scritto i Promessi Sposi?")
        #expect(answer(of: resolution)?.contains("Demo") == true)
    }

    @Test func withNoRouterAtAllTheAssistantAnswers() async {
        let engine = CommandEngine(
            registry: registry, assistant: ModelPlanner(client: DemoClient()), audit: MemoryAuditLog()
        )
        #expect(answer(of: await engine.resolve("chi ha scritto i Promessi Sposi?"))?.contains("Demo") == true)
    }

    @Test func commandsRedOSKnowsStillSkipEveryModel() async {
        let engine = CommandEngine(registry: registry, router: OllamaDown(), audit: MemoryAuditLog())
        guard case .ready(let command, _) = await engine.resolve("apri Safari") else {
            Issue.record("apri Safari was not ready")
            return
        }
        #expect(command.request.actionID == "app.open")
    }

    @Test func withoutAnyAssistantTheErrorIsShown() async {
        let engine = CommandEngine(registry: registry, router: OllamaDown(), audit: MemoryAuditLog())
        guard case .unavailable(let reason) = await engine.resolve("chi ha scritto i Promessi Sposi?") else {
            Issue.record("expected unavailable")
            return
        }
        #expect(reason.contains("Ollama"))
    }

    // MARK: - FallbackClient (Speed priority without Ollama)

    @Test func theFallbackAnswersOnlyWhenTheLocalModelIsMissing() async throws {
        let assistant = Replying(text: "from the assistant")
        for missing in [ProviderError.unreachable("Ollama"), .http(404, "model not found")] {
            let client = FallbackClient(primary: Failing(error: missing), fallback: assistant)
            let reply = try await client.chat([.user("x")], format: nil, maxTokens: nil, topLogprobs: nil)
            #expect(reply.message.content == "from the assistant")
        }
        let local = FallbackClient(primary: Replying(text: "local"), fallback: assistant)
        #expect(try await local.chat([.user("x")], format: nil, maxTokens: nil, topLogprobs: nil).message.content
            == "local")
    }

    @Test func otherErrorsAreNotHidden() async {
        let client = FallbackClient(primary: Failing(error: .http(500, "boom")), fallback: Replying(text: "no"))
        await #expect(throws: ProviderError.http(500, "boom")) {
            try await client.chat([.user("x")], format: nil, maxTokens: nil, topLogprobs: nil)
        }
    }

    @Test func streamingFallsBackToo() async throws {
        let client = FallbackClient(primary: Failing(error: .unreachable("Ollama")), fallback: DemoClient())
        var text = ""
        for try await piece in client.chatDeltas([.user("ciao")], maxTokens: nil) { text += piece }
        #expect(text == DemoClient().reply(to: [.user("ciao")], wantsJSON: false))
    }
}
