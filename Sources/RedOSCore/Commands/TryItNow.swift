import Foundation

/// What RedOS can do before any model, key or permission: instant answers (arithmetic, percentages, unit
/// conversions) and fast-path commands, shown as what would run without running them.
public enum TryItNow {
    public enum Outcome: Sendable, Equatable {
        /// Answered on the spot, offline.
        case answer(String)
        /// A command RedOS understands without a model: what it would run, and whether it would ask first.
        case wouldRun(action: String, summary: String, permissions: [Permission], asksFirst: Bool)
        /// Needs an assistant (a model) or the screen agent.
        case needsAssistant
    }

    public static let examples = [
        "15% di 240", "(12 + 8) * 3", "10 km in miglia", "apri Safari", "vai su apple.com", "volume al 30%",
    ]

    /// Never runs anything and never goes online (currency conversions need the web, so they are not answered).
    public static func evaluate(
        _ input: String, registry: ActionRegistry, parser: FastPathParser = FastPathParser(), policy: Policy = Policy()
    ) async -> Outcome {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .needsAssistant }
        if let answer = Calculator.answer(text) { return .answer(answer) }
        if let answer = await UnitConverter.answer(text, web: nil) { return .answer(answer) }
        guard let request = parser.parse(text), let action = registry.action(for: request.actionID) else {
            return .needsAssistant
        }
        return .wouldRun(
            action: CommandEngine.describe(request), summary: action.summary,
            permissions: action.requiredPermissions, asksFirst: policy.decide(for: action) != .allow
        )
    }
}
