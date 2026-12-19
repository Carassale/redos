import Foundation
import Testing

/// scripts/checksums.sh writes SHA256SUMS at release time; docs/install.sh checks downloads against it on users'
/// Macs with the same `verify_checksum` function. A wrong or missing hash must never pass.
@Suite struct ChecksumTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test func writtenSumsVerifyTheirFiles() throws {
        let dir = try Self.folder(["RedOS-1.0.zip": "zip bytes", "RedOS-1.0.dmg": "dmg bytes"])
        #expect(try Self.run("scripts/checksums.sh", "write", dir.path, "RedOS-1.0.zip", "RedOS-1.0.dmg") == 0)
        let sums = try String(contentsOf: dir.appending(path: "SHA256SUMS"), encoding: .utf8)
        #expect(sums.split(separator: "\n").count == 2)
        #expect(sums.contains("  RedOS-1.0.zip"))
        #expect(try Self.verify(dir, "RedOS-1.0.zip") == 0)
        #expect(try Self.verify(dir, "RedOS-1.0.dmg") == 0)
    }

    @Test func aChangedFileIsRejected() throws {
        let dir = try Self.folder(["RedOS-1.0.zip": "zip bytes"])
        #expect(try Self.run("scripts/checksums.sh", "write", dir.path, "RedOS-1.0.zip") == 0)
        try Data("tampered".utf8).write(to: dir.appending(path: "RedOS-1.0.zip"))
        #expect(try Self.verify(dir, "RedOS-1.0.zip") != 0)
    }

    @Test func aFileMissingFromTheSumsIsRejected() throws {
        let dir = try Self.folder(["RedOS-1.0.zip": "zip bytes", "other.zip": "x"])
        #expect(try Self.run("scripts/checksums.sh", "write", dir.path, "other.zip") == 0)
        #expect(try Self.verify(dir, "RedOS-1.0.zip") != 0)
    }

    @Test func malformedOrForeignLinesAreRejected() throws {
        let dir = try Self.folder(["RedOS-1.0.zip": "zip bytes"])
        let sums = dir.appending(path: "SHA256SUMS")
        try Data("not-a-hash  RedOS-1.0.zip\n".utf8).write(to: sums)
        #expect(try Self.verify(dir, "RedOS-1.0.zip") != 0)
        // A line for a longer name that only ends with the file's name does not count.
        let hash = try Self.sha256(dir.appending(path: "RedOS-1.0.zip"))
        try Data("\(hash)  evil-RedOS-1.0.zip\n".utf8).write(to: sums)
        #expect(try Self.verify(dir, "RedOS-1.0.zip") != 0)
    }

    @Test func binaryModeLinesAndUppercaseHashesAreAccepted() throws {
        let dir = try Self.folder(["RedOS-1.0.zip": "zip bytes"])
        let hash = try Self.sha256(dir.appending(path: "RedOS-1.0.zip")).uppercased()
        try Data("\(hash) *RedOS-1.0.zip\n".utf8).write(to: dir.appending(path: "SHA256SUMS"))
        #expect(try Self.verify(dir, "RedOS-1.0.zip") == 0)
    }

    @Test func theCaskGetsTheNewVersionAndHash() throws {
        let dir = try Self.folder([:])
        let cask = dir.appending(path: "redos.rb")
        try FileManager.default.copyItem(at: Self.root.appending(path: "packaging/homebrew/Casks/redos.rb"), to: cask)
        let sha = String(repeating: "ab", count: 32)
        #expect(try Self.run("scripts/update-cask.sh", "1.2.3", sha, cask.path) == 0)
        let text = try String(contentsOf: cask, encoding: .utf8)
        #expect(text.contains("  version \"1.2.3\"\n"))
        #expect(text.contains("  sha256 \"\(sha)\"\n"))
        #expect(try Self.run("scripts/update-cask.sh", "1.2.4", "not-a-hash", cask.path) != 0)
    }

    // MARK: - Helpers

    private static func folder(_ files: [String: String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "redos-sums-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, content) in files { try Data(content.utf8).write(to: dir.appending(path: name)) }
        return dir
    }

    private static func verify(_ dir: URL, _ name: String) throws -> Int32 {
        let sums = dir.appending(path: "SHA256SUMS").path
        return try run("scripts/checksums.sh", "verify", dir.appending(path: name).path, sums)
    }

    private static func sha256(_ file: URL) throws -> String {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/shasum")
        process.arguments = ["-a", "256", file.path]
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(bytes: output, encoding: .utf8) ?? "").split(separator: " ").first.map(String.init) ?? ""
    }

    @discardableResult
    private static func run(_ script: String, _ arguments: String...) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = [root.appending(path: script).path] + arguments
        process.currentDirectoryURL = root
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
