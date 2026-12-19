import Foundation

/// The "Demo" provider: replies written by hand, no model and no network. It lets a new user see the screen agent
/// plan and point at things before setting up anything; for real questions it says how to pick an assistant.
public struct DemoClient: ChatStreaming, ModelListing {
    public static let model = "demo"

    public init() {}

    public func chat(
        _ messages: [ChatMessage], format: JSONValue?, maxTokens: Int?, topLogprobs: Int?
    ) async throws -> ChatResponse {
        ChatResponse(message: .init(content: reply(to: messages, wantsJSON: format != nil)), logprobs: nil)
    }

    /// The same reply, a few words at a time, like a model writing it.
    public func streamChat(_ messages: [ChatMessage], maxTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        let text = reply(to: messages, wantsJSON: false)
        return AsyncThrowingStream { continuation in
            let task = Task {
                for piece in Self.pieces(of: text) {
                    try? await Task.sleep(for: .milliseconds(40))
                    if Task.isCancelled { break }
                    continuation.yield(piece)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func preload() async {}

    public func listModels() async throws -> [String] { [Self.model] }

    // MARK: - Replies

    func reply(to messages: [ChatMessage], wantsJSON: Bool) -> String {
        let system = messages.first { $0.role == "system" }?.content ?? ""
        let user = messages.last { $0.role == "user" }?.content ?? ""
        if system.hasPrefix("You operate a Mac") { return Self.agentLines(for: user) }
        let answer = String(localized: """
            This is the Demo provider: its answers are written by hand and nothing leaves this Mac. \
            To ask anything, choose an assistant in Settings → Models (a local model with Ollama, or a cloud one).
            """)
        guard wantsJSON else { return answer }
        let encoded = (try? JSONEncoder().encode(answer)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "\"\""
        return #"{"steps":[],"answer":\#(encoded)}"#
    }

    /// The line grammar for one turn: press the element whose label best matches the task, then stop.
    static func agentLines(for message: String) -> String {
        // The task with its context: from "Task:" to the history.
        let task = message.firstMatch(of: #/Task:([\s\S]*?)\nCommands already run:/#).map { String($0.1) } ?? ""
        let elements = DemoScreen.elements(in: message)
        guard let best = DemoScreen.bestMatch(for: task, in: elements) else {
            return #"done "\#(String(localized: "Nothing on this screen matches the request."))""#
        }
        // No quotes inside: the summary is itself a quoted string of the line grammar.
        let summary = String(localized: "I would press \(best.label).")
        return "press #\(best.index)\ndone \"\(summary)\""
    }

    static func pieces(of text: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == " " || character == "\n" {
                pieces.append(current)
                current = ""
            }
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}
