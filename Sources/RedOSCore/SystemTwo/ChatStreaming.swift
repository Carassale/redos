import Foundation

/// Clients that can return the reply as it is written (Ollama, OpenAI-compatible, Anthropic).
public protocol ChatStreaming: ChatCompleting {
    /// Pieces of the reply text, in order.
    func streamChat(_ messages: [ChatMessage], maxTokens: Int?) -> AsyncThrowingStream<String, any Error>
}

extension ChatCompleting {
    /// The reply as it is written. Clients that cannot stream, and streams that fail before any text (an old
    /// server, a proxy that buffers), give the whole reply in one piece from `chat`.
    public func chatDeltas(_ messages: [ChatMessage], maxTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        guard let streaming = self as? any ChatStreaming else {
            return Self.single { try await chat(messages, format: nil, maxTokens: maxTokens, topLogprobs: nil) }
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                var gotText = false
                do {
                    for try await delta in streaming.streamChat(messages, maxTokens: maxTokens) {
                        gotText = gotText || !delta.isEmpty
                        continuation.yield(delta)
                    }
                    continuation.finish()
                } catch where !gotText && !(error is CancellationError) && !Task.isCancelled {
                    do {
                        let reply = try await chat(messages, format: nil, maxTokens: maxTokens, topLogprobs: nil)
                        continuation.yield(reply.message.content)
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func single(
        _ reply: @escaping @Sendable () async throws -> ChatResponse
    ) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(try await reply().message.content)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Reading streamed HTTP replies: server-sent events (OpenAI, Anthropic) and JSON lines (Ollama).
enum StreamedReply {
    enum Format {
        case openAI, anthropic, ollama
    }

    struct Piece: Equatable {
        let text: String?
        let isEnd: Bool
        let error: String?

        static func text(_ text: String) -> Self { Self(text: text, isEnd: false, error: nil) }
        static let end = Self(text: nil, isEnd: true, error: nil)
        static let nothing = Self(text: nil, isEnd: false, error: nil)
        static func failure(_ message: String) -> Self { Self(text: nil, isEnd: false, error: message) }
    }

    /// One line of the reply body; `.nothing` for keep-alives, event names and other events.
    static func piece(fromLine line: String, format: Format) -> Piece {
        let payload: Substring
        switch format {
        case .ollama:
            payload = Substring(line)
        case .openAI, .anthropic:
            guard line.hasPrefix("data:") else { return .nothing }
            payload = line.dropFirst(5).drop { $0 == " " }
            if payload == "[DONE]" { return .end }
        }
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return .nothing }
        return piece(from: object, format: format)
    }

    private static func piece(from object: [String: Any], format: Format) -> Piece {
        if let error = object["error"] {
            let message = (error as? [String: Any])?["message"] as? String ?? String(describing: error)
            return .failure(message)
        }
        switch format {
        case .openAI:
            let choices = object["choices"] as? [[String: Any]]
            let delta = choices?.first?["delta"] as? [String: Any]
            return (delta?["content"] as? String).map(Piece.text) ?? .nothing
        case .anthropic:
            switch object["type"] as? String {
            case "content_block_delta":
                let delta = object["delta"] as? [String: Any]
                return (delta?["text"] as? String).map(Piece.text) ?? .nothing
            case "message_stop": return .end
            default: return .nothing
            }
        case .ollama:
            let message = object["message"] as? [String: Any]
            return Piece(text: message?["content"] as? String, isEnd: object["done"] as? Bool == true, error: nil)
        }
    }

    /// Sends `request` and yields the reply text piece by piece.
    static func stream(
        _ request: URLRequest, format: Format, service: String, session: URLSession
    ) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response): (URLSession.AsyncBytes, URLResponse)
                    do {
                        (bytes, response) = try await session.bytes(for: request)
                    } catch {
                        throw ProviderError.unreachable(service)
                    }
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200..<300).contains(status) else { throw ProviderError.http(status, "") }
                    for try await line in bytes.lines {
                        let piece = piece(fromLine: line, format: format)
                        if let error = piece.error { throw ProviderError.commandFailed(error) }
                        if let text = piece.text, !text.isEmpty { continuation.yield(text) }
                        if piece.isEnd { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
