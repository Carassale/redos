import Testing
import RedOSCore
@testable import RedOSVoice

@Suite struct SpeechFallbackTests {
    @Test func analyzerFromMacOS26RecognizerBefore() {
        #expect(SpeechBackend.forSystem(major: 26) == .analyzer)
        #expect(SpeechBackend.forSystem(major: 27) == .analyzer)
        #expect(SpeechBackend.forSystem(major: 15) == .recognizer)
        #expect(SpeechBackend.forSystem(major: 14) == .recognizer)
    }

    @Test func analyzerSegmentsKeepTheirSpaces() {
        var segments = TranscriptSegments()
        segments.apply(TranscriptUpdate(segment: 0, text: "Apri", isFinal: false))
        #expect(segments.transcript == "Apri")
        #expect(segments.apply(TranscriptUpdate(segment: 0, text: "Apri Safari.", isFinal: true)) == "Apri Safari.")
        segments.apply(TranscriptUpdate(segment: 1, text: " Poi vai", isFinal: false))
        #expect(segments.transcript == "Apri Safari. Poi vai")
        #expect(segments.volatile == "Poi vai")
    }

    @Test func recognizerRequestsAreJoinedWithASpace() {
        var segments = TranscriptSegments()
        segments.apply(TranscriptUpdate(segment: 0, text: "manda una mail", isFinal: true))
        segments.apply(TranscriptUpdate(segment: 1, text: "a Luca", isFinal: false))
        #expect(segments.transcript == "manda una mail a Luca")
    }

    @Test func aLateFinalStaysInOrderAndCountsOnce() {
        var segments = TranscriptSegments()
        segments.apply(TranscriptUpdate(segment: 0, text: "apri il", isFinal: false))
        // The next request starts before the previous one reports its final text.
        segments.apply(TranscriptUpdate(segment: 1, text: "risultato", isFinal: false))
        #expect(segments.apply(TranscriptUpdate(segment: 0, text: "apri il primo", isFinal: true)) == "apri il primo")
        #expect(segments.transcript == "apri il primo risultato")
        #expect(segments.volatile == "risultato")
        #expect(segments.apply(TranscriptUpdate(segment: 0, text: "apri il primo", isFinal: true)) == nil)
        #expect(segments.transcript == "apri il primo risultato")
    }

    @Test func emptyFinalsAddNothing() {
        var segments = TranscriptSegments()
        segments.apply(TranscriptUpdate(segment: 0, text: "", isFinal: true))
        segments.apply(TranscriptUpdate(segment: 1, text: "stop", isFinal: false))
        #expect(segments.transcript == "stop")
    }

    @Test func requestsEndOnAPauseOrWhenTooLong() {
        let start = ContinuousClock.now
        var segmenter = PauseSegmenter(pause: .milliseconds(1200), longest: .seconds(50), now: start)
        #expect(!segmenter.shouldEnd(at: start + .seconds(5)))  // silence, nothing heard yet
        segmenter.heard("apri", at: start + .seconds(1))
        #expect(!segmenter.shouldEnd(at: start + .milliseconds(1500)))
        segmenter.heard("apri Safari", at: start + .milliseconds(1800))
        segmenter.heard("apri Safari", at: start + .milliseconds(2500))  // unchanged: still the pause
        #expect(!segmenter.shouldEnd(at: start + .milliseconds(2900)))
        #expect(segmenter.shouldEnd(at: start + .milliseconds(3000)))
        segmenter.restart(at: start + .seconds(3))
        #expect(!segmenter.shouldEnd(at: start + .seconds(10)))
        var talker = PauseSegmenter(pause: .seconds(2), longest: .seconds(50), now: start)
        for second in 1...51 { talker.heard("parola \(second)", at: start + .seconds(second)) }
        #expect(talker.shouldEnd(at: start + .seconds(51)))
    }
}

/// The development switches that run the macOS 14 paths on a newer Mac, and never the other way round.
@Suite struct MacOS14SwitchTests {
    @Test func theRecognizerCanBeForcedOnNewerSystemsOnly() {
        let forced = [SpeechBackend.overrideKey: "recognizer"]
        #expect(SpeechBackend.forSystem(major: 26, environment: forced) == .recognizer)
        #expect(SpeechBackend.forSystem(major: 27, environment: ["REDOS_SPEECH_BACKEND": "Recognizer"]) == .recognizer)
        #expect(SpeechBackend.forSystem(major: 26, environment: ["REDOS_SPEECH_BACKEND": "anything"]) == .analyzer)
        #expect(SpeechBackend.forSystem(major: 15, environment: [SpeechBackend.overrideKey: "analyzer"]) == .recognizer)
    }

    @Test func theLegacyAppRunsOnMacOS14OrWhenForced() {
        #expect(LaunchStyle.forSystem(major: 14) == .legacy)
        #expect(LaunchStyle.forSystem(major: 15) == .modern)
        #expect(LaunchStyle.forSystem(major: 26) == .modern)
        #expect(LaunchStyle.forSystem(major: 26, environment: [LaunchStyle.overrideKey: "1"]) == .legacy)
        #expect(LaunchStyle.forSystem(major: 26, environment: [LaunchStyle.overrideKey: "0"]) == .modern)
    }
}
