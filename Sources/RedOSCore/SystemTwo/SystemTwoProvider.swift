import Foundation

public enum SystemTwoProvider: String, CaseIterable, Identifiable, Sendable {
    case ollama
    case copilot
    /// Claude through the user's Claude Code CLI and claude.ai subscription.
    case claudeCode = "claude-code"
    case openAI = "openai"
    case anthropic
    case gemini
    /// Answers written by hand, no network: for trying RedOS before choosing a real assistant.
    case demo

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ollama: "Ollama (local, offline)"
        case .copilot: "GitHub Copilot (CLI)"
        case .claudeCode: String(localized: "Claude (your subscription, Claude Code CLI)")
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic Claude"
        case .gemini: "Google Gemini"
        case .demo: String(localized: "Demo (no model, no network)")
        }
    }

    public var needsAPIKey: Bool {
        switch self {
        case .openAI, .anthropic, .gemini: true
        case .ollama, .copilot, .claudeCode, .demo: false
        }
    }

    /// Starting point only: the Settings window can load the provider's real model list.
    public var defaultModel: String {
        switch self {
        case .ollama: "gemma4:e4b-it-qat"
        case .copilot: "claude-haiku-5.5"
        case .claudeCode: "haiku"
        case .openAI: "gpt-5.4-mini"
        case .anthropic: "claude-haiku-4-5"
        case .gemini: "gemini-3.8-flash"
        case .demo: DemoClient.model
        }
    }
}

public struct SystemTwoConfiguration: Sendable, Equatable {
    public var provider: SystemTwoProvider
    public var model: String
    public var apiKey: String?
    public var copilotPath: String?
    public var claudePath: String?

    public init(
        provider: SystemTwoProvider, model: String, apiKey: String? = nil, copilotPath: String? = nil,
        claudePath: String? = nil
    ) {
        self.provider = provider
        self.model = model
        self.apiKey = apiKey
        self.copilotPath = copilotPath
        self.claudePath = claudePath
    }

    public var displayName: String {
        "\(provider.displayName) · \(model)"
    }

    /// `reasoningEffort` applies to Copilot and Claude Code only (e.g. "low" for long, well-specified outputs like
    /// diagrams).
    public func client(reasoningEffort: String? = nil) throws -> any ChatCompleting & ModelListing {
        if provider.needsAPIKey, apiKey?.isEmpty ?? true {
            throw ProviderError.missingAPIKey(provider.displayName)
        }
        let key = apiKey ?? ""
        switch provider {
        case .demo:
            return DemoClient()
        case .ollama:
            return OllamaClient(model: model)
        case .copilot:
            guard let copilotPath, FileManager.default.isExecutableFile(atPath: copilotPath) else {
                throw ProviderError.commandFailed(String(localized: "Copilot CLI not found. Set its path in Settings."))
            }
            return CopilotACPClient(
                executable: URL(filePath: copilotPath), model: model, reasoningEffort: reasoningEffort
            )
        case .claudeCode:
            guard let claudePath, FileManager.default.isExecutableFile(atPath: claudePath) else {
                throw ProviderError.commandFailed(
                    String(localized: "Claude Code CLI not found. Set its path in Settings.")
                )
            }
            return ClaudeCodeClient(executable: URL(filePath: claudePath), model: model, effort: reasoningEffort)
        case .openAI:
            return OpenAICompatibleClient(
                service: "OpenAI", baseURL: URL(string: "https://api.openai.com/v1")!, apiKey: key, model: model
            )
        case .anthropic:
            return AnthropicClient(apiKey: key, model: model)
        case .gemini:
            return OpenAICompatibleClient(
                service: "Gemini",
                baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")!,
                apiKey: key,
                model: model
            )
        }
    }
}
