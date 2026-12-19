import Foundation
import Testing

/// docs/install.sh builds RedOS from source by default: which tag it builds, which tools it accepts and how it
/// signs. The functions run from the real script, sourced without installing anything.
@Suite struct SourceInstallTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test func versionsCompareByNumberNotByText() throws {
        #expect(try Self.succeeds("version_at_least 0.27.0 0.27.0"))
        #expect(try Self.succeeds("version_at_least 0.100.0 0.27.0"))
        #expect(try Self.succeeds("version_at_least 26.5 26"))
        #expect(try !Self.succeeds("version_at_least 0.26.0 0.27.0"))
        #expect(try !Self.succeeds("version_at_least 15.4 26"))
    }

    @Test func theSwiftVersionIsReadFromSwiftVersionOutput() throws {
        let output = "swift-driver version: 1.127.14 Apple Swift version 6.2.1 (swiftlang-6.2.1.4.8)\\nTarget: arm64"
        #expect(try Self.output("swift_version_of \"$(printf '\(output)')\"") == "6.2.1")
        #expect(try Self.output("swift_version_of 'no swift here'") == "")
    }

    @Test func theLatestReleaseIsBuiltOnlyFromTheFirstSourceRelease() throws {
        #expect(try Self.sourceRef(release: #"{"tag_name":"v0.27.0"}"#) == "v0.27.0")
        #expect(try Self.sourceRef(release: #"{"tag_name":"v1.2.0"}"#) == "v1.2.0")
        // Older releases do not build any more (their dependencies are gone): main instead.
        #expect(try Self.sourceRef(release: #"{"tag_name":"v0.26.0"}"#) == "main")
        #expect(try Self.sourceRef(release: "{}") == "main")
        #expect(try Self.sourceRef(release: #"{"tag_name":"v0.27.0"}"#, ref: "my-branch") == "my-branch")
    }

    @Test func itSignsWithTheLocalCertificateWhenThereIsOneOtherwiseAdHoc() throws {
        let identities = #"  1) 3F2A… "RedOS Development"\n     1 valid identities found"#
        #expect(try Self.output("signing_identity \"$(printf '\(identities)')\"") == "RedOS Development")
        #expect(try Self.output("signing_identity '     0 valid identities found'") == "-")
        #expect(try Self.output("REDOS_SIGN_ID='Someone Else' signing_identity ''") == "Someone Else")
    }

    @Test func theNewestSDKInTheToolsIsChosen() throws {
        let developer = FileManager.default.temporaryDirectory.appending(path: "sdks-\(UUID().uuidString)")
        for sdk in ["MacOSX15.4.sdk", "MacOSX26.1.sdk", "MacOSX26.sdk", "MacOSX.sdk"] {
            try FileManager.default.createDirectory(
                at: developer.appending(path: "SDKs/\(sdk)"), withIntermediateDirectories: true
            )
        }
        #expect(try Self.output("newest_sdk '\(developer.path)'") == "26.1")
    }

    @Test func placingTheAppKeepsTheOldCopyUntilTheNewOneIsIn() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "place-\(UUID().uuidString)")
        let work = base.appending(path: "work")
        let destination = base.appending(path: "Applications")
        for folder in [work.appending(path: "new/RedOS.app"), destination.appending(path: "RedOS.app")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("new".utf8).write(to: work.appending(path: "new/RedOS.app/marker"))
        let script = "REDOS_DESTINATION='\(destination.path)' REDOS_NO_OPEN=1 "
            + "place_app '\(work.path)/new/RedOS.app' 1.0 '\(work.path)'"
        #expect(try Self.output(script).contains("installed in \(destination.path)"))
        let marker = try String(contentsOf: destination.appending(path: "RedOS.app/marker"), encoding: .utf8)
        #expect(marker == "new")
        #expect(FileManager.default.fileExists(atPath: work.appending(path: "RedOS-previous.app").path))
    }

    // MARK: - Running the script's functions

    private static func sourceRef(release: String, ref: String? = nil) throws -> String {
        let json = FileManager.default.temporaryDirectory.appending(path: "release-\(UUID().uuidString).json")
        try Data(release.utf8).write(to: json)
        return try output((ref.map { "REDOS_REF='\($0)' " } ?? "REDOS_REF= ") + "source_ref '\(json.path)'")
    }

    private static func succeeds(_ command: String) throws -> Bool {
        try run(command).status == 0
    }

    private static func output(_ command: String) throws -> String {
        try run(command).output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func run(_ command: String) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/bash")
        let script = root.appending(path: "docs/install.sh").path
        process.arguments = ["-c", "REDOS_INSTALL_LIBRARY=1 source '\(script)'; \(command)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(bytes: data, encoding: .utf8) ?? "")
    }
}
