import Foundation
import Testing
@testable import RedOSCore

/// Replies in pieces, like a streaming provider, and counts the pieces read.
private struct ChunkedChat: ChatStreaming {
    let pieces: [String]

    func chat(
        _ messages: [ChatMessage], format: JSONValue?, maxTokens: Int?, topLogprobs: Int?
    ) async throws -> ChatResponse {
        ChatResponse(message: .init(content: pieces.joined()), logprobs: nil)
    }

    func streamChat(_ messages: [ChatMessage], maxTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            for piece in pieces { continuation.yield(piece) }
            continuation.finish()
        }
    }

    func preload() async {}
}

/// Streaming fails before any text: the client answers with `chat`.
private struct BrokenStreamChat: ChatStreaming {
    func chat(
        _ messages: [ChatMessage], format: JSONValue?, maxTokens: Int?, topLogprobs: Int?
    ) async throws -> ChatResponse {
        ChatResponse(message: .init(content: "press #1\ndone"), logprobs: nil)
    }

    func streamChat(_ messages: [ChatMessage], maxTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { $0.finish(throwing: ProviderError.http(404, "")) }
    }

    func preload() async {}
}

/// Writes a scripted turn for each look at the screen.
private struct ScriptedLines: StreamingActing {
    let turns: [[AgentLine]]
    let counter = Counter()

    final class Counter: @unchecked Sendable {
        var turns = 0
    }

    var streamsLines: Bool { true }

    func next(
        task: String, history: [String], screen: String, screenshot: Screenshot?, registry: ActionRegistry
    ) async throws -> AgentStep { .done(nil) }

    func lines(
        task: String, history: [String], screen: String, screenshot: Screenshot?, registry: ActionRegistry,
        mode: AgentMode
    ) -> AsyncThrowingStream<AgentLine, any Error> {
        let turn = counter.turns < turns.count ? turns[counter.turns] : [.step(.done("fine"))]
        counter.turns += 1
        return AsyncThrowingStream { continuation in
            for line in turn { continuation.yield(line) }
            continuation.finish()
        }
    }
}

/// The element listing changes after the first look (a press opened something).
@MainActor
private final class ChangingScreen: ScreenObserving, @unchecked Sendable {
    var looks = 0
    let screens: [String]

    init(_ screens: [String]) {
        self.screens = screens
    }

    func observe() throws -> String {
        defer { looks += 1 }
        return screens[min(looks, screens.count - 1)]
    }
}

struct AgentGrammarTests {
    @Test func parsesEveryCommand() {
        let cases: [(String, AgentStep)] = [
            ("press #12", .act(ActionRequest("ui.press", ["target": "#12"]))),
            ("press \"Save\"", .act(ActionRequest("ui.press", ["target": "Save"]))),
            ("fill #4 \"pizza\"", .act(ActionRequest("ui.fill", ["target": "#4", "text": "pizza"]))),
            ("type \"ciao\"", .act(ActionRequest("text.type", ["text": "ciao"]))),
            ("click 340 210", .act(ActionRequest("mouse.click", ["x": "340", "y": "210"]))),
            ("click 5 6 right", .act(ActionRequest("mouse.click", ["x": "5", "y": "6", "button": "right"]))),
            ("scroll down", .act(ActionRequest("scroll", ["direction": "down"]))),
            ("Scroll UP 3", .act(ActionRequest("scroll", ["direction": "up", "amount": "3"]))),
            ("open app Visual Studio Code", .act(ActionRequest("app.open", ["name": "Visual Studio Code"]))),
            ("open app \"Safari\"", .act(ActionRequest("app.open", ["name": "Safari"]))),
            ("open url apple.com", .act(ActionRequest("url.open", ["url": "apple.com"]))),
            ("key cmd+T", .act(ActionRequest("key.press", ["keys": "cmd+t"]))),
            ("read", .act(ActionRequest("ui.read"))),
            ("done \"Fatto.\"", .done("Fatto.")),
            ("done", .done(nil)),
            ("- press #3", .act(ActionRequest("ui.press", ["target": "#3"]))),
            ("2) press #3", .act(ActionRequest("ui.press", ["target": "#3"]))),
        ]
        for (line, step) in cases {
            #expect(AgentGrammar.parse(line) == .step(step), "\(line)")
        }
    }

    @Test func quotesKeepSpacesAndEscapes() {
        #expect(AgentGrammar.tokens(#"fill #1 "a \"b\" c""#) == ["fill", "#1", #"a "b" c"#])
        #expect(AgentGrammar.tokens("type “ciao mondo”") == ["type", "ciao mondo"])
        #expect(AgentGrammar.tokens(#"type "aperto"#) == nil)
        let empty = ActionRequest("ui.fill", ["target": "#1", "text": ""])
        #expect(AgentGrammar.parse(#"fill #1 """#) == .step(.act(empty)))
    }

    @Test func fillerIsSkippedAndProseIsInvalid() {
        for filler in ["", "   ", "```", "```text", "// thinking"] {
            #expect(AgentGrammar.parse(filler) == nil)
        }
        for prose in ["I will press the button", "press", "press #x", "click 1", "scroll sideways", "key cmd+nope",
                      "open file a.txt", "type \"unterminated"] {
            guard case .invalid = AgentGrammar.parse(prose) else {
                Issue.record("\(prose) parsed as a command")
                continue
            }
        }
    }

    @Test func linesRoundTrip() {
        let requests = [
            ActionRequest("ui.press", ["target": "#2"]),
            ActionRequest("ui.fill", ["target": "#4", "text": #"a "b""#]),
            ActionRequest("scroll", ["direction": "down", "amount": "2"]), ActionRequest("app.open", ["name": "Mail"]),
            ActionRequest("key.press", ["keys": "cmd+shift+t"]), ActionRequest("mouse.click", ["x": "1", "y": "2"]),
        ]
        for request in requests {
            #expect(AgentGrammar.parse(AgentGrammar.line(for: request)) == .step(.act(request)))
        }
    }

    @Test func parserRunsEachLineAsSoonAsItIsComplete() {
        var parser = AgentLineParser()
        #expect(parser.feed("pre").isEmpty)
        #expect(parser.feed("ss #1\nfill #2 \"pi") == [.step(.act(ActionRequest("ui.press", ["target": "#1"])))])
        #expect(parser.feed("zza\"\r\n\ndo") == [
            .step(.act(ActionRequest("ui.fill", ["target": "#2", "text": "pizza"])))
        ])
        #expect(parser.feed("ne \"ok\"").isEmpty)
        #expect(parser.finish() == [.step(.done("ok"))])
        #expect(parser.finish().isEmpty)
    }

    @Test func keyChords() {
        #expect(KeyChord("cmd+t")?.description == "cmd+t")
        #expect(KeyChord("Shift+Cmd+N")?.description == "cmd+shift+n")
        #expect(KeyChord("enter")?.key == "return")
        #expect(KeyChord("cmd++")?.key == "=")
        #expect(KeyChord("ctrl+alt+esc")?.modifiers == [.control, .option])
        #expect(KeyChord("return")?.virtualKey == 0x24)
        #expect(KeyChord("cmd") == nil)
        #expect(KeyChord("cmd+a+b") == nil)
        #expect(KeyChord("hyper+t") == nil)
    }

    @MainActor @Test func agentOnlyActionsStayOutOfRouting() {
        struct KeyOnly: AgentOnlyAction {
            let id = "key.press"
            let summary = "keys"
            let risk = RiskLevel.moderate
            func run(_ arguments: ActionArguments) async throws {}
        }
        let registry = ActionRegistry([KeyOnly(), FakeAction(id: "app.open", recorder: RunRecorder())])
        #expect(registry.routable.map(\.id) == ["app.open"])
        #expect(registry.all.count == 2)
    }
}

struct StreamedReplyTests {
    @Test func readsOpenAIEvents() {
        let line = #"data: {"choices":[{"delta":{"content":"press"}}]}"#
        #expect(StreamedReply.piece(fromLine: line, format: .openAI) == .text("press"))
        #expect(StreamedReply.piece(fromLine: "data: [DONE]", format: .openAI) == .end)
        #expect(StreamedReply.piece(fromLine: ": keep-alive", format: .openAI) == .nothing)
        let error = #"data: {"error":{"message":"bad"}}"#
        #expect(StreamedReply.piece(fromLine: error, format: .openAI) == .failure("bad"))
    }

    @Test func readsAnthropicEvents() {
        let delta = ##"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"#1"}}"##
        #expect(StreamedReply.piece(fromLine: delta, format: .anthropic) == .text("#1"))
        #expect(StreamedReply.piece(fromLine: "event: message_stop", format: .anthropic) == .nothing)
        #expect(StreamedReply.piece(fromLine: #"data: {"type":"message_stop"}"#, format: .anthropic) == .end)
        #expect(StreamedReply.piece(fromLine: #"data: {"type":"ping"}"#, format: .anthropic) == .nothing)
    }

    @Test func readsOllamaLines() {
        let piece = StreamedReply.piece(fromLine: #"{"message":{"content":"done"},"done":false}"#, format: .ollama)
        #expect(piece == .text("done"))
        let last = StreamedReply.piece(fromLine: #"{"message":{"content":""},"done":true}"#, format: .ollama)
        #expect(last.isEnd)
    }

    @Test func streamsOrFallsBackToOneReply() async throws {
        var pieces: [String] = []
        for try await piece in ChunkedChat(pieces: ["pr", "ess #1\n"]).chatDeltas([], maxTokens: nil) {
            pieces.append(piece)
        }
        #expect(pieces == ["pr", "ess #1\n"])
        var fallback = ""
        for try await piece in BrokenStreamChat().chatDeltas([], maxTokens: nil) { fallback += piece }
        #expect(fallback == "press #1\ndone")
    }
}

@MainActor
struct StreamingAgentTests {
    let recorder = RunRecorder()
    let audit = MemoryAuditLog()

    private func registry() -> ActionRegistry {
        ActionRegistry([
            FakeAction(id: "ui.press", risk: .moderate, parameters: [ActionParameter("target")], recorder: recorder),
            FakeAction(
                id: "ui.fill", risk: .moderate,
                parameters: [ActionParameter("target"), ActionParameter("text", sensitive: true)], recorder: recorder
            ),
            FakeAction(
                id: "shell.run", risk: .dangerous, parameters: [ActionParameter("command")], recorder: recorder
            ),
        ])
    }

    private func engine(_ agent: any Acting, screens: [String] = ["[1] button \"OK\"\n[2] field \"Cerca\""])
        -> CommandEngine {
        CommandEngine(registry: registry(), agent: agent, observer: ChangingScreen(screens), audit: audit)
    }

    @Test func lineAgentStreamsLinesFromTheModel() async throws {
        let agent = LineAgent(client: ChunkedChat(pieces: ["fill #2 \"piz", "za\"\npress #1\ndo", "ne \"Fatto.\""]))
        var lines: [AgentLine] = []
        let stream = agent.lines(
            task: "x", history: [], screen: "", screenshot: nil, registry: registry(), mode: .background
        )
        for try await line in stream {
            lines.append(line)
        }
        #expect(lines == [
            .step(.act(ActionRequest("ui.fill", ["target": "#2", "text": "pizza"]))),
            .step(.act(ActionRequest("ui.press", ["target": "#1"]))),
            .step(.done("Fatto.")),
        ])
    }

    @Test func everyLineRunsThroughTheEngineInOrder() async throws {
        let agent = ScriptedLines(turns: [[
            .step(.act(ActionRequest("ui.fill", ["target": "#2", "text": "pizza"]))),
            .step(.act(ActionRequest("shell.run", ["command": "rm -rf ~"]))),
            .invalid("I think that's it"),
            .step(.act(ActionRequest("ui.press", ["target": "#1"]))),
            .step(.done("Fatto.")),
        ]])
        let summary = try await engine(agent).runAgent("cerca pizza").get()
        #expect(summary == "Fatto.")
        #expect(recorder.runs == [["target": "#2", "text": "pizza"], ["target": "#1"]])
        let entries = await audit.entries
        #expect(entries.map(\.actionID) == ["ui.fill", "ui.press"])
        #expect(entries.first?.arguments["text"] == "‹redacted›")
    }

    @Test func linesForAChangedScreenWaitForAFreshLook() async throws {
        // After the press, element #2 is no longer the search field: the fill is skipped and the turn ends.
        let agent = ScriptedLines(turns: [
            [
                .step(.act(ActionRequest("ui.press", ["target": "#1"]))),
                .step(.act(ActionRequest("ui.fill", ["target": "#2", "text": "pizza"]))),
            ],
            [.step(.done("Fatto."))],
        ])
        let screens = ["[1] button \"OK\"\n[2] field \"Cerca\"", "[1] button \"Chiudi\"\n[2] link \"Aiuto\""]
        let summary = try await engine(agent, screens: screens).runAgent("x").get()
        #expect(summary == "Fatto.")
        #expect(recorder.runs == [["target": "#1"]])
        #expect(agent.counter.turns == 2)
    }

    @Test func modelThatNeverWritesCommandsFails() async {
        let agent = ScriptedLines(turns: [[.invalid("Sure!")], [.invalid("Here you go")]])
        let result = await engine(agent).runAgent("x")
        #expect(throws: ActionError.self) { try result.get() }
        #expect(recorder.runs.isEmpty)
    }

    @Test func jevAgentStreamsItsFallback() async throws {
        struct NoJev: JevDeciding {
            func decide(state: String, questions: [String: JevQuestion]) async throws -> [String: JevAnswer] {
                throw ProviderError.emptyResponse
            }
        }
        let fallback = LineAgent(client: ChunkedChat(pieces: ["press #1\n", "done"]))
        let agent = JevAgent(jev: NoJev(), fallback: fallback)
        #expect(agent.streamsLines)
        #expect(!JevAgent(jev: NoJev(), fallback: ModelAgent(client: ChunkedChat(pieces: []))).streamsLines)
        let summary = try await engine(agent).runAgent("premi OK").get()
        #expect(summary == nil)
        #expect(recorder.runs == [["target": "#1"]])
    }

    @Test func cancelledStreamingAgentStops() async {
        let agent = ScriptedLines(turns: [[.step(.act(ActionRequest("ui.press", ["target": "#1"])))]])
        let engine = engine(agent)
        let task = Task { await engine.runAgent("premi OK") }
        task.cancel()
        await #expect(throws: ActionError.cancelled) { try await task.value.get() }
    }
}
