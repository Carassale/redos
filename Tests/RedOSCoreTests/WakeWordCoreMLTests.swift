import Foundation
import Testing
@testable import RedOSWakeWord

/// The Core ML wake word against the scores ONNX Runtime gave for the same recordings
/// (Fixtures/WakeWord/references.json, written by scripts/convert-wakeword.py).
@Suite struct WakeWordCoreMLTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    private static let models = root.appending(path: "Resources/WakeWord")
    private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "Fixtures/WakeWord")
    /// ONNX Runtime and Core ML on the CPU agree to about 1e-5; scores are 0…1.
    private static let tolerance: Float = 1e-3

    @Test(arguments: ["hey-red-samantha.wav", "hey-red-daniel.wav", "apri-safari-alice.wav"])
    func scoresMatchTheONNXReference(_ name: String) async throws {
        let data = try Data(contentsOf: Self.fixtures.appending(path: "references.json"))
        let references = try JSONDecoder().decode([String: [Float]].self, from: data)
        let expected = try #require(references[name])
        let detector = try WakeWordDetector(
            model: Self.models.appending(path: "hey_red.mlpackage"), featureModels: Self.models
        )
        let audio = try Self.samples(Self.fixtures.appending(path: name))
        var scores: [Float] = []
        for start in stride(from: 0, to: audio.count, by: WakeWordDetector.chunk) {
            let end = min(start + WakeWordDetector.chunk, audio.count)
            scores += try await detector.scores(Array(audio[start..<end]))
        }
        #expect(scores.count == expected.count)
        let worst = zip(scores, expected).map { abs($0 - $1) }.max() ?? 0
        #expect(worst <= Self.tolerance, "\(name): largest difference \(worst)")
    }

    @Test func theRecordedWakeWordIsHeardAndOtherSpeechIsNot() async throws {
        let data = try Data(contentsOf: Self.fixtures.appending(path: "references.json"))
        let references = try JSONDecoder().decode([String: [Float]].self, from: data)
        #expect(references["hey-red-samantha.wav"]?.max() ?? 0 > 0.5)
        #expect(references["apri-safari-alice.wav"]?.max() ?? 1 < 0.2)
    }

    @Test func missingModelsAreReported() {
        #expect(throws: WakeWordError.modelNotFound) {
            try WakeWordDetector(model: Self.fixtures.appending(path: "none.mlpackage"), featureModels: Self.fixtures)
        }
    }

    /// 16 kHz mono 16-bit PCM WAV, as Int16-range floats.
    static func samples(_ url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url)
        var offset = 12
        while offset + 8 <= data.count {
            let id = String(bytes: data[offset..<offset + 4], encoding: .ascii)
            let size = data[offset + 4..<offset + 8].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
            if id == "data" {
                return stride(from: offset + 8, to: min(offset + 8 + size, data.count) - 1, by: 2).map {
                    Float(Int16(bitPattern: UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8))
                }
            }
            offset += 8 + size + (size & 1)
        }
        throw CocoaError(.fileReadCorruptFile)
    }
}
