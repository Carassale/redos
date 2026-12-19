import Foundation
import Testing
@testable import RedOSCore

/// readiness.json: what RedOS writes, the issues it finds, and scripts/doctor.sh reading it back.
@Suite struct ReadinessTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    private static let allGranted = Dictionary(uniqueKeysWithValues: Permission.allCases.map { ($0, .granted) })
        as [Permission: PermissionStatus]
    private static let shortcuts = [Readiness.Shortcut(name: "Kill switch", keys: "⌃⌥Esc", registered: true)]

    private static func readiness(
        permissions: [Permission: PermissionStatus] = allGranted,
        provider: Readiness.Provider = .init(id: "anthropic", model: "claude", needsKey: true, hasKey: true),
        speech: Bool = true, wakeWordError: String? = nil, ollama: (Bool?, [String]) = (true, []),
        shortcuts: [Readiness.Shortcut] = shortcuts, language: String = "en"
    ) -> Readiness {
        Readiness(
            about: .init(version: "1.0 (1)", macOS: "Version 26.1", language: language),
            permissions: permissions, provider: provider,
            models: .init(
                speech: ("it-IT", speech), wakeWord: (wakeWordError != nil, wakeWordError),
                ollamaRunning: ollama.0, ollamaInstalled: ["gemma4:e4b-it-qat"], ollamaMissing: ollama.1
            ),
            shortcuts: shortcuts, at: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    @Test func everythingInPlaceMeansNoIssues() {
        #expect(Self.readiness().issues.isEmpty)
    }

    @Test func theFileRoundTripsAndNeverHoldsTheKey() throws {
        let readiness = Self.readiness(provider: .init(id: "openai", model: "gpt", needsKey: true, hasKey: false))
        let data = try readiness.encoded()
        #expect(try Readiness.decode(data) == readiness)
        let text = String(bytes: data, encoding: .utf8) ?? ""
        #expect(text.contains(#""hasKey" : false"#))
        #expect(!text.lowercased().contains("apikey"))
        #expect(text.contains("2027-01-15T08:00:00Z"))
    }

    @Test func aHandWrittenFileParses() throws {
        let json = """
            {"version":"1.0","macOS":"14.6","language":"it","generatedAt":"2026-12-19T10:00:00Z",
             "permissions":[{"id":"microphone","name":"Microfono","status":"denied",
               "settingsURL":"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"}],
             "provider":{"id":"demo","model":"demo","needsKey":false,"hasKey":false},
             "models":{"speechLocale":"it-IT","speechInstalled":true,"wakeWordEnabled":false,
               "ollamaInstalled":[],"ollamaMissing":[]},
             "shortcuts":[],"issues":[{"id":"permission.microphone","message":"m","fix":"f"}]}
            """
        let readiness = try Readiness.decode(Data(json.utf8))
        #expect(readiness.models.ollamaRunning == nil)
        #expect(readiness.issues.map(\.id) == ["permission.microphone"])
        #expect(readiness.issues.first?.settingsURL == nil)
    }

    @Test func eachMissingPermissionIsAnIssueWithItsPageAndWhy() {
        let readiness = Self.readiness(permissions: [.microphone: .granted, .accessibility: .denied])
        #expect(readiness.issues.map(\.id) == ["permission.accessibility", "permission.screenRecording"])
        let accessibility = readiness.issues[0]
        #expect(accessibility.settingsURL == Permission.accessibility.settingsURL.absoluteString)
        #expect(accessibility.message.contains(Permission.accessibility.why))
    }

    @Test func aMissingKeyOrCLIIsAnIssueButDemoNeedsNothing() {
        let noKey = Self.readiness(provider: .init(id: "gemini", model: "g", needsKey: true, hasKey: false))
        #expect(noKey.issues.map(\.id) == ["provider.key"])
        let copilot = Readiness.Provider(id: "copilot", model: "c", needsKey: false, hasKey: false, hasCLI: false)
        let noCLI = Self.readiness(provider: copilot)
        #expect(noCLI.issues.map(\.id) == ["provider.copilot"])
        let demo = Self.readiness(provider: .init(id: "demo", model: "demo", needsKey: false, hasKey: false))
        #expect(demo.issues.isEmpty)
    }

    @Test func ollamaMattersOnlyWhenTheAssistantRunsOnIt() {
        let ollama = Readiness.Provider(id: "ollama", model: "gemma4:e4b-it-qat", needsKey: false, hasKey: false)
        #expect(Self.readiness(provider: ollama, ollama: (false, [])).issues.map(\.id) == ["ollama.running"])
        let missing = Self.readiness(provider: ollama, ollama: (true, ["gemma4:e4b-it-qat"]))
        #expect(missing.issues.map(\.id) == ["ollama.model"])
        #expect(Self.readiness(ollama: (false, ["gemma4:e4b-it-qat"])).issues.isEmpty)
    }

    @Test func voiceWakeWordAndShortcutsAreChecked() {
        let readiness = Self.readiness(
            speech: false, wakeWordError: "no microphone",
            shortcuts: [.init(name: "Command panel", keys: "⌥Space", registered: false)]
        )
        #expect(readiness.issues.map(\.id) == ["speech.model", "wakeword", "shortcut.⌥Space"])
        #expect(readiness.issues.allSatisfy { $0.settingsURL?.hasPrefix("x-apple.systempreferences:") == true })
    }

    // MARK: - scripts/doctor.sh

    @Test func doctorSaysAllGoodWhenNothingIsMissing() throws {
        let (status, output) = try Self.doctor(Self.readiness())
        #expect(status == 0)
        #expect(output.contains("All good"))
        #expect(output.contains("anthropic · claude · key present"))
    }

    @Test func doctorListsEachIssueWithTheFixAndThePage() throws {
        let readiness = Self.readiness(
            permissions: [.accessibility: .granted, .microphone: .granted],
            provider: .init(id: "openai", model: "gpt", needsKey: true, hasKey: false), language: "it"
        )
        let (status, output) = try Self.doctor(readiness)
        #expect(status == 1)
        #expect(output.contains("Cose da sistemare: 2"))
        for issue in readiness.issues {
            #expect(output.contains(issue.message))
            #expect(output.contains(issue.fix))
        }
        #expect(output.contains(#"open "\#(Permission.screenRecording.settingsURL.absoluteString)""#))
        #expect(output.contains("Screen Recording ✗"))
    }

    @Test func doctorStopsWhenThereIsNoFile() throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/readiness.json")
        #expect(try Self.run(missing).status == 2)
        let garbage = try Self.file(Data("not json".utf8))
        #expect(try Self.run(garbage).status == 2)
    }

    private static func doctor(_ readiness: Readiness) throws -> (status: Int32, output: String) {
        try run(file(readiness.encoded()))
    }

    private static func file(_ data: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "readiness-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "readiness.json")
        try data.write(to: url)
        return url
    }

    private static func run(_ file: URL) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = [root.appending(path: "scripts/doctor.sh").path, file.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(bytes: data, encoding: .utf8) ?? "")
    }
}
