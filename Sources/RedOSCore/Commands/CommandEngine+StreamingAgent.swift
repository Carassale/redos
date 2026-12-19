import CoreGraphics
import Foundation

// MARK: - Streaming screen agent

/// One screen task: the request, the mode and what the app does around it.
struct AgentSession {
    /// The user's request, for the audit log.
    let task: String
    let mode: AgentMode
    let hooks: AgentHooks
    let observer: any ScreenObserving
    let onStep: StepHandler?
}

/// How the history names a step: the line grammar, or "ui.press target=#3" for the JSON agent.
enum HistoryStyle {
    case lines, described

    func name(_ request: ActionRequest) -> String {
        self == .lines ? AgentGrammar.line(for: request) : CommandEngine.describe(request)
    }
}

/// What the agent did so far in one task.
struct AgentRun {
    var history: [String] = []
    var actions = 0
    var repeats = 0
    var previous: ActionRequest?
    var succeeded: ActionRequest?
    /// Turns in a row without any action (only text that is not a command).
    var idleTurns = 0
    /// Dry-run: what would have run.
    var wouldRun: [String] = []
    let style: HistoryStyle
    /// When the line being handled was complete, for timing.log.
    var lineAt = ContinuousClock.now
    var lastAction: String?
}

/// One look at the screen and what the lines of that turn need.
struct AgentTurn {
    let session: AgentSession
    /// The request with its conversation context, for the model.
    let task: String
    let screen: String
    let screenshot: Screenshot?
    /// For timing.log: which turn, how long looking at the screen took, and when the model was asked.
    let number: Int
    let observed: Duration
    let asked: ContinuousClock.Instant

    var mode: AgentMode { session.mode }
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

    /// Each turn is streamed: every line is validated, policy-checked, run and audited as soon as the model
    /// finishes writing it.
    func runStreamingAgent(
        _ session: AgentSession, agent: any StreamingActing, style: HistoryStyle
    ) async -> Result<String?, ActionError> {
        await session.observer.begin(mode: session.mode)
        let result = await streamingLoop(session, agent: agent, style: style)
        await session.observer.end()
        return result
    }

    private func streamingLoop(
        _ session: AgentSession, agent: any StreamingActing, style: HistoryStyle
    ) async -> Result<String?, ActionError> {
        let context = await withContext(session.task)
        var run = AgentRun(style: style)
        for number in 1...Self.maxTurns {
            if Task.isCancelled { return .failure(.cancelled) }
            let turn: AgentTurn
            do {
                let looking = ContinuousClock.now
                let screen = try await session.observer.observe()
                let wantsImage = Self.needsScreenshot(screen, history: run.history)
                let screenshot = wantsImage ? await session.observer.screenshot() : nil
                turn = AgentTurn(
                    session: session, task: context, screen: screen, screenshot: screenshot, number: number,
                    observed: ContinuousClock.now - looking, asked: .now
                )
            } catch {
                return await agentFailure(session.task, error)
            }
            switch await streamTurn(turn, agent: agent, run: &run) {
            case .finished(let summary): return .success(summary)
            case .failed(let error): return .failure(error)
            case .lookAgain: break
            }
            // Dry-run sees one screen: nothing ran, so the next one would be the same.
            if session.mode == .dryRun { return .success(Self.dryRunSummary(run.wouldRun)) }
            if run.actions >= ModelAgent.maxSteps { break }
            if run.idleTurns >= 2 { return await agentFailure(session.task, PlanError.unreadable) }
            // Let the app react (menus opening, pages loading) before looking again: with the screen stream this
            // ends as soon as the screen is still, otherwise after a fixed wait.
            let settling = ContinuousClock.now
            await session.observer.settle()
            Timing.note(AgentTiming.response(turn: number, after: run.lastAction, settle: .now - settling))
        }
        return .failure(.failed(String(localized: "Stopped: the task needs too many steps.")))
    }

    static func dryRunSummary(_ lines: [String]) -> String {
        guard !lines.isEmpty else { return String(localized: "Dry run: on this screen I would do nothing.") }
        let steps = lines.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return String(localized: "Dry run, nothing was done. I would:") + "\n" + steps
    }

    private func agentFailure(_ task: String, _ error: any Error) async -> Result<String?, ActionError> {
        if Task.isCancelled { return .failure(.cancelled) }
        let actionError = error as? ActionError ?? .failed(error.localizedDescription)
        await record(task, nil, .failed, route: .agent, error: actionError)
        return .failure(actionError)
    }

    private func streamTurn(_ turn: AgentTurn, agent: any StreamingActing, run: inout AgentRun) async -> TurnEnd {
        let look = AgentLook(
            task: turn.task, history: run.history, screen: turn.screen, screenshot: turn.screenshot, mode: turn.mode
        )
        let lines = agent.lines(look, registry: registry)
        var actedThisTurn = 0
        var screenChanged = false
        var count = 0
        var firstLine: Duration?
        defer {
            Timing.note(AgentTiming.turn(
                turn.number, observe: turn.observed, firstLine: firstLine, lines: count, inference: .now - turn.asked
            ))
        }
        do {
            for try await line in lines {
                if Task.isCancelled { return .failed(.cancelled) }
                run.lineAt = .now
                count += 1
                if firstLine == nil { firstLine = run.lineAt - turn.asked }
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
                await record(turn.session.task, nil, .failed, route: .agent, error: actionError)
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
            return .end(.finished(turn.mode == .dryRun ? Self.dryRunSummary(run.wouldRun) : summary))
        case .step(.point(let pointer)):
            await show(pointer, turn: turn, run: &run)
            return .acted(changesScreen: false)
        case .step(.act(let request)):
            proposed = request
        }
        if let end = await check(proposed, turn: turn, screenChanged: screenChanged, run: &run) { return .end(end) }
        guard turn.mode.acts || proposed.actionID == "ui.read" else {
            await showInstead(proposed, turn: turn, run: &run)
            return .acted(changesScreen: false)
        }
        guard let ran = await perform(proposed, turn: turn, run: &run) else { return .next }
        return Self.handled(ran, proposed, actions: run.actions)
    }

    /// After a line ran: a failure ends the turn, and so does the step limit.
    private static func handled(
        _ ran: Result<String?, ActionError>, _ proposed: ActionRequest, actions: Int
    ) -> Handled {
        switch ran {
        case .failure(.cancelled): .end(.failed(.cancelled))
        case .failure: .end(.lookAgain)
        case .success where actions >= ModelAgent.maxSteps: .end(.lookAgain)
        case .success: .acted(changesScreen: proposed.actionID != "ui.read")
        }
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
        let fresh = (try? await turn.session.observer.observe()) ?? ""
        let before = Self.element(proposed, in: turn.screen)
        guard before.isEmpty || before != Self.element(proposed, in: fresh) else { return nil }
        run.history.append("\(run.style.name(proposed))\(before) -> skipped: the screen changed")
        return .lookAgain
    }

    /// Runs an allowed line and writes it in the history; nil when the line was refused.
    private func perform(
        _ proposed: ActionRequest, turn: AgentTurn, run: inout AgentRun
    ) async -> Result<String?, ActionError>? {
        let element = Self.element(proposed, in: turn.screen)
        let line = run.style.name(proposed) + element
            + (proposed.actionID == "mouse.click" ? " (screenshot pixels)" : "")
        guard let request = Self.onScreen(proposed, turn.screenshot), isAllowedForAgent(request, mode: turn.mode)
        else {
            run.history.append("\(line) -> refused: not allowed for the agent")
            return nil
        }
        switch await confirmIfSensitive(request, element: element, turn: turn, run: run) {
        case .refused:
            run.history.append("\(line) -> refused: needs the user's confirmation")
            return nil
        case .declined:
            return .failure(.cancelled)
        case .proceed:
            break
        }
        if let rect = await targetRect(request, turn: turn) {
            await turn.session.hooks.show?(AgentTarget(rect: rect, label: "", purpose: .act))
        }
        run.actions += 1
        await turn.session.onStep?(run.actions, request)
        let command = ResolvedCommand(input: turn.session.task, request: request, route: .agent, confidence: nil)
        let dispatching = ContinuousClock.now
        let result = await execute(command)
        run.lastAction = request.actionID
        Timing.note(AgentTiming.step(
            (turn: turn.number, step: run.actions), action: request.actionID, observe: turn.observed,
            inference: run.lineAt - turn.asked, dispatch: .now - dispatching
        ))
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

private enum Confirmation {
    case proceed, refused, declined
}

// MARK: - Confirmations, Guide and Dry-run

extension CommandEngine {
    /// Sending, deleting, paying and passwords: always the user's yes, whatever the mode or the Policy.
    fileprivate func confirmIfSensitive(
        _ request: ActionRequest, element: String, turn: AgentTurn, run: AgentRun
    ) async -> Confirmation {
        let app = SensitiveAction.app(in: turn.screen)
        guard let kind = SensitiveAction.kind(of: request, element: element, app: app) else { return .proceed }
        guard let confirm = turn.session.hooks.confirm else { return .refused }
        let what = element.isEmpty ? run.style.name(request) : String(element.dropFirst(2).dropLast())
        if await confirm(kind.question(about: what + (app.map { " · \($0)" } ?? ""))) { return .proceed }
        await record(turn.session.task, request, .cancelled, route: .agent)
        return .declined
    }

    /// Guide and Dry-run: the action is shown where it would land, and never run.
    fileprivate func showInstead(_ proposed: ActionRequest, turn: AgentTurn, run: inout AgentRun) async {
        let element = Self.element(proposed, in: turn.screen)
        let line = run.style.name(proposed) + element
        let request = Self.onScreen(proposed, turn.screenshot)
        let allowed = request.map { isAllowedForAgent($0, mode: turn.mode) } ?? false
        if let request, allowed, let rect = await targetRect(request, turn: turn) {
            let purpose: AgentTarget.Purpose = turn.mode == .guide ? .guide : .dryRun
            await turn.session.hooks.show?(AgentTarget(rect: rect, label: line, purpose: purpose))
        }
        if turn.mode == .dryRun, allowed, let request {
            let app = SensitiveAction.app(in: turn.screen)
            let asks = SensitiveAction.kind(of: request, element: element, app: app) != nil
            run.wouldRun.append(line + (asks ? String(localized: " (after asking you)") : ""))
        }
        let outcome = !allowed ? "refused: not allowed for the agent"
            : turn.mode == .guide ? "shown, not run (guide)" : "not run (dry run)"
        run.history.append("\(line) -> \(outcome)")
    }

    fileprivate func show(_ pointer: AgentPointer, turn: AgentTurn, run: inout AgentRun) async {
        var rect: CGRect?
        if let pixel = pointer.pixel {
            rect = turn.screenshot?.screenPoint(x: pixel.x, y: pixel.y).map(Self.dot)
        } else {
            rect = await turn.session.observer.locate(pointer.target)
        }
        if let rect {
            let label = pointer.label.isEmpty ? Self.element(pointer.target, in: turn.screen) : pointer.label
            await turn.session.hooks.show?(AgentTarget(rect: rect, label: label, purpose: .guide))
        }
        run.history.append("\(AgentGrammar.line(for: .point(pointer))) -> " + (rect == nil ? "not found" : "shown"))
    }

    private static func dot(_ point: CGPoint) -> CGRect {
        CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
    }

    /// Where a request lands on screen: its element, or the point it clicks.
    fileprivate func targetRect(_ request: ActionRequest, turn: AgentTurn) async -> CGRect? {
        if request.actionID == "mouse.click", let x = request.arguments["x"].flatMap(Double.init),
           let y = request.arguments["y"].flatMap(Double.init) {
            return Self.dot(CGPoint(x: x, y: y))
        }
        guard let target = request.arguments["target"] else { return nil }
        return await turn.session.observer.locate(target)
    }
}
