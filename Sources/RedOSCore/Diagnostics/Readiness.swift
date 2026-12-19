import Foundation

/// What RedOS needs and what it has, written to Application Support/RedOS/readiness.json at launch and on every
/// request, for `make doctor` and for support. It never holds a secret: only whether the API key is there.
/// When everything is in place `issues` is empty.
public struct Readiness: Codable, Sendable, Equatable {
    public struct PermissionState: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        /// granted, denied or notDetermined.
        public var status: String
        public var settingsURL: String
    }

    public struct Provider: Codable, Sendable, Equatable {
        public var id: String
        public var model: String
        public var needsKey: Bool
        /// Whether a key is stored in the Keychain; never the key itself.
        public var hasKey: Bool
        /// Copilot only: whether the copilot CLI was found.
        public var hasCLI: Bool?

        public init(id: String, model: String, needsKey: Bool, hasKey: Bool, hasCLI: Bool? = nil) {
            self.id = id
            self.model = model
            self.needsKey = needsKey
            self.hasKey = hasKey
            self.hasCLI = hasCLI
        }
    }

    public struct Models: Codable, Sendable, Equatable {
        public var speechLocale: String
        public var speechInstalled: Bool
        public var wakeWordEnabled: Bool
        /// Why the wake word is not listening although enabled.
        public var wakeWordError: String?
        /// nil when RedOS does not know yet (it asks Ollama in the background).
        public var ollamaRunning: Bool?
        public var ollamaInstalled: [String]
        /// Models a setting points at that Ollama does not have; only the assistant's model blocks anything.
        public var ollamaMissing: [String]

        public init(
            speech: (locale: String, installed: Bool), wakeWord: (enabled: Bool, error: String?),
            ollamaRunning: Bool?, ollamaInstalled: [String], ollamaMissing: [String]
        ) {
            speechLocale = speech.locale
            speechInstalled = speech.installed
            wakeWordEnabled = wakeWord.enabled
            wakeWordError = wakeWord.error
            self.ollamaRunning = ollamaRunning
            self.ollamaInstalled = ollamaInstalled
            self.ollamaMissing = ollamaMissing
        }
    }

    public struct Shortcut: Codable, Sendable, Equatable {
        public var name: String
        public var keys: String
        public var registered: Bool

        public init(name: String, keys: String, registered: Bool) {
            self.name = name
            self.keys = keys
            self.registered = registered
        }
    }

    public struct Issue: Codable, Sendable, Equatable {
        /// Stable, for scripts: permission.accessibility, provider.key, ollama.model, …
        public var id: String
        public var message: String
        public var fix: String
        /// The System Settings page to open, when there is one.
        public var settingsURL: String?
    }

    public var version: String
    public var macOS: String
    /// The language RedOS speaks, so `make doctor` answers in it too.
    public var language: String
    public var generatedAt: Date
    public var permissions: [PermissionState]
    public var provider: Provider
    public var models: Models
    public var shortcuts: [Shortcut]
    public var issues: [Issue]

    public static let defaultURL = URL.applicationSupportDirectory.appending(path: "RedOS/readiness.json")

    /// The running app: its version, the macOS version and the language it speaks.
    public struct About: Sendable {
        public var version: String
        public var macOS: String
        public var language: String

        public init(version: String, macOS: String, language: String) {
            self.version = version
            self.macOS = macOS
            self.language = language
        }
    }

    public init(
        about app: About,
        permissions: [Permission: PermissionStatus], provider: Provider, models: Models, shortcuts: [Shortcut],
        at date: Date = .now
    ) {
        version = app.version
        macOS = app.macOS
        language = app.language
        generatedAt = date
        self.permissions = Permission.allCases.map { permission in
            PermissionState(
                id: permission.rawValue, name: permission.name,
                status: Self.describe(permissions[permission] ?? .notDetermined),
                settingsURL: permission.settingsURL.absoluteString
            )
        }
        self.provider = provider
        self.models = models
        self.shortcuts = shortcuts
        issues = []
        issues = findIssues()
    }

    private static func describe(_ status: PermissionStatus) -> String {
        switch status {
        case .granted: "granted"
        case .denied: "denied"
        case .notDetermined: "notDetermined"
        }
    }

    // MARK: - Reading and writing

    public static func decode(_ data: Data) throws -> Readiness {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Readiness.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// Readable only by the current user, replaced in one step.
    public func write(to url: URL = Readiness.defaultURL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
