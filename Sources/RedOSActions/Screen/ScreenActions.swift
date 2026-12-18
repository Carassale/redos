import ApplicationServices
import Foundation
import RedOSCore

struct PressElementAction: Action {
    let id = "ui.press"
    let summary = "Press, click, open or select an on-screen element by its name or label: a button, link, tab,"
        + " checkbox, menu or menu item (e.g. the Save button, the File menu)."
    let risk = RiskLevel.moderate
    let parameters = [
        ActionParameter("target", description: "Only the element's visible name, e.g. Save or File")
    ]
    let requiredPermissions = [Permission.accessibility]

    @MainActor
    func run(_ arguments: ActionArguments) async throws {
        let target = try ScreenReader.find(try arguments.target())
        if AXUIElementPerformAction(target.element, kAXPressAction as CFString) == .success { return }
        // Some web and custom controls ignore AXPress: click their center instead.
        guard let frame = target.element.frame else {
            throw ActionError.failed(String(localized: "Could not press “\(target.label)”."))
        }
        try InputEvents.click(at: CGPoint(x: frame.midX, y: frame.midY))
    }
}

struct FillFieldAction: Action {
    let id = "ui.fill"
    let summary = "Write text into a text field chosen by its name or label (e.g. the Email field),"
        + " replacing its content. Not for the field where the cursor already is."
    let risk = RiskLevel.moderate
    let parameters = [
        ActionParameter("target", description: "Only the field's visible name or placeholder, e.g. Email"),
        ActionParameter("text", sensitive: true, description: "The exact text to write"),
    ]
    let requiredPermissions = [Permission.accessibility]

    @MainActor
    func run(_ arguments: ActionArguments) async throws {
        let target = try ScreenReader.find(try arguments.target())
        let text = try arguments.string("text")
        // Typing (not setting AXValue) so web forms see real input events.
        if AXUIElementSetAttributeValue(target.element, kAXFocusedAttribute as CFString, kCFBooleanTrue) != .success {
            guard let frame = target.element.frame else {
                throw ActionError.failed(String(localized: "Could not focus “\(target.label)”."))
            }
            try InputEvents.click(at: CGPoint(x: frame.midX, y: frame.midY))
        }
        try await Task.sleep(for: .milliseconds(100))
        try InputEvents.selectAll()
        try await InputEvents.type(text)
    }
}

struct ReadScreenAction: ReportingAction {
    let id = "ui.read"
    let summary = "Read out the text visible in the frontmost window, verbatim (no summaries)."
    let risk = RiskLevel.safe
    let requiredPermissions = [Permission.accessibility]

    @MainActor
    func report(_ arguments: ActionArguments) async throws -> String {
        try ScreenReader.snapshot().reading
    }
}

/// The agent's eyes: the frontmost app's numbered elements and text, and its window as an image if allowed.
public struct AccessibilityObserver: ScreenObserving {
    private let seesScreen: Bool

    /// `seesScreen`: models may get screenshots of the frontmost window.
    public init(seesScreen: Bool = false) {
        self.seesScreen = seesScreen
    }

    /// The newest streamed frame while a task runs, otherwise a capture of the window.
    @MainActor
    public func screenshot() async -> Screenshot? {
        guard seesScreen else { return nil }
        if let streamed = await ScreenStream.shared.frontmostWindow() { return streamed }
        return await WindowCapture.frontmost()
    }

    /// The screen is streamed only while a task runs, and only when the user lets the assistant see it.
    @MainActor
    public func begin(mode: AgentMode) async {
        InputEvents.keepsPointer = !mode.movesPointer
        if seesScreen { await ScreenStream.shared.start() }
    }

    @MainActor
    public func end() async {
        InputEvents.keepsPointer = false
        await ScreenStream.shared.stop()
    }

    @MainActor
    public func locate(_ target: String) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        return (try? ScreenReader.find(target))?.element.frame
    }

    @MainActor
    public func settle() async {
        let rule = ScreenSettle()
        guard ScreenStream.shared.isRunning else {
            try? await Task.sleep(for: rule.limit)
            return
        }
        let start = ContinuousClock.now
        while !rule.isSettled(start: start, lastChange: ScreenStream.shared.lastChange, now: .now) {
            try? await Task.sleep(for: .milliseconds(40))
            if Task.isCancelled { return }
        }
    }

    @MainActor
    public func observe() throws -> String {
        guard AXIsProcessTrusted() else { throw ActionError.permissionMissing(.accessibility) }
        return try ScreenReader.snapshot().listing
    }

    @MainActor
    public func selectedText() -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let focused = AXUIElementCreateSystemWide().element(kAXFocusedUIElementAttribute)
        return focused?.string(kAXSelectedTextAttribute)
    }

    @MainActor
    public func screenContent() -> ScreenContent? {
        guard AXIsProcessTrusted() else { return nil }
        return try? ScreenReader.content()
    }

    @MainActor
    public func frontmost() -> String? {
        AXIsProcessTrusted() ? ScreenReader.frontmost() : nil
    }
}

extension ActionArguments {
    /// "#12" as is; spoken names without role words ("Continue button" -> "Continue").
    fileprivate func target() throws(ActionError) -> String {
        let target = try string("target")
        return target.hasPrefix("#") ? target : UITarget.clean(target) ?? target
    }
}
