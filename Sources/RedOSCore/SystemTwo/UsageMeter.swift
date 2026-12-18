import Foundation

/// Cloud usage per day: requests and estimated tokens (~4 characters each).
public struct UsageRecord: Codable, Sendable, Equatable {
    public var requests = 0
    public var tokens = 0

    public init(requests: Int = 0, tokens: Int = 0) {
        self.requests = requests
        self.tokens = tokens
    }
}

public actor UsageStore {
    private let file: JSONFileStore<[String: UsageRecord]>

    public init(file: JSONFileStore<[String: UsageRecord]> = JSONFileStore(name: "usage.json", initial: [:])) {
        self.file = file
    }

    public func record(tokens: Int, on date: Date = .now) async throws {
        let day = Self.day(date)
        // Keep about a year of history.
        let oldest = Self.day(date.addingTimeInterval(-370 * 86400))
        try await file.update { days in
            days[day, default: UsageRecord()].requests += 1
            days[day, default: UsageRecord()].tokens += tokens
            days = days.filter { $0.key >= oldest }
        }
    }

    public func today(_ date: Date = .now) async -> UsageRecord {
        await file.load()[Self.day(date)] ?? UsageRecord()
    }

    public func month(_ date: Date = .now) async -> UsageRecord {
        let prefix = String(Self.day(date).prefix(7))
        return await file.load().filter { $0.key.hasPrefix(prefix) }.values.reduce(into: UsageRecord()) {
            $0.requests += $1.requests
            $0.tokens += $1.tokens
        }
    }

    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// Counts cloud calls and switches to the local fallback once the daily request limit is reached.
public struct MeteredClient: ChatStreaming {
    private let inner: any ChatCompleting
    private let fallback: any ChatCompleting
    private let store: UsageStore
    /// 0 means no limit.
    private let dailyLimit: Int

    public init(inner: any ChatCompleting, fallback: any ChatCompleting, store: UsageStore, dailyLimit: Int) {
        self.inner = inner
        self.fallback = fallback
        self.store = store
        self.dailyLimit = dailyLimit
    }

    public func chat(
        _ messages: [ChatMessage], format: JSONValue?, maxTokens: Int?, topLogprobs: Int?
    ) async throws -> ChatResponse {
        if dailyLimit > 0, await store.today().requests >= dailyLimit {
            return try await fallback.chat(messages, format: format, maxTokens: maxTokens, topLogprobs: topLogprobs)
        }
        let start = ContinuousClock.now
        let response: ChatResponse
        do {
            response = try await inner.chat(messages, format: format, maxTokens: maxTokens, topLogprobs: topLogprobs)
        } catch {
            Timing.note("cloud call failed after \(Timing.since(start)) s: \(error.localizedDescription)")
            throw error
        }
        let characters = messages.reduce(response.message.content.count) { $0 + $1.content.count }
        Timing.note("""
            cloud call \(type(of: inner)) \(Timing.since(start)) s, \
            prompt \(characters - response.message.content.count) chars, reply \(response.message.content.count) chars
            """)
        try? await store.record(tokens: characters / 4)
        return response
    }

    /// Streams when the provider can, with the same limit, fallback and usage count as `chat`.
    public func streamChat(_ messages: [ChatMessage], maxTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let overLimit = dailyLimit > 0 ? await store.today().requests >= dailyLimit : false
                let source = overLimit ? fallback : inner
                let start = ContinuousClock.now
                var reply = 0
                var first: String?
                do {
                    for try await delta in source.chatDeltas(messages, maxTokens: maxTokens) {
                        if first == nil { first = Timing.since(start) }
                        reply += delta.count
                        continuation.yield(delta)
                    }
                } catch {
                    Timing.note("cloud stream failed after \(Timing.since(start)) s: \(error.localizedDescription)")
                    continuation.finish(throwing: error)
                    return
                }
                continuation.finish()
                guard !overLimit else { return }
                let prompt = messages.reduce(0) { $0 + $1.content.count }
                Timing.note("""
                    cloud stream \(type(of: inner)) first text \(first ?? "-") s, total \(Timing.since(start)) s, \
                    prompt \(prompt) chars, reply \(reply) chars
                    """)
                try? await store.record(tokens: (prompt + reply) / 4)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func preload() async {
        await inner.preload()
    }
}
