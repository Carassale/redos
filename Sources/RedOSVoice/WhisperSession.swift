@preconcurrency import AVFoundation
import Foundation
@preconcurrency import WhisperKit

/// Which speech-to-text model turns dictation into text. Both run on this Mac: audio never leaves it.
public enum SpeechEngine: String, CaseIterable, Sendable {
    /// Apple's model (SpeechAnalyzer, or SFSpeechRecognizer before macOS 26): nothing to download, fastest.
    case system
    /// OpenAI's Whisper large-v3 turbo through WhisperKit: better with accents, names and English words in
    /// Italian sentences; about 630 MB downloaded once.
    case whisper
}

/// The Whisper model RedOS uses and where it is kept.
public enum WhisperModel {
    /// Multilingual large-v3 turbo, quantized to 632 MB: the size of a small model, close to large-v3 quality.
    public static let variant = "openai_whisper-large-v3-v20240930_turbo_632MB"
    static let repository = "argmaxinc/whisperkit-coreml"

    static var downloads: URL {
        URL.applicationSupportDirectory.appending(path: "RedOS/Whisper", directoryHint: .isDirectory)
    }

    static var folder: URL {
        downloads.appending(path: "models/\(repository)/\(variant)", directoryHint: .isDirectory)
    }

    /// The model is downloaded and complete enough to load.
    public static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: "AudioEncoder.mlmodelc").path)
            && FileManager.default.fileExists(atPath: folder.appending(path: "TextDecoder.mlmodelc").path)
    }

    /// Downloads the model if it is not there yet, then loads it so the first dictation does not wait.
    public static func install() async throws {
        try await WhisperEngine.shared.load()
    }
}

/// The loaded model, shared by every dictation: loading takes seconds, transcribing a sentence a fraction of one.
actor WhisperEngine {
    static let shared = WhisperEngine()

    private var kit: WhisperKit?

    /// Downloads the model the first time, then loads it once.
    func load() async throws {
        _ = try await pipeline()
    }

    private func pipeline() async throws -> WhisperKit {
        if let kit { return kit }
        if !WhisperModel.isInstalled {
            _ = try await WhisperKit.download(
                variant: WhisperModel.variant, downloadBase: WhisperModel.downloads, from: WhisperModel.repository
            )
        }
        let config = WhisperKitConfig(
            modelFolder: WhisperModel.folder.path, verbose: false, prewarm: true, load: true, download: false
        )
        let kit = try await WhisperKit(config)
        self.kit = kit
        return kit
    }

    /// The text of `samples` (16 kHz mono). `vocabulary` is given to the model as the previous text, which is
    /// how Whisper learns how names and terms are spelled.
    func transcribe(_ samples: [Float], language: String, vocabulary: [String]) async throws -> String {
        let kit = try await pipeline()
        var options = DecodingOptions(
            task: .transcribe, language: language, temperatureFallbackCount: 2, usePrefillPrompt: true,
            detectLanguage: false, skipSpecialTokens: true, withoutTimestamps: true, chunkingStrategy: .vad
        )
        if let tokenizer = kit.tokenizer, !vocabulary.isEmpty {
            let prompt = " " + vocabulary.prefix(60).joined(separator: ", ") + "."
            options.promptTokens = tokenizer.encode(text: prompt)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        }
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        return WhisperText.clean(results.map(\.text).joined(separator: " "))
    }
}

enum WhisperText {
    /// Whisper's reply without the markers it writes for silence or noise, in one line.
    static func clean(_ text: String) -> String {
        let noise = /\[[^\]]*\]|\([^)]*(?:music|musica|silence|silenzio|applausi|applause)[^)]*\)/
            .ignoresCase()
        return text.replacing(noise, with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Whisper does not stream: while the user speaks the audio so far is transcribed again every ~0.7 s (a
/// progressive transcript, like the system's), and once more in full when dictation ends.
@MainActor
final class WhisperSession: TranscriptionSession {
    let format: AVAudioFormat
    let sink: AudioSink
    private let audio: SampleBuffer
    private let language: String
    private let vocabulary: [String]
    private let onUpdate: UpdateHandler
    private var ticker: Task<Void, Never>?
    private var transcribed = 0

    private init(format: AVAudioFormat, language: String, vocabulary: [String], onUpdate: @escaping UpdateHandler) {
        self.format = format
        self.language = language
        self.vocabulary = vocabulary
        self.onUpdate = onUpdate
        let audio = SampleBuffer()
        self.audio = audio
        sink = AudioConversion(format: format) { audio.append($0) }.sink
    }

    static func start(
        locale: Locale, vocabulary: [String], onDownload: (() -> Void)?, onUpdate: @escaping UpdateHandler
    ) async throws -> WhisperSession {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false
        ) else { throw VoiceError.microphoneUnavailable }
        if !WhisperModel.isInstalled { onDownload?() }
        try await WhisperEngine.shared.load()
        let language = locale.language.languageCode?.identifier ?? "it"
        let session = WhisperSession(format: format, language: language, vocabulary: vocabulary, onUpdate: onUpdate)
        session.ticker = Task { [weak session] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                await session?.transcribeProgress()
            }
        }
        return session
    }

    private func transcribeProgress() async {
        let samples = audio.samples
        // At least half a second of new audio, so silence does not keep the model busy.
        guard samples.count - transcribed >= 8000 else { return }
        transcribed = samples.count
        guard let text = try? await WhisperEngine.shared.transcribe(
            samples, language: language, vocabulary: vocabulary
        ), !Task.isCancelled, ticker != nil else { return }
        onUpdate(TranscriptUpdate(segment: 0, text: text, isFinal: false))
    }

    func finish() async {
        ticker?.cancel()
        ticker = nil
        let samples = audio.samples
        guard samples.count >= 4000 else {
            onUpdate(TranscriptUpdate(segment: 0, text: "", isFinal: true))
            return
        }
        let text = (try? await WhisperEngine.shared.transcribe(samples, language: language, vocabulary: vocabulary))
            ?? ""
        onUpdate(TranscriptUpdate(segment: 0, text: text, isFinal: true))
    }

    func cancel() async {
        ticker?.cancel()
        ticker = nil
    }
}

/// The audio of one dictation, appended from the audio thread and read on the main actor.
private final class SampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Float] = []

    var samples: [Float] { lock.withLock { storage } }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let frames = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
        lock.withLock { storage.append(contentsOf: frames) }
    }
}
