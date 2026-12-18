import Foundation

/// Starting before the end of speech: a partial transcript that has stopped changing for a moment and reads as
/// a whole request goes to the fast path and System One (Jev); when they are sure of an action or a screen task,
/// RedOS starts instead of waiting for the 1.5 s pause. Words said after it are corrections ("stop",
/// "no, a Luca", "e poi apri Slack"), handled as always.
public enum EarlyStartGate {
    /// The partial must be unchanged this long (the end-of-speech pause is 1.5 s).
    public static let stableFor: Duration = .milliseconds(350)
    public static let minimumConfidence = 0.9

    /// Words that leave a request open: "apri la", "manda una mail a", "and then".
    private static let openEndings: Set<String> = [
        "e", "ed", "poi", "o", "a", "ad", "al", "allo", "alla", "ai", "agli", "alle", "di", "del", "della", "dei",
        "delle", "da", "dal", "dalla", "in", "nel", "nella", "con", "su", "sul", "sulla", "per", "tra", "fra", "che",
        "il", "lo", "la", "l", "i", "gli", "le", "un", "uno", "una", "mio", "mia", "tuo", "tua", "se", "ma", "anche",
        "and", "then", "or", "to", "the", "an", "of", "on", "with", "for", "at", "from", "into", "my", "your",
        "if", "but", "also",
    ]
    /// A request that starts like a correction, a continuation or a hesitation waits for the end of speech.
    private static let hesitantStarts: Set<String> = [
        "no", "stop", "fermati", "aspetta", "anzi", "cioè", "ehm", "uhm", "e", "poi", "wait", "um", "uh",
        "actually", "and", "then",
    ]

    /// Cheap checks before asking any model.
    public static func looksComplete(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasSuffix(","), !trimmed.hasSuffix("?"), !trimmed.contains("…") else { return false }
        let words = trimmed.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard words.count >= 2, let first = words.first, let last = words.last else { return false }
        return !hesitantStarts.contains(first) && !openEndings.contains(last)
    }

    /// Things to do, when System One is sure; questions wait for the end of speech (they change meaning at the
    /// last word: "che tempo fa… domani").
    public static func allows(_ decision: RouteDecision) -> Bool {
        switch decision {
        case .action(_, let confidence), .multiStep(let confidence), .screenTask(let confidence):
            confidence >= minimumConfidence
        case .noAction, .uncertain, .screenQuestion, .research, .diagram, .lookUp:
            false
        }
    }
}

/// Follows the partial transcripts of one dictation and says when one is worth checking.
public struct EarlyStartTracker: Sendable {
    private var text = ""
    private var changedAt: ContinuousClock.Instant?
    private var checked: Set<String> = []

    public init() {}

    public mutating func heard(_ partial: String, at now: ContinuousClock.Instant) {
        guard partial != text else { return }
        text = partial
        changedAt = now
    }

    /// The partial to check now: stable long enough, complete-looking, not checked yet.
    public mutating func candidate(at now: ContinuousClock.Instant) -> String? {
        guard let changedAt, now - changedAt >= EarlyStartGate.stableFor, !checked.contains(text),
              EarlyStartGate.looksComplete(text)
        else { return nil }
        checked.insert(text)
        return text
    }

    /// Whether `partial` is still what was last heard (the user did not go on meanwhile).
    public func isCurrent(_ partial: String) -> Bool {
        partial == text
    }
}

extension CommandEngine {
    /// Whether a partial transcript is a whole request RedOS can start on: the fast path recognizes it, or System
    /// One (Jev, or the local model) is sure it is an action or a screen task.
    public func isCompleteRequest(_ text: String) async -> Bool {
        guard EarlyStartGate.looksComplete(text) else { return false }
        if parser.parse(text) != nil || parser.parsePlan(text) != nil { return true }
        guard let router, let decision = try? await router.route(text) else { return false }
        return EarlyStartGate.allows(decision)
    }
}
