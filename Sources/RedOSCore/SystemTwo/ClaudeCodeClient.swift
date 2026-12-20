import Foundation

/// Claude through the user's own Claude Code CLI (`claude -p`), signed in with their claude.ai subscription: no
/// API key, and use counts against the plan's limits. Each call is a fresh process with tools, MCP servers,
/// settings, slash commands and saved sessions turned off, so requests never share context or touch files.
public struct ClaudeCodeClient: ChatCompleting, ChatStreaming, ModelListing {
    /// Aliases the CLI resolves to the newest model of each family.
    public static let models = ["haiku", "sonnet", "opus"]

    private let executable: URL
    private let model: String
    private let effort: String?
    private let timeout: Duration

    /// `effort` (low, medium, high…) trades thinking time for speed; nil keeps the model's default.
    public init(executable: URL, model: String, effort: String? = nil, timeout: Duration = .seconds(300)) {
        self.executable = executable
        self.model = model
        self.effort = effort
        self.timeout = timeout
    }

    public func chat(
        _ messages: [ChatMessage], format: JSONValue?, maxTokens: Int?, topLogprobs: Int?
    ) async throws -> ChatResponse {
        let request = Self.request(messages, wantsJSON: format != nil)
        var text = ""
        let progress = ActivityReporter.handler
        for try await piece in run(request) {
            let before = text.count
            text += piece
            AnswerStream.writing?.yield(piece)
            // Only long replies (diagrams) report progress, every ~1000 characters.
            if text.count >= 1000, text.count / 1000 != before / 1000, let progress {
                await progress(.receiving(characters: text.count))
            }
        }
        guard !text.isEmpty else { throw ProviderError.emptyResponse }
        return ChatResponse(message: .init(content: text), logprobs: nil)
    }

    public func streamChat(_ messages: [ChatMessage], maxTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        run(Self.request(messages, wantsJSON: false))
    }

    /// Nothing to load ahead: every call starts its own process.
    public func preload() async {}

    public func listModels() async throws -> [String] {
        Self.models
    }

    private func run(_ request: Request) -> AsyncThrowingStream<String, any Error> {
        ClaudeCodeProcess.stream(
            executable: executable, arguments: Self.arguments(model: model, effort: effort, system: request.system),
            input: request.input, timeout: timeout
        )
    }

    // MARK: - Request and reply format

    struct Request: Equatable {
        let system: String
        let input: Data
    }

    static func arguments(model: String, effort: String?, system: String) -> [String] {
        var arguments = [
            "-p", "--model", model,
            "--input-format", "stream-json", "--output-format", "stream-json",
            "--include-partial-messages", "--verbose",
            "--tools", "", "--strict-mcp-config", "--setting-sources", "",
            "--disable-slash-commands", "--no-session-persistence",
            "--system-prompt", system,
        ]
        if let effort { arguments += ["--effort", effort] }
        return arguments
    }

    /// System messages become the system prompt; the rest goes in one user message, with role labels when there
    /// is more than one turn, and the images after the text.
    static func request(_ messages: [ChatMessage], wantsJSON: Bool) -> Request {
        let system = messages.filter { $0.role == "system" }.map(\.content).joined(separator: "\n\n")
        let turns = messages.filter { $0.role != "system" }
        var prompt = turns.count == 1
            ? turns[0].content
            : turns.map { "\($0.role.uppercased()):\n\($0.content)" }.joined(separator: "\n\n")
        if wantsJSON { prompt += "\n\nReply with a single JSON object only." }
        var content: [JSONValue] = [.object(["type": "text", "text": .string(prompt)])]
        for image in turns.flatMap({ $0.images ?? [] }) {
            content.append(.object([
                "type": "image",
                "source": .object([
                    "type": "base64", "media_type": "image/jpeg", "data": .string(image.base64EncodedString()),
                ]),
            ]))
        }
        let line: JSONValue = .object([
            "type": "user", "message": .object(["role": "user", "content": .array(content)]),
        ])
        var input = (try? JSONEncoder().encode(line)) ?? Data()
        input.append(0x0A)
        return Request(system: system, input: input)
    }

    enum Event: Equatable {
        case text(String)
        case finished
        case failed(String)
    }

    /// One line of `--output-format stream-json`: reply text as it is written, then a closing result.
    static func event(_ line: String) -> Event? {
        guard let data = line.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        switch value["type"]?.string {
        case "stream_event":
            let delta = value["event"]?["delta"]
            guard delta?["type"]?.string == "text_delta", let text = delta?["text"]?.string else { return nil }
            return .text(text)
        case "result":
            if value["is_error"] == .bool(true) || value["subtype"]?.string != "success" {
                let detail = value["result"]?.string ?? value["subtype"]?.string ?? "error"
                return .failed(detail)
            }
            return .finished
        default:
            return nil
        }
    }
}

/// The Claude Code CLI outside of requests: finding it.
public enum ClaudeCodeCLI {
    /// Finds `claude` where its installer puts it, then in the user's login shell PATH (GUI apps do not inherit it).
    public static func locate() async -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
        ]
        if let path = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) {
            return URL(filePath: path)
        }
        let output = try? await CopilotCLI.run(
            URL(filePath: "/bin/zsh"), ["-ilc", "command -v claude"], timeout: .seconds(10), checkStatus: false
        )
        let path = output?.split(separator: "\n").last { $0.hasPrefix("/") }.map(String.init)
        return path.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? URL(filePath: $0) : nil }
    }
}
