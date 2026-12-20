import AVFoundation
import Foundation
import Testing
@testable import RedOSVoice

@Suite struct WhisperTextTests {
    @Test func markersForSilenceAndNoiseAreDropped() {
        #expect(WhisperText.clean(" [Musica] apri   Safari (applausi) ") == "apri Safari")
        #expect(WhisperText.clean("[BLANK_AUDIO]") == "")
        #expect(WhisperText.clean("metti il volume (al 30%)") == "metti il volume (al 30%)")
    }

    @Test func whisperIsAChoiceAndTheSystemIsTheDefault() {
        #expect(SpeechEngine.allCases == [.system, .whisper])
        #expect(WhisperModel.variant.contains("large-v3"))
    }
}

/// Downloads the model (about 630 MB, once) and transcribes speech made with `say`:
/// `REDOS_LIVE_WHISPER=1 swift test --filter LiveWhisperTests`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["REDOS_LIVE_WHISPER"] != nil), .serialized)
struct LiveWhisperTests {
    private func spoken(_ text: String, voice: String = "Alice") throws -> [Float] {
        let file = FileManager.default.temporaryDirectory.appending(path: "redos-whisper-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", file.path, "--data-format=LEF32@16000", text]
        try say.run()
        say.waitUntilExit()
        let audio = try AVAudioFile(forReading: file)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 16000 * 30))
        try audio.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?[0])
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    @Test func italianWithEnglishTermsAndNames() async throws {
        let samples = try spoken("Apri GitHub, fai pull del branch main e manda un messaggio a Marco su Slack.")
        let loading = ContinuousClock.now
        try await WhisperEngine.shared.load()
        print("whisper load: \(ContinuousClock.now - loading)")
        let start = ContinuousClock.now
        let text = try await WhisperEngine.shared.transcribe(
            samples, language: "it", vocabulary: ["GitHub", "Slack", "pull", "branch"]
        )
        print("whisper: \(text) in \(ContinuousClock.now - start)")
        let lower = text.lowercased()
        for word in ["github", "pull", "marco", "slack"] {
            #expect(lower.contains(word), "\(word) missing from: \(text)")
        }
    }
}
