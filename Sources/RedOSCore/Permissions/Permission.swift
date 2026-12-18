import Foundation

public enum Permission: String, CaseIterable, Identifiable, Sendable {
    case accessibility
    case microphone
    case screenRecording

    public var id: String { rawValue }

    public var settingsURL: URL {
        let anchor = switch self {
        case .accessibility: "Privacy_Accessibility"
        case .microphone: "Privacy_Microphone"
        case .screenRecording: "Privacy_ScreenCapture"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }

    /// Its name in System Settings → Privacy & Security.
    public var name: String {
        switch self {
        case .accessibility: String(localized: "Accessibility")
        case .microphone: String(localized: "Microphone")
        case .screenRecording: String(localized: "Screen Recording")
        }
    }

    /// Why RedOS asks for it, shown when a request first needs it.
    public var why: String {
        switch self {
        case .accessibility:
            String(localized: "RedOS uses it to press buttons, fill fields and read the apps you ask it to work in.")
        case .microphone:
            String(localized: "RedOS uses it for push-to-talk, the wake word and call notes; audio stays on this Mac.")
        case .screenRecording:
            String(localized: "RedOS uses it to look at the window it is working in, only during a screen task.")
        }
    }
}

public enum PermissionStatus: Sendable, Equatable {
    case granted
    case denied
    case notDetermined
}

public protocol PermissionChecking: Sendable {
    func status(of permission: Permission) -> PermissionStatus
    func request(_ permission: Permission) async -> PermissionStatus
}
