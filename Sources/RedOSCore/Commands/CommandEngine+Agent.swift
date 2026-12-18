import CoreGraphics
import Foundation

// MARK: - Screen agent

/// The one-step agents (JSON replies) as one-line turns, so every agent goes through the same loop: modes,
/// confirmations, Policy and audit apply to all of them.
struct OneStepAgent: StreamingActing {
    let agent: any Acting

    var streamsLines: Bool { true }

    func next(
        task: String, history: [String], screen: String, screenshot: Screenshot?, registry: ActionRegistry
    ) async throws -> AgentStep {
        try await agent.next(task: task, history: history, screen: screen, screenshot: screenshot, registry: registry)
    }

    func lines(
        task: String, history: [String], screen: String, screenshot: Screenshot?, registry: ActionRegistry,
        mode: AgentMode
    ) -> AsyncThrowingStream<AgentLine, any Error> {
        AsyncThrowingStream { continuation in
            let work = Task {
                do {
                    continuation.yield(.step(try await agent.next(
                        task: task, history: history, screen: screen, screenshot: screenshot, registry: registry
                    )))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }
}

extension CommandEngine {
    /// Fewer listed elements than this: Accessibility shows little (canvas, games, some web apps), so the agent
    /// also gets an image of the window, when allowed.
    static let sparseScreen = 12

    public func cancel(_ command: ResolvedCommand) async {
        await record(command, .cancelled)
    }

    public func cancel(_ plan: ResolvedPlan) async {
        for command in commands(of: plan) {
            await record(command, .cancelled)
        }
    }

    /// Observe-act loop: every step is validated, policy-checked and audited; dangerous actions are refused,
    /// sending, deleting, paying and passwords need `hooks.confirm`. Returns the agent's closing summary.
    public func runAgent(
        _ task: String, mode: AgentMode = .standard, hooks: AgentHooks = AgentHooks(), onStep: StepHandler? = nil
    ) async -> Result<String?, ActionError> {
        guard let agent, let observer else { return .failure(.failed(String(localized: "No agent configured."))) }
        let session = AgentSession(task: task, mode: mode, hooks: hooks, observer: observer, onStep: onStep)
        if let streaming = agent as? any StreamingActing, streaming.streamsLines {
            return await runStreamingAgent(session, agent: streaming, style: .lines)
        }
        return await runStreamingAgent(session, agent: OneStepAgent(agent: agent), style: .described)
    }

    /// "ui.press target=#3" for the agent history and the HUD.
    public static func describe(_ request: ActionRequest) -> String {
        let arguments = request.arguments.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        return ([request.actionID] + arguments).joined(separator: " ")
    }

    /// " (menu \"File\")" for a "#2" target listed on `screen`.
    static func element(_ request: ActionRequest, in screen: String) -> String {
        guard let target = request.arguments["target"], target.hasPrefix("#") else { return "" }
        return element(target, in: screen)
    }

    static func element(_ target: String, in screen: String) -> String {
        guard let line = screen.split(separator: "\n").first(where: { $0.hasPrefix("[\(target.dropFirst())] ") })
        else { return "" }
        return " (\(line.drop { $0 != " " }.dropFirst()))"
    }

    /// A click by position is in screenshot pixels: it becomes a left click on screen, only inside the window
    /// shown. Without a screenshot the agent may not click by position.
    static func onScreen(_ request: ActionRequest, _ screenshot: Screenshot?) -> ActionRequest? {
        guard request.actionID == "mouse.click" else { return request }
        guard let screenshot,
              let x = request.arguments["x"].flatMap(Double.init), let y = request.arguments["y"].flatMap(Double.init),
              let point = screenshot.screenPoint(x: Int(x), y: Int(y))
        else { return nil }
        return ActionRequest("mouse.click", ["x": String(Int(point.x)), "y": String(Int(point.y))])
    }

    /// The image helps when Accessibility lists little or the last step did not work.
    static func needsScreenshot(_ screen: String, history: [String]) -> Bool {
        if let last = history.last, last.contains("-> failed") || last.contains("-> refused") { return true }
        return JevAgent.elements(in: screen).count < sparseScreen
    }

    /// Clicks by position (on a screenshot) and key combinations are written only by the agents that know them.
    static let agentInputActions: Set<String> = ["mouse.click", "key.press"]

    /// The agent's own list, the mode, the risk and the Policy.
    func isAllowedForAgent(_ request: ActionRequest, mode: AgentMode = .standard) -> Bool {
        guard ModelAgent.allowedActions.contains(request.actionID)
            || Self.agentInputActions.contains(request.actionID)
            || request.actionID == "text.type"
        else { return false }
        guard mode.permits(request.actionID) || !mode.acts else { return false }
        guard let action = registry.action(for: request.actionID) else { return true }
        return action.risk < .dangerous && policy.decide(for: action) != .deny
    }
}
