@preconcurrency import AVFoundation
import Speech

/// One on-device speech-to-text session: audio goes into `sink` (from any thread), updates come out through the
/// handler given when it starts. SpeechAnalyzer from macOS 26, SFSpeechRecognizer before (see `SpeechBackend`).
@MainActor
protocol TranscriptionSession: AnyObject {
    /// The format `sink` converts to; the microphone tap converts to it as well.
    var format: AVAudioFormat { get }
    var sink: AudioSink { get }
    /// Finishes the text in progress, then stops.
    func finish() async
    func cancel() async
}

typealias UpdateHandler = @MainActor (TranscriptUpdate) -> Void

@MainActor
enum Transcription {
    /// Starts the session for `engine` (the system's: this Mac's backend). `onDownload` is called once if a
    /// speech model is downloaded first. `vocabulary` (names, apps, terms) helps spell them right.
    static func start(
        locale: Locale, engine: SpeechEngine = .system, vocabulary: [String] = [], onDownload: (() -> Void)?,
        onUpdate: @escaping UpdateHandler
    ) async throws -> any TranscriptionSession {
        if engine == .whisper {
            return try await WhisperSession.start(
                locale: locale, vocabulary: vocabulary, onDownload: onDownload, onUpdate: onUpdate
            )
        }
        if #available(macOS 26, *), SpeechBackend.current == .analyzer {
            return try await AnalyzerSession.start(
                locale: locale, vocabulary: vocabulary, onDownload: onDownload, onUpdate: onUpdate
            )
        }
        return try await RecognizerSession.start(locale: locale, vocabulary: vocabulary, onUpdate: onUpdate)
    }
}

/// What the rest of the app asks about speech models, whatever the backend.
public enum SpeechSupport {
    public static var supportedLocales: [Locale] {
        get async {
            if #available(macOS 26, *), SpeechBackend.current == .analyzer {
                return await SpeechTranscriber.supportedLocales
            }
            return SFSpeechRecognizer.supportedLocales().filter {
                SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true
            }.sorted { $0.identifier < $1.identifier }
        }
    }

    /// The on-device speech model for `locale` is there.
    public static func isInstalled(_ locale: Locale) async -> Bool {
        if #available(macOS 26, *), SpeechBackend.current == .analyzer {
            guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return false }
            let installed = await SpeechTranscriber.installedLocales
            return installed.contains { $0.identifier(.bcp47) == supported.identifier(.bcp47) }
        }
        return SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition == true
    }

    /// Downloads the on-device speech model for `locale` (otherwise done on first use). Before macOS 26 the models
    /// come with Dictation: this only checks that the one for `locale` is there.
    public static func install(_ locale: Locale) async throws {
        if #available(macOS 26, *), SpeechBackend.current == .analyzer {
            guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
                throw VoiceError.unsupportedLocale(locale.identifier)
            }
            let transcriber = SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
            guard await AssetInventory.status(forModules: [transcriber]) != .installed else { return }
            try await AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
            return
        }
        guard SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition == true else {
            throw VoiceError.onDeviceUnavailable(locale.identifier)
        }
    }
}

// MARK: - SpeechAnalyzer (macOS 26)

@available(macOS 26, *)
@MainActor
final class AnalyzerSession: TranscriptionSession {
    let format: AVAudioFormat
    let sink: AudioSink
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private var results: Task<Void, Never>?

    private init(format: AVAudioFormat, analyzer: SpeechAnalyzer, input: AsyncStream<AnalyzerInput>.Continuation) {
        self.format = format
        self.analyzer = analyzer
        self.input = input
        sink = AudioConversion(format: format) { input.yield(AnalyzerInput(buffer: $0)) }.sink
    }

    static func start(
        locale: Locale, vocabulary: [String], onDownload: (() -> Void)?, onUpdate: @escaping UpdateHandler
    ) async throws -> AnalyzerSession {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw VoiceError.unsupportedLocale(locale.identifier)
        }
        let transcriber = SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
        // The installation request is not nil even when the model is already installed.
        if await AssetInventory.status(forModules: [transcriber]) != .installed,
           let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            onDownload?()
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw VoiceError.unsupportedLocale(supported.identifier)
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings = [.general: vocabulary]
            try? await analyzer.setContext(context)
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let session = AnalyzerSession(format: format, analyzer: analyzer, input: continuation)
        session.results = Task {
            var segment = 0
            do {
                for try await result in transcriber.results {
                    let update = TranscriptUpdate(
                        segment: segment, text: String(result.text.characters), isFinal: result.isFinal
                    )
                    onUpdate(update)
                    if result.isFinal { segment += 1 }
                }
            } catch {
                // Analysis ended (cancelled or finished early): keep what was transcribed.
            }
        }
        try await analyzer.start(inputSequence: stream)
        return session
    }

    func finish() async {
        input.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await results?.value
    }

    func cancel() async {
        input.finish()
        await analyzer.cancelAndFinishNow()
        results?.cancel()
    }
}

// MARK: - SFSpeechRecognizer (macOS 14–25)

/// On-device only (`requiresOnDeviceRecognition`): audio never leaves the Mac. One recognition request per
/// stretch of speech, closed on a pause (`PauseSegmenter`), so a long call never runs into a request's limits.
@MainActor
final class RecognizerSession: TranscriptionSession {
    let format: AVAudioFormat
    let sink: AudioSink
    private let recognizer: SFSpeechRecognizer
    private let feed: RequestFeed
    private let onUpdate: UpdateHandler
    private var tasks: [Int: SFSpeechRecognitionTask] = [:]
    private var lastText: [Int: String] = [:]
    private var open: Set<Int> = []
    private var segment = 0
    private var segmenter = PauseSegmenter()
    private var ticker: Task<Void, Never>?

    private let vocabulary: [String]

    private init(
        recognizer: SFSpeechRecognizer, format: AVAudioFormat, vocabulary: [String], onUpdate: @escaping UpdateHandler
    ) {
        self.recognizer = recognizer
        self.vocabulary = vocabulary
        self.format = format
        self.onUpdate = onUpdate
        let feed = RequestFeed()
        self.feed = feed
        sink = AudioConversion(format: format) { feed.append($0) }.sink
    }

    static func start(
        locale: Locale, vocabulary: [String], onUpdate: @escaping UpdateHandler
    ) async throws -> RecognizerSession {
        guard await authorized() else { throw VoiceError.speechRecognitionDenied }
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            throw VoiceError.unsupportedLocale(locale.identifier)
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw VoiceError.onDeviceUnavailable(locale.identifier)
        }
        let session = RecognizerSession(
            recognizer: recognizer, format: SFSpeechAudioBufferRecognitionRequest().nativeAudioFormat,
            vocabulary: vocabulary, onUpdate: onUpdate
        )
        session.begin()
        session.ticker = Task { [weak session] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let session, session.segmenter.shouldEnd() else { continue }
                session.feed.endAudio()
                session.begin()
            }
        }
        return session
    }

    /// Asks for Speech Recognition only now, when the user first speaks to RedOS on this macOS.
    private static func authorized() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }

    private func begin() {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = vocabulary
        let current = segment
        segment += 1
        open.insert(current)
        segmenter.restart()
        feed.replace(with: request)
        tasks[current] = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal == true || (error != nil && result == nil)
            Task { @MainActor in self?.handle(current, text: text, isFinal: isFinal) }
        }
    }

    private func handle(_ index: Int, text: String?, isFinal: Bool) {
        guard open.contains(index) else { return }
        if let text { lastText[index] = text }
        if index == segment - 1, let text { segmenter.heard(text) }
        onUpdate(TranscriptUpdate(segment: index, text: lastText[index] ?? "", isFinal: isFinal))
        guard isFinal else { return }
        open.remove(index)
        tasks[index] = nil
    }

    func finish() async {
        ticker?.cancel()
        feed.endAudio()
        let deadline = ContinuousClock.now + .seconds(3)
        while !open.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        cancelTasks()
    }

    func cancel() async {
        ticker?.cancel()
        feed.endAudio()
        cancelTasks()
    }

    private func cancelTasks() {
        for task in tasks.values { task.cancel() }
        tasks = [:]
        open = []
    }
}

/// The request audio goes to; swapped on the main actor while the audio thread appends.
private final class RequestFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func replace(with request: SFSpeechAudioBufferRecognitionRequest) {
        lock.withLock { self.request = request }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { request?.append(buffer) }
    }

    func endAudio() {
        lock.withLock {
            request?.endAudio()
            request = nil
        }
    }
}

// MARK: - Audio conversion

/// Converts whatever the source delivers to the session's format; the converter is created on the first buffer
/// and again when the source's format changes.
final class AudioConversion: @unchecked Sendable {
    private let format: AVAudioFormat
    private let deliver: @Sendable (AVAudioPCMBuffer) -> Void
    private let lock = NSLock()
    private var converter: AVAudioConverter?

    init(format: AVAudioFormat, deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        self.format = format
        self.deliver = deliver
    }

    var sink: AudioSink { { [self] buffer in convert(buffer) } }

    private func convert(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
        }
        guard let converter, buffer.frameLength > 0 else { return }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        // The input block runs synchronously inside convert(to:error:withInputFrom:).
        nonisolated(unsafe) var consumed = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, converted.frameLength > 0 {
            deliver(converted)
        }
    }
}
