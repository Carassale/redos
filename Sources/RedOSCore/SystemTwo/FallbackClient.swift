import Foundation

/// A model that may not be there (Ollama not installed, not running, or without the model), with another one to
/// use instead: the request goes to `fallback` only when `primary` is unavailable, never when it answered.
public struct FallbackClient: ChatStreaming {
    private let primary: any ChatCompleting
    private let fallback: any ChatCompleting

    public init(primary: any ChatCompleting, fallback: any ChatCompleting) {
        self.primary = primary
        self.fallback = fallback
    }

    /// Not running or not reachable, or a model it does not have.
    public static func isUnavailable(_ error: any Error) -> Bool {
        switch error as? ProviderError {
        case .unreachable, .http(404, _): true
        default: false
        }
    }

    public func chat(
        _ messages: [ChatMessage], format: JSONValue?, maxTokens: Int?, topLogprobs: Int?
    ) async throws -> ChatResponse {
        do {
            return try await primary.chat(messages, format: format, maxTokens: maxTokens, topLogprobs: topLogprobs)
        } catch where Self.isUnavailable(error) {
            Timing.note("local model unavailable, using the assistant")
            return try await fallback.chat(messages, format: format, maxTokens: maxTokens, topLogprobs: topLogprobs)
        }
    }

    public func streamChat(_ messages: [ChatMessage], maxTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var gotText = false
                do {
                    do {
                        for try await delta in primary.chatDeltas(messages, maxTokens: maxTokens) {
                            gotText = gotText || !delta.isEmpty
                            continuation.yield(delta)
                        }
                    } catch where !gotText && Self.isUnavailable(error) {
                        Timing.note("local model unavailable, using the assistant")
                        for try await delta in fallback.chatDeltas(messages, maxTokens: maxTokens) {
                            continuation.yield(delta)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func preload() async {
        await primary.preload()
    }
}
