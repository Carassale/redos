import Foundation

/// Which on-device recognizer RedOS uses: SpeechAnalyzer from macOS 26, SFSpeechRecognizer (on-device only)
/// before. Both feed the same `TranscriptSegments`, so the rest of the app sees one transcript.
public enum SpeechBackend: String, Sendable, Equatable {
    case analyzer
    case recognizer

    /// Development only, to try the macOS 14–25 path on a newer Mac: `REDOS_SPEECH_BACKEND=recognizer`.
    public static let overrideKey = "REDOS_SPEECH_BACKEND"

    /// SpeechAnalyzer from macOS 26; the override can only choose the older recognizer, never SpeechAnalyzer on a
    /// system that lacks it.
    public static func forSystem(major: Int, environment: [String: String] = [:]) -> SpeechBackend {
        guard major >= 26 else { return .recognizer }
        return environment[overrideKey]?.lowercased() == SpeechBackend.recognizer.rawValue ? .recognizer : .analyzer
    }

    public static var current: SpeechBackend {
        forSystem(
            major: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            environment: ProcessInfo.processInfo.environment
        )
    }
}

/// One update of a recognizer: the text of a segment (a sentence for SpeechAnalyzer, one recognition request for
/// SFSpeechRecognizer), until it is final.
public struct TranscriptUpdate: Sendable, Equatable {
    public let segment: Int
    public let text: String
    public let isFinal: Bool

    public init(segment: Int, text: String, isFinal: Bool) {
        self.segment = segment
        self.text = text
        self.isFinal = isFinal
    }
}

/// The transcript so far, built from updates that may arrive out of order: a request that has just ended can
/// report its final text after the next one has started.
public struct TranscriptSegments: Sendable, Equatable {
    private var texts: [Int: String] = [:]
    private var finished: Set<Int> = []

    public init() {}

    /// Applies an update; returns the segment's text when it has just become final (once per segment).
    @discardableResult
    public mutating func apply(_ update: TranscriptUpdate) -> String? {
        guard !finished.contains(update.segment) else { return nil }
        texts[update.segment] = update.text
        guard update.isFinal else { return nil }
        finished.insert(update.segment)
        return update.text
    }

    /// Every segment in order, final or not.
    public var transcript: String {
        Self.join(texts.keys.sorted().compactMap { texts[$0] })
    }

    /// The segments that are not final yet.
    public var volatile: String {
        Self.join(texts.keys.sorted().filter { !finished.contains($0) }.compactMap { texts[$0] })
    }

    /// SpeechAnalyzer's segments carry their own leading space, SFSpeechRecognizer's do not.
    static func join(_ parts: [String]) -> String {
        parts.reduce(into: "") { text, part in
            guard !part.isEmpty else { return }
            if !text.isEmpty, text.last?.isWhitespace == false, part.first?.isWhitespace == false { text += " " }
            text += part
        }.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// When to close an SFSpeechRecognizer request and open the next one: after a pause in speech (the partial text
/// has not changed for a while), or before a request grows too long. Calls can last an hour; a request should not.
public struct PauseSegmenter: Sendable {
    public var pause: Duration
    public var longest: Duration
    private var started: ContinuousClock.Instant
    private var lastChange: ContinuousClock.Instant
    private var text = ""

    public init(
        pause: Duration = .milliseconds(1200), longest: Duration = .seconds(50), now: ContinuousClock.Instant = .now
    ) {
        self.pause = pause
        self.longest = longest
        started = now
        lastChange = now
    }

    /// A new partial text of the current request.
    public mutating func heard(_ partial: String, at now: ContinuousClock.Instant = .now) {
        guard partial != text else { return }
        text = partial
        lastChange = now
    }

    /// true when the current request should end: there is text and the speaker paused, or it is too long.
    public func shouldEnd(at now: ContinuousClock.Instant = .now) -> Bool {
        guard !text.isEmpty else { return false }
        return now - lastChange >= pause || now - started >= longest
    }

    /// The next request starts.
    public mutating func restart(at now: ContinuousClock.Instant = .now) {
        started = now
        lastChange = now
        text = ""
    }
}
