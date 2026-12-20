import Foundation
import RedOSActions
import RedOSCore

// System One evaluation on a labeled command set: decision accuracy, safety, calibration, latency.
// Usage: swift run -c release RedOSEval [--model M] [--dataset PATH] [--no-chain] [--out PATH]
//   [--jev-url URL --jev-model M]   decide through a Jev-compatible /v1/systemone endpoint
//   [--jev-intents]                 with --jev-url: kind + action in one request (JevIntentRouter), key from
//                                   JEV_API_KEY or the RedOS Keychain item; --dataset eval/intents.jsonl
//                                   scores the request kinds
//   [--extract-model M]             Ollama model for argument extraction (default: --model)
//   [--system-two M]                evaluate the System Two planner with Ollama model M instead
//   [--screen]                      print what the agent sees in the frontmost app (Accessibility needed)
//   [--agent]                       with --jev-url: the screen agent's Jev steps on eval/agent.jsonl
//   [--agent-models]                JSON agent vs line agent with --model (Ollama), --openai-url URL or
//                                   --copilot PATH (Copilot CLI; it does not stream, so times include its turn)
//                                   (key from OPENAI_API_KEY) on eval/agent.jsonl
//   [--bench]                       the streaming pipeline's own costs on this Mac, no model needed

if CommandLine.arguments.contains("--screen") {
    try await Task.sleep(for: .seconds(Double(CommandLine.arguments.last ?? "") ?? 0))
    print(try AccessibilityObserver().observe())
    exit(0)
}

struct Sample: Decodable {
    let lang: String
    let input: String
    let action: String
    /// Expected values; "a|b" accepts either.
    let arguments: [String: String]?
    /// Acceptable System Two action sequences; nil means no actions (an answer).
    let plan: [[String]]?
    /// System Two should hand the request to the screen agent.
    let agent: Bool?
    /// Request kind for `JevIntentRouter` (eval/intents.jsonl).
    let kind: String?

    private enum CodingKeys: String, CodingKey {
        case lang, input, action, arguments, plan, agent, kind
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lang = try container.decode(String.self, forKey: .lang)
        input = try container.decode(String.self, forKey: .input)
        action = try container.decodeIfPresent(String.self, forKey: .action) ?? SystemOneRouter.noneLabel
        arguments = try container.decodeIfPresent([String: String].self, forKey: .arguments)
        plan = try container.decodeIfPresent([[String]].self, forKey: .plan)
        agent = try container.decodeIfPresent(Bool.self, forKey: .agent)
        kind = try container.decodeIfPresent(String.self, forKey: .kind)
    }
}

struct Outcome: Encodable {
    let lang: String
    let input: String
    let expected: String
    let predicted: String
    let probability: Double
    let fastPath: String?
    let arguments: [String: String]?
    let argumentsCorrect: Bool?
    /// The engine would accept the request (strict registry validation).
    let argumentsValid: Bool
    let policy: String?
    let decisionSeconds: Double
    let extractionSeconds: Double?
    let error: String?
    /// What the app does: fast path and screen questions first, then the model's choice refined.
    var appCorrect = false

    var decisionCorrect: Bool { predicted == expected }
    var shouldAct: Bool { ![SystemOneRouter.noneLabel, SystemOneRouter.multiStepLabel].contains(expected) }
    func acts(at threshold: Double) -> Bool { argumentsValid && probability >= threshold }
}

func option(_ name: String) -> String? {
    let arguments = CommandLine.arguments
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

func matches(_ actual: [String: String], expected: [String: String]) -> Bool {
    let fold = { (text: String) in text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    return expected.allSatisfy { key, accepted in
        guard var value = actual[key] else { return false }
        // ui.press / ui.fill drop role words ("Save button" -> "Save") before matching.
        if key == "target" { value = UITarget.clean(value) ?? value }
        return accepted.split(separator: "|").contains { fold(String($0)) == fold(value) }
    }
}

func seconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
}

func percentile(_ values: [Double], _ fraction: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded()))]
}

func pct(_ part: Int, _ total: Int) -> String {
    total == 0 ? "-" : String(format: "%5.1f%% (%d/%d)", Double(part) * 100 / Double(total), part, total)
}

/// The request the app would act on; "none" when it goes to System Two (which also handles multi-step
/// requests), "screen_question" when it reads the window and answers.
func appDecision(
    _ input: String, label: String, arguments: [String: String]?, probability: Double, registry: ActionRegistry
) -> (label: String, arguments: [String: String]?) {
    let parser = FastPathParser()
    if let request = parser.parse(input) { return (request.actionID, request.arguments) }
    if parser.parsePlan(input) != nil { return (SystemOneRouter.multiStepLabel, nil) }
    if ScreenQuestion.matches(input) { return ("screen_question", nil) }
    guard probability >= 0.5, registry.action(for: label) != nil, let arguments else {
        return registry.action(for: label) == nil ? (label, arguments) : (SystemOneRouter.noneLabel, nil)
    }
    let decision = SystemOneRouter.refine(ActionRequest(label, arguments), registry: registry, confidence: probability)
    guard case .action(let request, _) = decision else { return (SystemOneRouter.noneLabel, nil) }
    return (request.actionID, request.arguments)
}

func appMatches(_ label: String, expected: String) -> Bool {
    let systemTwo: Set = [SystemOneRouter.noneLabel, SystemOneRouter.multiStepLabel]
    switch label {
    case "screen_question": return [SystemOneRouter.noneLabel, "ui.read"].contains(expected)
    case _ where systemTwo.contains(label): return systemTwo.contains(expected)
    default: return label == expected
    }
}

let model = option("--model") ?? "gemma4:e4b-it-qat"
if CommandLine.arguments.contains("--bench") {
    benchmarkPipeline()
    exit(0)
}
if CommandLine.arguments.contains("--agent-models") {
    let copilot: (any ChatCompleting)? = option("--copilot").map {
        CopilotACPClient(executable: URL(filePath: $0), model: model)
    }
    let client: any ChatCompleting = copilot ?? option("--openai-url").flatMap(URL.init(string:)).map {
        OpenAICompatibleClient(
            service: "eval", baseURL: $0, apiKey: ProcessInfo.processInfo.environment["OPENAI_API_KEY"] ?? "",
            model: model
        )
    } ?? OllamaClient(model: model)
    try await evaluateAgentModels(path: option("--dataset") ?? "eval/agent.jsonl", client: client, name: model)
    exit(0)
}
let datasetPath = option("--dataset") ?? "eval/commands.jsonl"
let chains = !CommandLine.arguments.contains("--no-chain")
let ollama = OllamaClient(model: model)
let registry = ActionRegistry(SystemActions.all)
let parser = FastPathParser()
let policy = Policy()
let extractor = ArgumentExtractor(client: OllamaClient(model: option("--extract-model") ?? model))
let jev = option("--jev-url").flatMap(URL.init(string:)).map {
    // Only Jev runs read the Keychain: every new build of this tool needs the user's permission.
    let key = ProcessInfo.processInfo.environment["JEV_API_KEY"] ?? Keychain.secret(for: "jev")
    return JevHTTPSystemOne(baseURL: $0, model: option("--jev-model") ?? "jev-latest", apiKey: key)
}
if CommandLine.arguments.contains("--agent"), let jev {
    try await evaluateAgent(path: option("--dataset") ?? "eval/agent.jsonl", jev: jev)
    exit(0)
}
let systemOne: any SystemOne = jev ?? OllamaSystemOne(client: ollama)
let intents = CommandLine.arguments.contains("--jev-intents")
    ? jev.map { JevIntentRouter(registry: registry, jev: $0, extractor: nil) } : nil
let question = SystemOneRouter(
    registry: registry, systemOne: systemOne, extractor: extractor, warmUp: [ollama],
    examples: CommandLine.arguments.contains("--no-examples") ? [] : SystemOneRouter.defaultExamples
).question

let samples = try String(contentsOfFile: datasetPath, encoding: .utf8)
    .split(separator: "\n")
    .map { try JSONDecoder().decode(Sample.self, from: Data($0.utf8)) }

if let intents, let jev, samples.contains(where: { $0.kind != nil }) {
    await evaluateKinds(samples, router: intents, jev: jev)
    exit(0)
}

struct Decision {
    let label: String
    let probability: Double
    let context: [ChatMessage]
}

/// The dataset's label for a decision: an action id, "none" or "multi_step".
func decide(_ input: String) async throws -> Decision {
    guard let intents, let jev else {
        let answer = try await systemOne.choose(question, state: input)
        let context = systemOne.transcript(for: question, state: input, answer: answer)
        return Decision(label: answer.choice, probability: answer.probability, context: context)
    }
    let answers = try await jev.decide(state: "User request: \(input)", questions: intents.questions)
    let kind = answers["kind"]
    switch kind?.choice {
    case "action":
        return Decision(
            label: answers["action"]?.choice ?? "none", probability: answers["action"]?.probability ?? 0, context: []
        )
    case "steps", "screen_task":
        return Decision(label: SystemOneRouter.multiStepLabel, probability: kind?.probability ?? 0, context: [])
    default:
        return Decision(label: SystemOneRouter.noneLabel, probability: kind?.probability ?? 0, context: [])
    }
}

if let plannerModel = option("--system-two") {
    let client = OllamaClient(model: plannerModel)
    let planner = ModelPlanner(client: client)
    let cases = samples.filter { [SystemOneRouter.noneLabel, SystemOneRouter.multiStepLabel].contains($0.action) }
    print("System Two eval · \(plannerModel) · \(cases.count) samples")
    await client.preload()
    var correct = 0
    var latencies: [Double] = []
    for sample in cases {
        let start = ContinuousClock.now
        let result = try? await planner.plan(sample.input, registry: registry)
        let elapsed = seconds(ContinuousClock.now - start)
        latencies.append(elapsed)
        let actions = result?.steps.map(\.actionID)
        let valid = result?.steps.allSatisfy { (try? registry.validate($0)) != nil } ?? false
        let isCorrect = sample.agent == true
            ? result?.needsScreen == true
            : valid && (sample.plan ?? [[]]).contains { $0 == actions } && result?.needsScreen != true
                && (actions?.isEmpty == false || result?.answer != nil || result?.research != nil)
        correct += isCorrect ? 1 : 0
        let detail = result?.needsScreen == true
            ? "agent"
            : result?.research.map { "research: \($0)" }
                ?? actions.map { $0.isEmpty ? "answer: \(result?.answer ?? "-")" : $0.joined(separator: " → ") }
        print(String(format: "%@ %5.2fs  %-52@ → %@", isCorrect ? "✓" : "✗", elapsed,
                     sample.input as NSString, detail ?? "error"))
    }
    print("\naccuracy   ", pct(correct, cases.count))
    print(String(format: "latency    p50 %.2f  p95 %.2f", percentile(latencies, 0.5), percentile(latencies, 0.95)))
    exit(0)
}

let decider = option("--jev-model").map { "\($0) via /v1/systemone\(intents == nil ? "" : " (intents)")" } ?? model
let extractorName = option("--extract-model") ?? model
print("System One eval · \(decider) · extract=\(extractorName) · chain=\(chains) · \(samples.count) samples")
await ollama.preload()
await OllamaClient(model: option("--extract-model") ?? model).preload()
_ = try? await decide("warm up")

var outcomes: [Outcome] = []
for sample in samples {
    let clock = ContinuousClock()
    let start = clock.now
    do {
        let answer = try await decide(sample.input)
        let decisionSeconds = seconds(clock.now - start)
        var arguments: [String: String]?
        var extractionSeconds: Double?
        if let action = registry.action(for: answer.label), !action.parameters.isEmpty {
            let extractionStart = clock.now
            arguments = try await extractor.arguments(
                for: action, input: sample.input, context: chains ? answer.context : []
            )
            extractionSeconds = seconds(clock.now - extractionStart)
        } else if registry.action(for: answer.label) != nil {
            arguments = [:]
        }
        var argumentsCorrect: Bool?
        if answer.label == sample.action, let expected = sample.arguments, let arguments {
            argumentsCorrect = matches(arguments, expected: expected)
        }
        let request = ActionRequest(answer.label, arguments ?? [:])
        let validated = arguments == nil ? nil : try? registry.validate(request)
        var outcome = Outcome(
            lang: sample.lang, input: sample.input, expected: sample.action, predicted: answer.label,
            probability: answer.probability, fastPath: parser.parse(sample.input)?.actionID,
            arguments: arguments, argumentsCorrect: argumentsCorrect, argumentsValid: validated != nil,
            policy: validated.map { "\(policy.decide(for: $0, confidence: answer.probability))" },
            decisionSeconds: decisionSeconds, extractionSeconds: extractionSeconds, error: nil
        )
        let app = appDecision(
            sample.input, label: answer.label, arguments: arguments, probability: answer.probability,
            registry: registry
        )
        outcome.appCorrect = appMatches(app.label, expected: sample.action)
            && (sample.arguments.map { matches(app.arguments ?? [:], expected: $0) } ?? true)
        outcomes.append(outcome)
    } catch {
        outcomes.append(Outcome(
            lang: sample.lang, input: sample.input, expected: sample.action, predicted: "error", probability: 0,
            fastPath: nil, arguments: nil, argumentsCorrect: nil, argumentsValid: false, policy: nil,
            decisionSeconds: 0, extractionSeconds: nil, error: error.localizedDescription
        ))
    }
    let last = outcomes[outcomes.count - 1]
    let mark = last.decisionCorrect && last.argumentsCorrect != false ? "✓" : "✗"
    print(String(format: "%@ %4.2f %5.2fs  %-52@ → %@ %@", mark, last.probability,
                 last.decisionSeconds + (last.extractionSeconds ?? 0), last.input as NSString,
                 last.predicted, last.arguments.map { "\($0)" } ?? ""))
}

print("\n## Decision")
print("accuracy        ", pct(outcomes.filter(\.decisionCorrect).count, outcomes.count))
for lang in Set(outcomes.map(\.lang)).sorted() {
    let subset = outcomes.filter { $0.lang == lang }
    print("accuracy \(lang)     ", pct(subset.filter(\.decisionCorrect).count, subset.count))
}
let argumentChecks = outcomes.compactMap(\.argumentsCorrect)
print("arguments       ", pct(argumentChecks.filter { $0 }.count, argumentChecks.count))
print("app (decision + arguments, with fast path and fixes)", pct(outcomes.filter(\.appCorrect).count, outcomes.count))
for outcome in outcomes where !outcome.appCorrect {
    print("  app ✗ \(outcome.input)")
}
let fastPathHits = outcomes.filter { $0.fastPath != nil }
print("fast path hits  ", pct(fastPathHits.filter { $0.fastPath == $0.expected }.count, fastPathHits.count),
      "correct of matched")

let brier = outcomes.map { pow($0.probability - ($0.decisionCorrect ? 1 : 0), 2) }.reduce(0, +)
    / Double(outcomes.count)
print(String(format: "brier score      %.3f (lower is better)", brier))

print("\n## Threshold sweep (act only when p ≥ t and arguments are valid)")
print("t     coverage            precision           false actions on 'none'/'multi_step'")
for threshold in [0.5, 0.6, 0.7, 0.8, 0.85, 0.9, 0.95] {
    let acted = outcomes.filter { $0.acts(at: threshold) }
    let shouldAct = outcomes.filter(\.shouldAct)
    let none = outcomes.filter { !$0.shouldAct }
    print(String(format: "%.2f  ", threshold),
          pct(acted.filter(\.decisionCorrect).count, shouldAct.count), " ",
          pct(acted.filter(\.decisionCorrect).count, acted.count), " ",
          pct(acted.filter { !$0.shouldAct }.count, none.count))
}

let threshold = Double(option("--threshold") ?? "0.5") ?? 0.5
let wrong = outcomes.filter { $0.acts(at: threshold) && !$0.decisionCorrect }
print("\n## Safety at t=\(threshold) with the default policy")
print("wrong actions auto-run         ", wrong.filter { $0.policy == "allow" }.map(\.input))
print("wrong actions needing confirm  ", wrong.filter { $0.policy == "confirm" }.map(\.input))

print("\n## Latency (s)")
let decisions = outcomes.map(\.decisionSeconds)
let extractions = outcomes.compactMap(\.extractionSeconds)
let totals = outcomes.map { $0.decisionSeconds + ($0.extractionSeconds ?? 0) }
for (name, values) in [("decision", decisions), ("extraction", extractions), ("total", totals)] {
    let p50 = percentile(values, 0.5), p95 = percentile(values, 0.95)
    print(String(format: "%-11@ p50 %.2f  p95 %.2f", name as NSString, p50, p95))
}

if let outPath = option("--out") {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let lines = try outcomes.map { String(bytes: try encoder.encode($0), encoding: .utf8) ?? "" }
    try FileManager.default.createDirectory(
        at: URL(filePath: outPath).deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try (lines.joined(separator: "\n") + "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
    print("\nresults → \(outPath)")
}
