import Foundation
import RedOSActions
@testable import RedOSCore
import Testing

struct ClaudeCodeTests {
    @Test func noToolsNoSettingsNoSessions() {
        let arguments = ClaudeCodeClient.arguments(model: "haiku", effort: "low", system: "Be brief.")
        #expect(arguments.starts(with: ["-p", "--model", "haiku"]))
        for flag in ["--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence"] {
            #expect(arguments.contains(flag))
        }
        let tools = arguments.firstIndex(of: "--tools").map { arguments[$0 + 1] }
        #expect(tools == "")
        let sources = arguments.firstIndex(of: "--setting-sources").map { arguments[$0 + 1] }
        #expect(sources == "")
        #expect(arguments.suffix(4) == ["--system-prompt", "Be brief.", "--effort", "low"])
        #expect(!ClaudeCodeClient.arguments(model: "haiku", effort: nil, system: "").contains("--effort"))
    }

    @Test func systemMessagesBecomeTheSystemPrompt() throws {
        let image = Data([0xFF, 0xD8, 0xFF])
        let request = ClaudeCodeClient.request(
            [.system("Rules."), .user("Hello", images: [image])], wantsJSON: true
        )
        #expect(request.system == "Rules.")
        #expect(request.input.last == 0x0A)
        let line = try JSONDecoder().decode(JSONValue.self, from: request.input)
        #expect(line["type"]?.string == "user")
        guard case .array(let content)? = line["message"]?["content"] else {
            Issue.record("no content")
            return
        }
        #expect(content.count == 2)
        #expect(content[0]["text"]?.string == "Hello\n\nReply with a single JSON object only.")
        #expect(content[1]["source"]?["data"]?.string == image.base64EncodedString())
    }

    @Test func severalTurnsKeepTheirRoles() throws {
        let request = ClaudeCodeClient.request(
            [.user("Who wrote it?"), .assistant("Manzoni."), .user("When?")], wantsJSON: false
        )
        let line = try JSONDecoder().decode(JSONValue.self, from: request.input)
        guard case .array(let content)? = line["message"]?["content"] else {
            Issue.record("no content")
            return
        }
        #expect(content[0]["text"]?.string == "USER:\nWho wrote it?\n\nASSISTANT:\nManzoni.\n\nUSER:\nWhen?")
        #expect(request.system.isEmpty)
    }

    @Test func readsTheStream() {
        let delta = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"#
            + #""delta":{"type":"text_delta","text":"Par"}}}"#
        #expect(ClaudeCodeClient.event(delta) == .text("Par"))
        let thinking = #"{"type":"stream_event","event":{"delta":{"type":"thinking_delta","thinking":"x"}}}"#
        #expect(ClaudeCodeClient.event(thinking) == nil)
        #expect(ClaudeCodeClient.event(#"{"type":"system","subtype":"init"}"#) == nil)
        #expect(ClaudeCodeClient.event("not json") == nil)
        let success = #"{"type":"result","subtype":"success","is_error":false,"result":"Parigi"}"#
        #expect(ClaudeCodeClient.event(success) == .finished)
        let limit = #"{"type":"result","subtype":"success","is_error":true,"result":"Usage limit reached"}"#
        #expect(ClaudeCodeClient.event(limit) == .failed("Usage limit reached"))
        let turns = #"{"type":"result","subtype":"error_max_turns"}"#
        #expect(ClaudeCodeClient.event(turns) == .failed("error_max_turns"))
    }

    @Test func subscriptionNotAPIKey() {
        let environment = ClaudeCodeProcess.environment(executable: URL(filePath: "/Users/me/.local/bin/claude"))
        #expect(environment["ANTHROPIC_API_KEY"] == nil)
        #expect(environment["ANTHROPIC_AUTH_TOKEN"] == nil)
        #expect(environment["PATH"]?.hasPrefix("/Users/me/.local/bin:") == true)
    }

    @Test func providerNeedsTheCLI() {
        let configuration = SystemTwoConfiguration(provider: .claudeCode, model: "haiku", claudePath: "/nonexistent")
        #expect(throws: ProviderError.self) { try configuration.client() }
        #expect(!SystemTwoProvider.claudeCode.needsAPIKey)
        #expect(SystemTwoProvider(rawValue: "claude-code") == .claudeCode)
    }
}

/// System Two through the Claude Code CLI and the user's subscription: `make test-live-claude`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["REDOS_CLAUDE_PATH"] != nil), .serialized)
struct LiveClaudeCodeTests {
    private let registry = ActionRegistry(SystemActions.all)
    private let client = ClaudeCodeClient(
        executable: URL(filePath: ProcessInfo.processInfo.environment["REDOS_CLAUDE_PATH"] ?? ""),
        model: ProcessInfo.processInfo.environment["REDOS_CLAUDE_MODEL"] ?? "haiku"
    )

    @Test func plans() async throws {
        try await LiveSystemTwo.expectPlan("apri chrom e naviga su google.com", client: client, registry: registry)
    }

    @Test func answersQuestions() async throws {
        try await LiveSystemTwo.expectAnswer("quanto fa 17 per 23?", client: client, registry: registry)
    }

    @Test func useTheMac() async throws {
        let planner = ModelPlanner(client: client, workStyle: .useTheMac)
        for input in ["chi ha scritto i Promessi Sposi?", "che tempo fa domani a Torino?"] {
            let result = try await planner.plan(input, registry: registry)
            #expect(result.research != nil, "\(input) -> \(result)")
        }
        let task = try await planner.plan("scrivi a Marco su Teams che arrivo tra 5 minuti", registry: registry)
        #expect(task.needsScreen || !task.steps.isEmpty, "\(task)")
    }

    @Test func streams() async throws {
        var pieces = 0
        var text = ""
        for try await piece in client.streamChat([.user("Conta da 1 a 30, separati da virgole.")], maxTokens: nil) {
            pieces += 1
            text += piece
        }
        #expect(pieces > 1)
        #expect(text.contains("30"))
    }

    @Test func latency() async throws {
        for input in ["chi ha scritto i Promessi Sposi?", "apri Note e scrivi ciao", "meteo di Roma domani"] {
            let start = ContinuousClock.now
            let result = try await ModelPlanner(client: client).plan(input, registry: registry)
            print("[live] claude \(ContinuousClock.now - start) \(input) -> \(result)")
        }
    }
}
