import Foundation
import RedOSCore
import RedOSVoice

// MARK: - readiness.json, for `make doctor`

extension AppController {
    /// Writes Application Support/RedOS/readiness.json in the background: at launch and on every request.
    /// It holds whether the API key is there, never the key.
    func writeReadiness() {
        let settings = settings
        let shortcuts = shortcuts
        Task { [weak self] in
            guard let self else { return }
            permissions.refresh()
            await ollama.refresh()
            let readiness = Readiness(
                about: .init(
                    version: AppInfo.version, macOS: ProcessInfo.processInfo.operatingSystemVersionString,
                    language: Bundle.main.preferredLocalizations.first ?? "en"
                ),
                permissions: permissions.statuses, provider: await provider(settings),
                models: await models(settings), shortcuts: shortcuts
            )
            do {
                try readiness.write()
            } catch {
                Timing.note("readiness.json not written: \(error.localizedDescription)")
            }
        }
    }

    private func provider(_ settings: AppSettings) async -> Readiness.Provider {
        let provider = settings.systemTwoProvider
        var hasCLI: Bool?
        if provider == .copilot {
            let path = settings.copilotPath
            hasCLI = FileManager.default.isExecutableFile(atPath: path) ? true : await CopilotCLI.locate() != nil
        } else if provider == .claudeCode {
            let path = settings.claudePath
            hasCLI = FileManager.default.isExecutableFile(atPath: path) ? true : await ClaudeCodeCLI.locate() != nil
        }
        return Readiness.Provider(
            id: provider.rawValue, model: settings.systemTwoModel, needsKey: provider.needsAPIKey,
            hasKey: provider.needsAPIKey && !(Keychain.secret(for: provider.rawValue) ?? "").isEmpty,
            hasCLI: hasCLI
        )
    }

    private func models(_ settings: AppSettings) async -> Readiness.Models {
        let wanted = settings.localModels + (settings.systemTwoProvider == .ollama ? [settings.systemTwoModel] : [])
        let speechInstalled = await SpeechSupport.isInstalled(Locale(identifier: settings.voiceLocale))
        return Readiness.Models(
            speech: (settings.voiceLocale, speechInstalled),
            wakeWord: (settings.wakeWordEnabled, wakeWordError),
            ollamaRunning: ollama.isRunning, ollamaInstalled: ollama.installed ?? [],
            ollamaMissing: ollama.isRunning ? ollama.missing(wanted) : []
        )
    }
}
