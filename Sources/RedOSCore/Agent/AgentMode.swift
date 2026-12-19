import CoreGraphics
import Foundation

/// How the screen agent may touch the Mac.
public enum AgentMode: String, CaseIterable, Sendable, Codable, Identifiable {
    /// Points at and annotates what to click, explains; never acts.
    case guide
    /// Shows what it would do, one turn, and does nothing.
    case dryRun = "dry-run"
    /// Acts through Accessibility and the keyboard; the user's pointer stays where it is.
    case background
    /// Real mouse and keyboard, like a person at the Mac.
    case drive

    /// Through Accessibility, as RedOS has always acted, now with typing and keys under Policy and confirmations.
    public static let standard = AgentMode.background

    public var id: String { rawValue }

    /// The agent runs actions (otherwise it only reads and shows).
    public var acts: Bool {
        self == .background || self == .drive
    }

    /// Clicks may move the pointer (Background presses the element under a point instead).
    public var movesPointer: Bool {
        self == .drive
    }

    /// Typing, keys and clicks by position act like a person at the keyboard.
    public static let inputActions: Set<String> = ["text.type", "key.press", "mouse.click"]

    /// Whether the mode lets a line run at all; the engine's own list, risk and Policy still apply.
    public func permits(_ actionID: String) -> Bool {
        acts || actionID == "ui.read"
    }
}

/// What can never happen without the user saying yes, whatever the mode or the Policy.
public enum SensitiveKind: String, Sendable, Equatable {
    case send, delete, payment, password

    /// The question in the HUD, e.g. "Send? Button “Invia” in Mail".
    public func question(about target: String) -> String {
        switch self {
        case .send: String(localized: "Send? \(target)")
        case .delete: String(localized: "Delete? \(target)")
        case .payment: String(localized: "Pay or buy? \(target)")
        case .password: String(localized: "Enter a password? \(target)")
        }
    }
}

public enum SensitiveAction {
    private static let words: [(SensitiveKind, Set<String>)] = [
        (.password, ["password", "passcode", "passwort", "pin", "otp", "2fa"]),
        (.payment, [
            "pay", "paga", "pagare", "paga ora", "buy", "compra", "acquista", "acquisto", "purchase", "checkout",
            "ordina", "order", "abbonati", "subscribe",
        ]),
        (.delete, [
            "delete", "elimina", "eliminare", "cancella", "remove", "rimuovi", "trash", "cestina", "cestino",
            "erase", "svuota", "empty",
        ]),
        (.send, ["send", "invia", "inviare", "submit", "pubblica", "publish", "post", "rispondi a tutti", "tweet"]),
    ]

    /// Apps where Return sends what was typed.
    private static let messagingApps: Set<String> = [
        "mail", "messages", "messaggi", "slack", "microsoft teams", "teams", "whatsapp", "telegram", "discord",
        "signal", "outlook", "microsoft outlook", "spark", "mimestream",
    ]

    /// `element` is the listing's description of the target (" (button \"Invia\")"); `app` the frontmost app.
    public static func kind(of request: ActionRequest, element: String, app: String?) -> SensitiveKind? {
        let label = (element + " " + (request.arguments["target"].map { $0.hasPrefix("#") ? "" : $0 } ?? ""))
            .lowercased()
        switch request.actionID {
        case "ui.fill", "text.type":
            if label.contains("password field") || matches(label, .password) { return .password }
            return nil
        case "key.press":
            return keyKind(request.arguments["keys"] ?? "", app: app)
        case "ui.press", "mouse.click":
            return [SensitiveKind.payment, .delete, .send].first { matches(label, $0) }
        default:
            return nil
        }
    }

    private static func keyKind(_ keys: String, app: String?) -> SensitiveKind? {
        guard let chord = KeyChord(keys) else { return nil }
        if chord.key == "delete" || chord.key == "forwarddelete", chord.modifiers.contains(.command) {
            return .delete
        }
        guard chord.key == "return" else { return nil }
        if chord.modifiers.contains(.command) { return .send }
        return messagingApps.contains(app?.lowercased() ?? "") ? .send : nil
    }

    /// Whole words (or phrases) only: "Posta" is not "post", "Ordinamento" is not "ordina".
    private static func matches(_ label: String, _ kind: SensitiveKind) -> Bool {
        let list = words.first { $0.0 == kind }?.1 ?? []
        let tokens = label.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let joined = " " + tokens.joined(separator: " ") + " "
        return list.contains { joined.contains(" \($0) ") }
    }

    /// "App: Mail, window …" → "Mail".
    public static func app(in screen: String) -> String? {
        guard let first = screen.split(separator: "\n").first, first.hasPrefix("App: ") else { return nil }
        let name = first.dropFirst(5).prefix { $0 != "," }
        return name.isEmpty ? nil : String(name)
    }
}

/// Where the agent is about to act or what it points at, in screen points (top-left origin).
public struct AgentTarget: Sendable, Equatable {
    public enum Purpose: Sendable, Equatable {
        /// The next action lands here.
        case act
        /// Guide mode: what the user should look at or click.
        case guide
        /// Dry-run: where the action would land.
        case dryRun
    }

    public let rect: CGRect
    public let label: String
    public let purpose: Purpose

    public init(rect: CGRect, label: String, purpose: Purpose) {
        self.rect = rect
        self.label = label
        self.purpose = purpose
    }
}

/// What the app does around the agent's lines: asks the user, and shows where the agent acts or points.
public struct AgentHooks: Sendable {
    /// Asks the question; true when the user confirms. Without it, sensitive lines are refused.
    public var confirm: (@MainActor @Sendable (String) async -> Bool)?
    /// Shows a target (the companion cursor flies there); returns once the user can see it.
    public var show: (@MainActor @Sendable (AgentTarget) async -> Void)?

    public init(
        confirm: (@MainActor @Sendable (String) async -> Bool)? = nil,
        show: (@MainActor @Sendable (AgentTarget) async -> Void)? = nil
    ) {
        self.confirm = confirm
        self.show = show
    }
}
