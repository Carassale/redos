import Foundation

/// Which App runs: macOS 15 and later use `defaultLaunchBehavior` to keep windows closed at launch; macOS 14 has
/// no such modifier, so it runs the legacy App and `AppDelegate` closes the windows that should not be open.
public enum LaunchStyle: Equatable, Sendable {
    case modern
    case legacy

    /// Development only, to try the macOS 14 launch on a newer Mac: `REDOS_LEGACY_APP=1`.
    public static let overrideKey = "REDOS_LEGACY_APP"

    public static func forSystem(major: Int, environment: [String: String] = [:]) -> LaunchStyle {
        major < 15 || environment[overrideKey] == "1" ? .legacy : .modern
    }

    public static var current: LaunchStyle {
        forSystem(
            major: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            environment: ProcessInfo.processInfo.environment
        )
    }
}
