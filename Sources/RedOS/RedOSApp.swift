import RedOSCore
import RedOSVoice
import SwiftUI

/// macOS 15 and later decide which windows open at launch with `defaultLaunchBehavior`; macOS 14 has no such
/// modifier, so it runs the same scenes without it and `AppDelegate` closes what should not be open.
@main
enum RedOSMain {
    static func main() {
        // CI on older macOS: the binary loads (every newer symbol is weakly linked) and exits.
        if CommandLine.arguments.contains("--self-check") {
            print("RedOS \(AppInfo.version) loads on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
            print("launch: \(LaunchStyle.current), speech: \(SpeechBackend.current.rawValue)")
            exit(0)
        }
        if #available(macOS 15, *), LaunchStyle.current == .modern {
            RedOSApp.main()
        } else {
            RedOSLegacyApp.main()
        }
    }
}

@available(macOS 15, *)
struct RedOSApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuScene(controller: appDelegate.controller)
        PermissionsWindow(controller: appDelegate.controller)
            .defaultLaunchBehavior(.suppressed)
        // Opens on Setup at first launch or while a permission is missing.
        SettingsWindow(controller: appDelegate.controller)
            .defaultLaunchBehavior(SettingsView.needsSetup ? .presented : .suppressed)
    }
}

struct RedOSLegacyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuScene(controller: appDelegate.controller)
        PermissionsWindow(controller: appDelegate.controller)
        SettingsWindow(controller: appDelegate.controller)
    }
}

struct MenuScene: Scene {
    let controller: AppController

    var body: some Scene {
        MenuBarExtra {
            MenuContent(controller: controller)
        } label: {
            // Filled circle: an answer arrived while the panel was closed.
            Image(systemName: controller.hasUnseenResult ? "circle.hexagongrid.circle.fill" : "circle.hexagongrid.fill")
        }
    }
}

struct PermissionsWindow: Scene {
    let controller: AppController

    var body: some Scene {
        Window("Permissions", id: WindowID.permissions) {
            PermissionsView(permissions: controller.permissions)
        }
        .windowResizability(.contentSize)
    }
}

struct SettingsWindow: Scene {
    let controller: AppController

    var body: some Scene {
        Window("Settings", id: WindowID.settings) {
            SettingsView(controller: controller)
        }
        .windowResizability(.contentSize)
    }
}

enum WindowID {
    static let permissions = "permissions"
    static let settings = "settings"
}

enum AppInfo {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }
}
