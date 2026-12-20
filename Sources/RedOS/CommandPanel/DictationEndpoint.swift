import RedOSCore

/// Ends hands-free dictation when the speaker pauses: `pause` (1.5 s by default) without new words, 6 s
/// without any (counted once RedOS stops talking), 20 s after the first word at most. With `isComplete`, it also
/// ends early, while the user may still be talking, once a partial has been still for 0.35 s and is a whole
/// request (see `EarlyStartGate`).
@MainActor
final class DictationEndpoint {
    private var task: Task<Void, Never>?
    private var checking: Task<Void, Never>?
    private var early = EarlyStartTracker()
    private var firstWord: ContinuousClock.Instant?

    /// `onPause` gets whether anything was heard. `endsOnPause` false: push-to-talk, only the early start ends it.
    func start(
        transcript: @escaping @MainActor () -> String,
        isSpeaking: @escaping @MainActor () -> Bool = { false },
        endsOnPause: Bool = true,
        pause: Duration = .seconds(1.5),
        isComplete: (@MainActor (String) async -> Bool)? = nil,
        onPause: @escaping @MainActor (_ heard: Bool) -> Void
    ) {
        cancel()
        early = EarlyStartTracker()
        firstWord = nil
        task = Task {
            var heard = "", changed = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                let now = ContinuousClock.now
                if transcript() != heard {
                    heard = transcript()
                    changed = now
                    if firstWord == nil, !heard.isEmpty { firstWord = now }
                }
                if let isComplete {
                    checkEarly(heard, at: now, transcript: transcript, isComplete: isComplete, onPause: onPause)
                }
                if heard.isEmpty, isSpeaking() {
                    changed = now
                    continue
                }
                guard endsOnPause else { continue }
                let quiet = now - changed
                let tooLong = firstWord.map { now - $0 > .seconds(20) } ?? false
                if quiet > (heard.isEmpty ? .seconds(6) : pause) || tooLong {
                    guard !Task.isCancelled else { return }
                    cancel()
                    onPause(!heard.isEmpty)
                    return
                }
            }
        }
    }

    /// One check at a time; the request starts only if the user has not gone on meanwhile.
    private func checkEarly(
        _ heard: String, at now: ContinuousClock.Instant, transcript: @escaping @MainActor () -> String,
        isComplete: @escaping @MainActor (String) async -> Bool, onPause: @escaping @MainActor (Bool) -> Void
    ) {
        early.heard(heard, at: now)
        guard checking == nil, let candidate = early.candidate(at: now) else { return }
        checking = Task {
            let complete = await isComplete(candidate)
            checking = nil
            guard complete, !Task.isCancelled, task != nil, transcript() == candidate else { return }
            let speech = firstWord.map { Timing.since($0) } ?? "-"
            Timing.note("dictation early start after \(speech) s of speech, before the 1.5 s pause")
            cancel()
            onPause(true)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        checking?.cancel()
        checking = nil
    }
}
