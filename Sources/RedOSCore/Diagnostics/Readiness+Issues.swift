import Foundation

extension Readiness {
    private static let keyboardSettings = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"

    /// What is missing, each with the fix in plain words and, when there is one, the System Settings page.
    func findIssues() -> [Issue] {
        permissionIssues() + providerIssues() + modelIssues() + shortcutIssues()
    }

    private func permissionIssues() -> [Issue] {
        permissions.filter { $0.status != "granted" }.map { state in
            let why = Permission(rawValue: state.id)?.why ?? ""
            return Issue(
                id: "permission.\(state.id)",
                message: String(localized: "\(state.name) is not allowed.") + " " + why,
                fix: String(
                    localized: "Open System Settings → Privacy & Security → \(state.name) and turn on RedOS."
                ),
                settingsURL: state.settingsURL
            )
        }
    }

    private func providerIssues() -> [Issue] {
        var issues: [Issue] = []
        if provider.needsKey, !provider.hasKey {
            issues.append(Issue(
                id: "provider.key",
                message: String(localized: "The assistant (\(provider.id)) has no API key."),
                fix: String(
                    localized: "In RedOS, open Settings → Setup → Assistant and paste the key, or choose Demo."
                ),
                settingsURL: nil
            ))
        }
        if provider.hasCLI == false, provider.id == SystemTwoProvider.claudeCode.rawValue {
            issues.append(Issue(
                id: "provider.claude",
                message: String(localized: "The Claude Code CLI was not found."),
                fix: String(localized: """
                    Run “curl -fsSL https://claude.ai/install.sh | bash”, then “claude” once to sign in.
                    """),
                settingsURL: nil
            ))
        } else if provider.hasCLI == false {
            issues.append(Issue(
                id: "provider.copilot",
                message: String(localized: "The GitHub Copilot CLI was not found."),
                fix: String(localized: "Run “npm install -g @github/copilot”, then “copilot” once to sign in."),
                settingsURL: nil
            ))
        }
        return issues
    }

    private func modelIssues() -> [Issue] {
        var issues: [Issue] = []
        if !models.speechInstalled {
            let before26 = String(localized: "Before macOS 26, turn on Dictation for this language.")
            issues.append(Issue(
                id: "speech.model",
                message: String(localized: "The speech model for \(models.speechLocale) is not on this Mac."),
                fix: String(localized: "In RedOS, open Settings → Setup → Voice → Download.") + " " + before26,
                settingsURL: Self.keyboardSettings
            ))
        }
        if models.wakeWordEnabled, let error = models.wakeWordError {
            issues.append(Issue(
                id: "wakeword", message: String(localized: "“Hey Red” is not listening: \(error)"),
                fix: String(
                    localized: "Allow the microphone, then turn the wake word off and on in Settings → General."
                ),
                settingsURL: Permission.microphone.settingsURL.absoluteString
            ))
        }
        if provider.id == SystemTwoProvider.ollama.rawValue {
            issues += ollamaIssues()
        }
        return issues
    }

    /// Ollama is optional: it matters only when the assistant runs on it.
    private func ollamaIssues() -> [Issue] {
        if models.ollamaRunning == false {
            return [Issue(
                id: "ollama.running",
                message: String(localized: "The assistant runs on Ollama, which is not running."),
                fix: String(
                    localized: "Open Ollama (or run “ollama serve”), or choose another assistant in Setup."
                ),
                settingsURL: nil
            )]
        }
        guard models.ollamaRunning == true, models.ollamaMissing.contains(provider.model) else { return [] }
        return [Issue(
            id: "ollama.model", message: String(localized: "Ollama does not have the model \(provider.model)."),
            fix: String(localized: "Run “ollama pull \(provider.model)”, or download it in Settings → Setup."),
            settingsURL: nil
        )]
    }

    private func shortcutIssues() -> [Issue] {
        shortcuts.filter { !$0.registered }.map { shortcut in
            Issue(
                id: "shortcut.\(shortcut.keys)",
                message: String(
                    localized: "The shortcut \(shortcut.keys) (\(shortcut.name)) is used by another app."
                ),
                fix: String(localized: "Free it in System Settings → Keyboard → Keyboard Shortcuts.") + " "
                    + String(localized: "Or quit the app that uses it."),
                settingsURL: Self.keyboardSettings
            )
        }
    }
}
