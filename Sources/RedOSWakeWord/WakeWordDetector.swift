import CoreML
import Foundation

/// openWakeWord on Core ML: 16 kHz audio → mel spectrogram → speech embeddings → wake word score.
/// Audio is processed in 80 ms chunks, the same streaming steps as openWakeWord's Python package. The models are
/// converted from openWakeWord's ONNX files by scripts/convert-wakeword.py and compiled on first use.
public actor WakeWordDetector {
    static let chunk = 1280
    /// Extra samples before each chunk so the mel frames line up across chunks.
    static let context = 480
    static let melFrames = 76
    static let melBins = 32
    static let embeddings = 16
    static let embeddingSize = 96

    private let urls: [URL]
    private struct Models {
        let melspectrogram: CoreMLModel
        let embedding: CoreMLModel
        let classifier: CoreMLModel
    }

    private var models: Models?
    private var pending: [Float] = []
    private var recent: [Float] = []
    private var mels: [Float] = []
    private var features: [[Float]] = []

    /// `model` is the wake word classifier (hey_red.mlpackage); `featureModels` holds melspectrogram.mlpackage and
    /// embedding_model.mlpackage.
    public init(model: URL, featureModels: URL) throws {
        urls = [
            featureModels.appending(path: "melspectrogram.mlpackage"),
            featureModels.appending(path: "embedding_model.mlpackage"),
            model,
        ]
        guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            throw WakeWordError.modelNotFound
        }
        mels = Self.initialMels
    }

    private static var initialMels: [Float] { Array(repeating: 1, count: melFrames * melBins) }

    /// Feeds 16 kHz mono samples in the Int16 range; returns the best score (0…1) of the completed chunks.
    public func process(_ samples: [Float]) async throws -> Float {
        try await scores(samples).max() ?? 0
    }

    /// One score per completed chunk, once 16 embeddings (about 1.3 s of audio) are there.
    func scores(_ samples: [Float]) async throws -> [Float] {
        let models = try await loaded()
        pending += samples
        var result: [Float] = []
        while pending.count >= Self.chunk {
            recent = Array((recent + pending.prefix(Self.chunk)).suffix(Self.chunk + Self.context))
            pending.removeFirst(Self.chunk)
            guard recent.count == Self.chunk + Self.context else { continue }
            let mel = try models.melspectrogram.run(recent, shape: [1, recent.count]).map { $0 / 10 + 2 }
            mels = Array((mels + mel).suffix(Self.melFrames * Self.melBins))
            features.append(try models.embedding.run(mels, shape: [1, Self.melFrames, Self.melBins, 1]))
            features = Array(features.suffix(Self.embeddings))
            guard features.count == Self.embeddings else { continue }
            let shape = [1, Self.embeddings, Self.embeddingSize]
            let score = try models.classifier.run(features.flatMap(\.self), shape: shape)
            result.append(score.first ?? 0)
        }
        return result
    }

    /// Forgets the audio heard so far (after a detection, so the same words do not trigger twice).
    public func reset() {
        pending = []
        recent = []
        mels = Self.initialMels
        features = []
    }

    private func loaded() async throws -> Models {
        if let models { return models }
        var compiled: [CoreMLModel] = []
        for url in urls {
            compiled.append(try await CoreMLModel(url: url))
        }
        let models = Models(melspectrogram: compiled[0], embedding: compiled[1], classifier: compiled[2])
        self.models = models
        return models
    }
}

/// One Core ML model with a single float input and output, on the CPU: the models are tiny, and the Neural Engine
/// would wake up every 80 ms for nothing.
struct CoreMLModel: @unchecked Sendable {
    private let model: MLModel
    private let input: String
    private let output: String

    init(url: URL) async throws {
        let compiled: URL
        do {
            compiled = try await MLModel.compileModel(at: url)
        } catch {
            throw WakeWordError.invalidModel(url.lastPathComponent)
        }
        defer { try? FileManager.default.removeItem(at: compiled) }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        model = try MLModel(contentsOf: compiled, configuration: configuration)
        guard let input = model.modelDescription.inputDescriptionsByName.keys.first,
              let output = model.modelDescription.outputDescriptionsByName.keys.first else {
            throw WakeWordError.invalidModel(url.lastPathComponent)
        }
        self.input = input
        self.output = output
    }

    func run(_ values: [Float], shape: [Int]) throws -> [Float] {
        let array = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: .float32)
        array.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            _ = buffer.update(fromContentsOf: values)
        }
        let inputs = try MLDictionaryFeatureProvider(dictionary: [input: MLFeatureValue(multiArray: array)])
        guard let result = try model.prediction(from: inputs).featureValue(for: output)?.multiArrayValue else {
            return []
        }
        var floats = [Float](repeating: 0, count: result.count)
        if result.dataType == .float32 {
            result.withUnsafeBufferPointer(ofType: Float.self) { buffer in
                for index in 0..<min(floats.count, buffer.count) { floats[index] = buffer[index] }
            }
        } else {
            for index in 0..<result.count { floats[index] = result[index].floatValue }
        }
        return floats
    }
}

public enum WakeWordError: Error, LocalizedError, Equatable {
    case invalidModel(String)
    case modelNotFound

    public var errorDescription: String? {
        switch self {
        case .invalidModel(let name): String(localized: "The wake word model \(name) is not valid.")
        case .modelNotFound: String(localized: "The wake word model was not found.")
        }
    }
}
