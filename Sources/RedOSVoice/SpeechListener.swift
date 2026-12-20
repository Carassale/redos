import Accelerate
@preconcurrency import AVFoundation
import Speech

public enum VoiceError: Error, LocalizedError, Equatable {
    case unsupportedLocale(String)
    case microphoneUnavailable
    case speechRecognitionDenied
    case onDeviceUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedLocale(let id): String(localized: "Speech recognition is not available for \(id).")
        case .microphoneUnavailable: String(localized: "The microphone is not available.")
        case .speechRecognitionDenied:
            String(localized: "Allow RedOS in System Settings → Privacy & Security → Speech Recognition.")
        case .onDeviceUnavailable(let id):
            String(localized: "Turn on Dictation for \(id) in System Settings → Keyboard (on-device model).")
        }
    }
}

/// On-device speech to text (SpeechAnalyzer from macOS 26, SFSpeechRecognizer before): start while the
/// push-to-talk key is held, stop on release.
@MainActor
public final class SpeechListener {
    public var onTranscript: ((String) -> Void)?
    /// Called once while the on-device model for a new language is downloaded.
    public var onDownload: (() -> Void)?
    /// Microphone level from 0 (silence) to 1 (loud voice), about ten times a second.
    public var onLevel: ((Float) -> Void)?
    /// The model that turns speech into text; applies from the next `start`.
    public var speechEngine: SpeechEngine = .system
    /// Names, apps and terms the model should spell right.
    public var vocabulary: [String] = []

    private var engine = AVAudioEngine()
    private var session: (any TranscriptionSession)?
    private var segments = TranscriptSegments()

    public init() {}

    public static var supportedLocales: [Locale] {
        get async { await SpeechSupport.supportedLocales }
    }

    /// The on-device speech model for `locale` is there.
    public static func isInstalled(_ locale: Locale) async -> Bool {
        await SpeechSupport.isInstalled(locale)
    }

    /// Downloads the on-device speech model for `locale` (otherwise done on first use).
    public static func install(_ locale: Locale) async throws {
        try await SpeechSupport.install(locale)
    }

    public var transcript: String { segments.transcript }

    /// `cancelsEcho` removes what the Mac is playing (RedOS's own voice) from the microphone, so the user can
    /// talk over it.
    public func start(locale: Locale, cancelsEcho: Bool = false) async throws {
        // Callers may poll `transcript` before the model is ready: never show the previous one.
        segments = TranscriptSegments()
        await cancel()
        let session = try await Transcription.start(
            locale: locale, engine: speechEngine, vocabulary: vocabulary, onDownload: onDownload
        ) { [weak self] update in
            guard let self else { return }
            segments.apply(update)
            onTranscript?(transcript)
        }
        segments = TranscriptSegments()
        self.session = session
        try startMicrophone(sink: session.sink, cancelsEcho: cancelsEcho)
    }

    private func startMicrophone(sink: @escaping AudioSink, cancelsEcho: Bool) throws {
        let inputNode = engine.inputNode
        if inputNode.isVoiceProcessingEnabled != cancelsEcho {
            try inputNode.setVoiceProcessingEnabled(cancelsEcho)
        }
        if cancelsEcho {
            // By default voice processing also turns down every other sound, RedOS's voice included.
            inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(
                enableAdvancedDucking: false, duckingLevel: .min
            )
        }
        let microphoneFormat = inputNode.outputFormat(forBus: 0)
        guard microphoneFormat.channelCount > 0 else { throw VoiceError.microphoneUnavailable }
        let level: @Sendable (Float) -> Void = { [weak self] rms in
            // -50 dB is silence, -10 dB a loud voice.
            let normalized = min(max((20 * log10(max(rms, 1e-6)) + 50) / 40, 0), 1)
            Task { @MainActor in self?.onLevel?(normalized) }
        }
        // A tap left from an engine that stopped on its own would make installTap raise an exception.
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(
            onBus: 0, bufferSize: 4096, format: microphoneFormat, block: Self.tap(sink: sink, level: level)
        )
        engine.prepare()
        try engine.start()
    }

    /// Stops listening and returns the final transcript.
    public func stop() async -> String {
        stopAudio()
        await session?.finish()
        session = nil
        return transcript
    }

    public func cancel() async {
        stopAudio()
        await session?.cancel()
        session = nil
    }

    private func stopAudio() {
        onLevel?(0)
        let inputNode = engine.inputNode
        // Also when the engine already stopped on its own (another app took the microphone).
        inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        // The voice-processing unit keeps every app's audio in voice-chat mode until its engine is released.
        guard inputNode.isVoiceProcessingEnabled else { return }
        try? inputNode.setVoiceProcessingEnabled(false)
        engine.reset()
        engine = AVAudioEngine()
    }

    /// Built outside the main actor: the tap runs on the realtime audio thread.
    private nonisolated static func tap(
        sink: @escaping AudioSink, level: @escaping @Sendable (Float) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            if let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 {
                var rms: Float = 0
                vDSP_rmsqv(samples, 1, &rms, vDSP_Length(buffer.frameLength))
                level(rms)
            }
            sink(buffer)
        }
    }
}
