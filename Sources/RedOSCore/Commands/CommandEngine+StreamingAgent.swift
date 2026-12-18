import Foundation

// MARK: - Streaming screen agent

/// What the agent did so far in one task.
struct AgentRun {
    var history: [String] = []
    var actions = 0
    var repeats = 0
    var previous: ActionRequest?
    var succeeded: ActionRequest?
    /// Turns in a row without any action (only text that is not a command).
    var idleTurns = 0
}

/// One look at the screen and what the lines of that turn need.
struct AgentTurn {
    /// The user's request, for the audit log.
    let input: String
    /// The request with its conversation context, for the model.
    let task: String
    let screen: String
    let screenshot: Screenshot?
    let observer: any ScreenObserving
    let onStep: StepHandler?
}

/// How a streamed turn ended.
enum TurnEnd {
    case lookAgain
    case finished(String?)
    case failed(ActionError)
}

extension CommandEngine {
    /// Looks at the screen at most this many times per task; actions are capped by `ModelAgent.maxSteps`.
    static let maxTurns = 10

    /// Like `runAgent`'s one-step loop, but each turn is streamed: every line is validated, policy-checked, run
    /// and audited as soon as the model finishes writing it.
    func runStreamingAgent(
        _ task: String, agent: any StreamingActing, observer: any ScreenObserving, onStep: StepHandler?
    ) async -> Result<String?, ActionError> {
        await observer.begin()
        let result = await streamingLoop(task, agent: agent, observer: observer, onStep: onStep)
        await observer.end()
        return result
    }

    private func streamingLoop(
        _ task: String, agent: any StreamingActing, observer: any ScreenObserving, onStep: StepHandler?
    ) async -> Result<String?, ActionError> {
        let context = await withContext(task)
        var run = AgentRun()
        for _ in 1...Self.maxTurns {
            if Task.isCancelled { return .failure(.cancelled) }
            let turn: AgentTurn
            do {
                let screen = try await observer.observe()
                let wantsImage = Self.needsScreenshot(screen, history: run.history)
                let screenshot = wantsImage ? await observer.screenshot() : nil
                turn = AgentTurn(
                    input: task, task: context, screen: screen, screenshot: screenshot, observer: observer,
                    onStep: onStep
                )
            } catch {
                return await agentFailure(task, error)
            }
            switch await streamTurn(turn, agent: agent, run: &run) {
            case .finished(let summary): return .success(summary)
            case .failed(let error): return .failure(error)
            case .lookAgain: break
            }
            if run.actions >= ModelAgent.maxSteps { break }
            if run.idleTurns >= 2 { return await agentFailure(task, PlanError.unreadable) }
            // Let the app react (menus opening, pages loading) before looking again: with the screen stream this
            // ends as soon as the screen is still, otherwise after a fixed wait.
            await observer.settle()
        }
        return .failure(.failed(String(localized: "Stopped: the task needs too many steps.")))
    }

    private func agentFailure(_ task: String, _ error: any Error) async -> Result<String?, ActionError> {
        if Task.isCancelled { return .failure(.cancelled) }
        let actionError = error as? ActionError ?? .failed(error.localizedDescription)
        await record(task, nil, .failed, route: .agent, error: actionError)
        return .failure(actionError)
    }

    private func streamTurn(_ turn: AgentTurn, agent: any StreamingActing, run: inout AgentRun) async -> TurnEnd {
        let lines = agent.lines(
            task: turn.task, history: run.history, screen: turn.screen, screenshot: turn.screenshot,
            registry: registry
        )
        var actedThisTurn = 0
        var screenChanged = false
        do {
            for try await line in lines {
                if Task.isCancelled { return .failed(.cancelled) }
                switch await handle(line, turn: turn, screenChanged: screenChanged, run: &run) {
                case .next: continue
                case .end(let end): return end
                case .acted(let changesScreen):
                    actedThisTurn += 1
                    screenChanged = screenChanged || changesScreen
                }
            }
        } catch {
            if Task.isCancelled { return .failed(.cancelled) }
            guard actedThisTurn > 0 else {
                let actionError = error as? ActionError ?? .failed(error.localizedDescription)
                await record(turn.input, nil, .failed, route: .agent, error: actionError)
                return .failed(actionError)
            }
        }
        run.idleTurns = actedThisTurn == 0 ? run.idleTurns + 1 : 0
        return .lookAgain
    }

    private enum Handled {
        case next
        case acted(changesScreen: Bool)
        case end(TurnEnd)
    }

    private func handle(
        _ line: AgentLine, turn: AgentTurn, screenChanged: Bool, run: inout AgentRun
    ) async -> Handled {
        let proposed: ActionRequest
        switch line {
        case .invalid(let text):
            run.history.append("\(text.prefix(80)) -> not a command")
            return .next
        case .step(.done(let summary)):
            return .end(.finished(summary))
        case .step(.act(let request)):
            proposed = request
        }
        if let end = await check(proposed, turn: turn, screenChanged: screenChanged, run: &run) { return .end(end) }
        guard let ran = await perform(proposed, turn: turn, run: &run) else { return .next }
        switch ran {
        case .failure(.cancelled): return .end(.failed(.cancelled))
        case .failure: return .end(.lookAgain)
        case .success: break
        }
        if run.actions >= ModelAgent.maxSteps { return .end(.lookAgain) }
        return .acted(changesScreen: proposed.actionID != "ui.read")
    }

    /// Before a line runs: repeated steps, and lines written for a screen that has changed since.
    private func check(
        _ proposed: ActionRequest, turn: AgentTurn, screenChanged: Bool, run: inout AgentRun
    ) async -> TurnEnd? {
        // Small models tend to redo the last step instead of saying done (a second press would undo it).
        if proposed == run.succeeded, proposed.actionID != "scroll" { return .finished(nil) }
        run.repeats = proposed == run.previous ? run.repeats + 1 : 0
        run.previous = proposed
        guard run.repeats < 3 else {
            return .failed(.failed(String(localized: "Stopped: the same step kept repeating.")))
        }
        guard screenChanged else { return nil }
        // A pixel was picked on the old screenshot: look again instead of guessing.
        if proposed.actionID == "mouse.click" { return .lookAgain }
        guard proposed.arguments["target"]?.hasPrefix("#") == true else { return nil }
        // Element numbers belong to the screen the model saw: the element must still be the same one.
        try? await Task.sleep(for: .milliseconds(250))
        let fresh = (try? await turn.observer.observe()) ?? ""
        let before = Self.element(proposed, in: turn.screen)
        guard before.isEmpty || before != Self.element(proposed, in: fresh) else { return nil }
        run.history.append("\(AgentGrammar.line(for: proposed))\(before) -> skipped: the screen changed")
        return .lookAgain
    }

    /// Runs an allowed line and writes it in the history; nil when the line was refused.
    private func perform(
        _ proposed: ActionRequest, turn: AgentTurn, run: inout AgentRun
    ) async -> Result<String?, ActionError>? {
        let line = AgentGrammar.line(for: proposed) + Self.element(proposed, in: turn.screen)
            + (proposed.actionID == "mouse.click" ? " (screenshot pixels)" : "")
        guard let request = Self.onScreen(proposed, turn.screenshot), isAllowedForAgent(request) else {
            run.history.append("\(line) -> refused: not allowed for the agent")
            return nil
        }
        run.actions += 1
        await turn.onStep?(run.actions, request)
        let command = ResolvedCommand(input: turn.input, request: request, route: .agent, confidence: nil)
        let result = await execute(command)
        switch result {
        case .success(let output):
            run.history.append("\(line) -> ok" + (output.map { ": \($0.prefix(300))" } ?? ""))
            run.succeeded = proposed
        case .failure(let error):
            run.history.append("\(line) -> failed: \(error.localizedDescription)")
            run.succeeded = nil
        }
        return result
    }
}
