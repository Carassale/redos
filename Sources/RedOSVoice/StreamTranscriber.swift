@preconcurrency import AVFoundation

/// Receives audio from any source, on any thread.
public typealias AudioSink = @Sendable (AVAudioPCMBuffer) -> Void

/// Continuous on-device transcription of one audio source (a call can last an hour): every finished
/// sentence is reported once, the sentence in progress is reported as it changes.
@MainActor
public final class StreamTranscriber {
    /// Text of the sentence in progress, or "" once it is final.
    public var onVolatile: ((String) -> Void)?
    public var onFinal: ((String) -> Void)?

    private var session: (any TranscriptionSession)?
    private var segments = TranscriptSegments()

    public init() {}

    /// Returns where the source should send its audio.
    public func start(locale: Locale) async throws -> AudioSink {
        segments = TranscriptSegments()
        let session = try await Transcription.start(locale: locale, onDownload: nil) { [weak self] update in
            self?.apply(update)
        }
        self.session = session
        return session.sink
    }

    private func apply(_ update: TranscriptUpdate) {
        let final = segments.apply(update)
        onVolatile?(segments.volatile)
        if let final = final?.trimmingCharacters(in: .whitespacesAndNewlines), !final.isEmpty { onFinal?(final) }
    }

    /// Finishes the sentence in progress, then stops.
    public func stop() async {
        await session?.finish()
        session = nil
    }
}
