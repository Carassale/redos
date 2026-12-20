@preconcurrency import AVFoundation
import CoreAudio
import RedOSVoice

/// Listens to the microphone for the wake word while enabled; audio never leaves this Mac.
@MainActor
public final class WakeWordListener {
    public var onDetect: (() -> Void)?
    /// Minimum score (0…1) that counts as the wake word.
    public var threshold: Float

    private let detector: WakeWordDetector
    /// A new engine every start: another app or RedOS's own dictation can change the microphone (voice
    /// processing, another device), which stops this engine on its own and leaves its tap and format stale.
    private var engine: AVAudioEngine?
    private var configurationObserver: (any NSObjectProtocol)?
    /// Whether the wake word should be listened for, also while the engine is stopped by a microphone change.
    private var wanted = false
    private var microphones: Microphones.Watch?
    /// True while the only microphones are wireless (Bluetooth headphones, an iPhone): listening waits for
    /// another one, so the headphones stay free for the user's other devices.
    public private(set) var isWaitingForMicrophone = false
    private var processing: Task<Void, Never>?
    private var feed: AsyncStream<[Float]>.Continuation?
    private var feedStream: AsyncStream<[Float]>?
    private var lastDetection = ContinuousClock.now - .seconds(10)

    public init(model: URL, featureModels: URL, threshold: Float = 0.5) throws {
        detector = try WakeWordDetector(model: model, featureModels: featureModels)
        self.threshold = threshold
    }

    public var isRunning: Bool { engine?.isRunning ?? false }

    public func start() throws {
        guard !isRunning else { return }
        tearDown()
        wanted = true
        watchMicrophones()
        // Never a Bluetooth microphone: always open, it would keep the headphones in their call profile.
        guard let microphone = Microphones.forAlwaysOn(Microphones.current()) else {
            isWaitingForMicrophone = true
            return
        }
        isWaitingForMicrophone = false
        do {
            try listen(with: microphone)
        } catch {
            tearDown()
            throw error
        }
        processing = Task { [detector, weak self, feedStream] in
            await detector.reset()
            guard let feedStream else { return }
            for await samples in feedStream {
                guard let score = try? await detector.process(samples) else { continue }
                if let self, score >= threshold { await detected() }
            }
        }
    }

    /// Opens `microphone` in a new engine and feeds its audio, at 16 kHz, to `feedStream`.
    private func listen(with microphone: AudioDeviceID) throws {
        let engine = AVAudioEngine()
        self.engine = engine
        try Microphones.use(microphone, on: engine)
        let input = engine.inputNode
        let microphoneFormat = input.outputFormat(forBus: 0)
        guard microphoneFormat.channelCount > 0,
              let format = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false
              ),
              let converter = AVAudioConverter(from: microphoneFormat, to: format)
        else { throw VoiceError.microphoneUnavailable }
        // A slow model must not queue up old audio: keep at most ~2 s.
        let (stream, feed) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(20))
        self.feed = feed
        feedStream = stream
        input.installTap(
            onBus: 0, bufferSize: 4096, format: microphoneFormat,
            block: Self.tap(converter: converter, format: format, feed: feed)
        )
        engine.prepare()
        try engine.start()
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.microphoneChanged() }
        }
    }

    public func stop() {
        wanted = false
        isWaitingForMicrophone = false
        microphones?.stop()
        microphones = nil
        tearDown()
    }

    private func watchMicrophones() {
        guard microphones == nil else { return }
        microphones = Microphones.watch { [weak self] in
            MainActor.assumeIsolated { self?.microphoneChanged() }
        }
    }

    /// Removes the tap even when the engine already stopped on its own: a tap left behind makes the next
    /// `installTap` raise an exception that ends the app.
    private func tearDown() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        feed?.finish()
        feed = nil
        feedStream = nil
        processing?.cancel()
        processing = nil
    }

    /// The microphone changed under the engine (dictation, headphones, another app): start again with its
    /// new format, unless the wake word was turned off meanwhile.
    private func microphoneChanged() {
        guard wanted else { return }
        tearDown()
        wanted = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, wanted, !isRunning else { return }
            try? start()
        }
    }

    private func detected() async {
        // One utterance gives several high scores in a row.
        guard ContinuousClock.now - lastDetection > .seconds(2) else { return }
        lastDetection = .now
        await detector.reset()
        onDetect?()
    }

    /// Built outside the main actor: the tap runs on the realtime audio thread.
    private nonisolated static func tap(
        converter: AVAudioConverter, format: AVAudioFormat, feed: AsyncStream<[Float]>.Continuation
    ) -> AVAudioNodeTapBlock {
        let converter = UncheckedBox(converter)
        return { buffer, _ in
            let ratio = format.sampleRate / buffer.format.sampleRate
            let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
            guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            nonisolated(unsafe) var consumed = false
            var error: NSError?
            converter.value.convert(to: converted, error: &error) { _, status in
                if consumed {
                    status.pointee = .noDataNow
                    return nil
                }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, converted.frameLength > 0, let channel = converted.floatChannelData?[0] else { return }
            // openWakeWord expects 16-bit PCM values.
            feed.yield(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)).map { $0 * 32767 })
        }
    }
}

/// AVAudioConverter is only used from the audio thread that owns the tap.
private final class UncheckedBox<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}
