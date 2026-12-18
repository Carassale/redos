import Foundation
import RedOSCore

/// The JSON agent (one whole reply, then the step) against the line agent (the step runs as soon as its line
/// is complete) with the same model on eval/agent.jsonl: right steps and the time until the first step could
/// run. "Before" is the JSON agent, "after" the line agent.
func evaluateAgentModels(path: String, client: any ChatCompleting, name: String) async throws {
    let samples = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
        .map { try JSONDecoder().decode(AgentSample.self, from: Data($0.utf8)) }
    print("Agent models · \(name) · \(samples.count) moments")
    let agents: [(String, any Acting)] = [
        ("json (before)", ModelAgent(client: client)), ("lines (after)", LineAgent(client: client)),
    ]
    for (title, agent) in agents {
        var correct = 0, wrong = 0, failed = 0
        var latencies: [Double] = []
        for sample in samples {
            let start = ContinuousClock.now
            do {
                let step = try await agent.next(
                    task: sample.task, history: sample.history, screen: sample.screen, screenshot: nil,
                    registry: ActionRegistry([])
                )
                latencies.append(seconds(ContinuousClock.now - start))
                let predicted = label(step)
                if predicted == sample.expected { correct += 1 } else { wrong += 1 }
            } catch {
                failed += 1
            }
        }
        print("\n\(title)")
        print("right          ", pct(correct, samples.count))
        print("other step     ", pct(wrong, samples.count))
        print("no step        ", pct(failed, samples.count))
        print(String(format: "first step      p50 %.3f  p95 %.3f", percentile(latencies, 0.5),
                     percentile(latencies, 0.95)))
    }
}

/// What the streaming pipeline costs on this Mac, without a model: parsing the agent's lines and filtering
/// screen frames (a Retina display at full size, as ScreenStream gets it).
func benchmarkPipeline() {
    let script = """
    press #12
    fill #4 "pizza margherita"
    click 340 210
    scroll down
    open app Safari
    key cmd+t
    done "Fatto."
    """
    let rounds = 20_000
    var parser = AgentLineParser()
    let parsing = ContinuousClock.now
    var lines = 0
    for _ in 0..<rounds {
        lines += parser.feed(script + "\n").count
    }
    let perLine = seconds(ContinuousClock.now - parsing) / Double(lines)
    print(String(format: "grammar      %.2f µs per line (%d lines)", perLine * 1e6, lines))

    let (width, height) = (3024, 1964)
    var pixels = [UInt8](repeating: 128, count: width * height * 4)
    var filter = FrameChangeFilter()
    var costs: [Double] = []
    var accepted = 0
    for frame in 0..<120 {
        // Every fourth frame a window-sized patch changes; the rest are identical.
        if frame % 4 == 0 {
            for row in 400..<900 {
                for column in 600..<1600 {
                    for channel in 0..<3 { pixels[(row * width + column) * 4 + channel] &+= 40 }
                }
            }
        }
        let start = ContinuousClock.now
        let thumbnail = pixels.withUnsafeBytes {
            FrameThumbnail(bgra: $0, width: width, height: height, bytesPerRow: width * 4)
        }
        if filter.accept(thumbnail) { accepted += 1 }
        costs.append(seconds(ContinuousClock.now - start))
    }
    print(String(format: "frame filter p50 %.2f ms  p95 %.2f ms per %dx%d frame, %d of 120 frames kept",
                 percentile(costs, 0.5) * 1e3, percentile(costs, 0.95) * 1e3, width, height, accepted))
}
