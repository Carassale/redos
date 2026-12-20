import Foundation
import RedOSCore
import RedOSVoice

extension AgentMode {
    static let defaultsKey = "agent.mode"
}

/// Who makes the fast decisions (System One): the local model, or a Jev-compatible service.
enum DecisionProvider: String, CaseIterable, Identifiable {
    case local
    case codiv
    case custom

    var id: String { rawValue }

    static let keyAccount = "jev"
}

/// User settings in UserDefaults; API keys are stored separately in the Keychain.
struct AppSettings: Equatable {
    var systemOneModel: String
    var extractionModel: String
    var threshold: Double
    var decisionProvider: DecisionProvider
    /// Base URL of a custom Jev-compatible server.
    var jevURL: String
    var jevModel: String
    var systemTwoProvider: SystemTwoProvider
    var systemTwoModel: String
    var copilotPath: String
    var claudePath: String
    /// System Two stays on this Mac whatever the provider.
    var offlineOnly: Bool
    /// Cloud requests per day before switching to the local model; 0 = no limit.
    var dailyCloudLimit: Int
    /// Plans and the screen agent use System Two, and System One acts only when very sure.
    var prefersAccuracy: Bool
    /// Answer from the assistant, or work on the Mac (browser, apps) to get to the answer.
    var workStyle: WorkStyle
    /// The screen agent and screen questions may send an image of the frontmost window to System Two.
    var seesScreen: Bool
    /// The screen agent writes one command per line and each runs as soon as it is written; off: the previous
    /// agent, one JSON action per model reply.
    var agentStreams: Bool
    /// What the screen agent may do: guide, dry run, background (default) or drive.
    var agentMode: AgentMode
    var persona: Persona
    /// The user's own persona description, for `Persona.custom`.
    var customPersona: String
    /// RedOS speaks first: meetings, battery, call apps.
    var isProactive: Bool
    var morningBriefing: Bool
    var voiceLocale: String
    var speaksAnswers: Bool
    /// After a spoken request the microphone stays open for a follow-up.
    var keepsListening: Bool
    /// Apple's speech model or Whisper, both on this Mac.
    var speechEngine: SpeechEngine
    /// Names and terms the speech model should spell right, separated by commas.
    var vocabulary: String
    /// Seconds of silence that end a hands-free dictation.
    var dictationPause: Double
    var wakeWordEnabled: Bool
    /// Minimum wake word score: lower hears more, but also triggers by mistake more often.
    var wakeWordThreshold: Double
    /// Other apps (VS Code, Claude…) can send commands to RedOS over MCP.
    var mcpServerEnabled: Bool
    var mcpServerPort: Int
    var mcpAllowsScreenReading: Bool

    static let defaultSystemOneModel = "gemma4:e4b-it-qat"
    // Smaller model: argument extraction is generation-bound (eval: 0.44 s vs 0.79 s, same accuracy).
    static let defaultExtractionModel = "gemma4:e2b-it-qat"

    init(defaults: UserDefaults = .standard) {
        systemOneModel = defaults.string(forKey: "systemOne.model") ?? Self.defaultSystemOneModel
        extractionModel = defaults.string(forKey: "systemOne.extractionModel") ?? Self.defaultExtractionModel
        threshold = defaults.object(forKey: "systemOne.threshold") as? Double ?? 0.5
        jevURL = defaults.string(forKey: "systemOne.jevURL") ?? ""
        decisionProvider = defaults.string(forKey: "systemOne.provider").flatMap(DecisionProvider.init)
            ?? (jevURL.isEmpty ? .local : .custom)
        jevModel = defaults.string(forKey: "systemOne.jevModel") ?? "openjev-latest"
        // A new install starts on Demo (works offline, nothing to set up); existing installs kept Ollama.
        let fresh = !defaults.bool(forKey: SetupView.seenKey)
        systemTwoProvider = defaults.string(forKey: "systemTwo.provider").flatMap(SystemTwoProvider.init)
            ?? (fresh ? .demo : .ollama)
        systemTwoModel = defaults.string(forKey: "systemTwo.model") ?? systemTwoProvider.defaultModel
        copilotPath = defaults.string(forKey: "systemTwo.copilotPath") ?? ""
        claudePath = defaults.string(forKey: "systemTwo.claudePath") ?? ""
        offlineOnly = defaults.bool(forKey: "systemTwo.offlineOnly")
        dailyCloudLimit = defaults.integer(forKey: "systemTwo.dailyLimit")
        prefersAccuracy = defaults.object(forKey: "routing.prefersAccuracy") as? Bool ?? true
        workStyle = defaults.string(forKey: "routing.workStyle").flatMap(WorkStyle.init) ?? .answer
        seesScreen = defaults.bool(forKey: "agent.screenshots")
        agentStreams = defaults.object(forKey: "agent.streams") as? Bool ?? true
        agentMode = defaults.string(forKey: AgentMode.defaultsKey).flatMap(AgentMode.init) ?? .standard
        persona = defaults.string(forKey: "behavior.persona").flatMap(Persona.init) ?? .neutral
        customPersona = defaults.string(forKey: "behavior.customPersona") ?? ""
        isProactive = defaults.object(forKey: "proactive.enabled") as? Bool ?? true
        morningBriefing = defaults.object(forKey: "proactive.briefing") as? Bool ?? true
        voiceLocale = defaults.string(forKey: "voice.locale") ?? Self.defaultVoiceLocale
        speaksAnswers = defaults.object(forKey: "voice.speaksAnswers") as? Bool ?? true
        keepsListening = defaults.object(forKey: "voice.conversation") as? Bool ?? true
        speechEngine = defaults.string(forKey: "voice.engine").flatMap(SpeechEngine.init) ?? .system
        vocabulary = defaults.string(forKey: "voice.vocabulary") ?? ""
        dictationPause = defaults.object(forKey: "voice.pause") as? Double ?? 1.5
        wakeWordEnabled = defaults.bool(forKey: "voice.wakeWord")
        wakeWordThreshold = defaults.object(forKey: "voice.wakeWordThreshold") as? Double ?? 0.5
        mcpServerEnabled = defaults.bool(forKey: "mcp.server")
        mcpServerPort = defaults.object(forKey: "mcp.serverPort") as? Int ?? 47821
        mcpAllowsScreenReading = defaults.bool(forKey: "mcp.screenReading")
    }

    /// The Mac's language when it is Italian or English, otherwise US English.
    private static var defaultVoiceLocale: String {
        Locale.current.language.languageCode?.identifier == "it" ? "it_IT" : "en_US"
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(systemOneModel, forKey: "systemOne.model")
        defaults.set(extractionModel, forKey: "systemOne.extractionModel")
        defaults.set(threshold, forKey: "systemOne.threshold")
        defaults.set(jevURL.isEmpty ? nil : jevURL, forKey: "systemOne.jevURL")
        defaults.set(decisionProvider.rawValue, forKey: "systemOne.provider")
        defaults.set(jevModel, forKey: "systemOne.jevModel")
        defaults.set(systemTwoProvider.rawValue, forKey: "systemTwo.provider")
        defaults.set(systemTwoModel, forKey: "systemTwo.model")
        defaults.set(copilotPath, forKey: "systemTwo.copilotPath")
        defaults.set(claudePath, forKey: "systemTwo.claudePath")
        defaults.set(offlineOnly, forKey: "systemTwo.offlineOnly")
        defaults.set(dailyCloudLimit, forKey: "systemTwo.dailyLimit")
        defaults.set(prefersAccuracy, forKey: "routing.prefersAccuracy")
        defaults.set(workStyle.rawValue, forKey: "routing.workStyle")
        defaults.set(seesScreen, forKey: "agent.screenshots")
        defaults.set(agentStreams, forKey: "agent.streams")
        defaults.set(agentMode.rawValue, forKey: AgentMode.defaultsKey)
        defaults.set(persona.rawValue, forKey: "behavior.persona")
        defaults.set(customPersona, forKey: "behavior.customPersona")
        defaults.set(isProactive, forKey: "proactive.enabled")
        defaults.set(morningBriefing, forKey: "proactive.briefing")
        defaults.set(voiceLocale, forKey: "voice.locale")
        defaults.set(speaksAnswers, forKey: "voice.speaksAnswers")
        defaults.set(keepsListening, forKey: "voice.conversation")
        defaults.set(speechEngine.rawValue, forKey: "voice.engine")
        defaults.set(vocabulary, forKey: "voice.vocabulary")
        defaults.set(dictationPause, forKey: "voice.pause")
        defaults.set(wakeWordEnabled, forKey: "voice.wakeWord")
        defaults.set(wakeWordThreshold, forKey: "voice.wakeWordThreshold")
        defaults.set(mcpServerEnabled, forKey: "mcp.server")
        defaults.set(mcpServerPort, forKey: "mcp.serverPort")
        defaults.set(mcpAllowsScreenReading, forKey: "mcp.screenReading")
    }

    func systemTwo(apiKey: String? = nil) -> SystemTwoConfiguration {
        SystemTwoConfiguration(
            provider: systemTwoProvider,
            model: systemTwoModel,
            apiKey: apiKey ?? Keychain.secret(for: systemTwoProvider.rawValue),
            copilotPath: copilotPath,
            claudePath: claudePath
        )
    }
}
