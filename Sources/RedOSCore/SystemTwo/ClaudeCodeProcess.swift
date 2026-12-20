import Foundation

/// Runs `claude -p` once: writes the request to its stdin and turns its stdout lines into reply text.
enum ClaudeCodeProcess {
    /// Process is not Sendable; it is only touched to terminate it (timeout, cancelled stream).
    private final class Box: @unchecked Sendable {
        let process = Process()
        private let lock = NSLock()
        private var expired = false

        var timedOut: Bool {
            get { lock.withLock { expired } }
            set { lock.withLock { expired = newValue } }
        }

        func stop() {
            guard process.isRunning else { return }
            process.terminate()
            let pid = process.processIdentifier
            // A process that ignores SIGTERM is killed after 2 s.
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [process] in
                if process.isRunning { kill(pid, SIGKILL) }
            }
        }
    }

    private struct Call: Sendable {
        let executable: URL
        let arguments: [String]
        let input: Data
        let timeout: Duration
    }

    static func stream(
        executable: URL, arguments: [String], input: Data, timeout: Duration
    ) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let box = Box()
            let call = Call(executable: executable, arguments: arguments, input: input, timeout: timeout)
            let task = Task {
                do {
                    try await run(box, call) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                box.stop()
            }
        }
    }

    /// The environment of a GUI app, without credentials that would bill API usage instead of the subscription.
    static func environment(executable: URL) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"] {
            environment[key] = nil
        }
        environment["PATH"] = ([executable.deletingLastPathComponent().path] + [
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
        ]).joined(separator: ":")
        return environment
    }

    /// Starts the process and hands it the request; returns its stdout and stderr.
    private static func launch(_ box: Box, _ call: Call) throws -> (output: FileHandle, errors: FileHandle) {
        let process = box.process
        process.executableURL = call.executable
        process.arguments = call.arguments
        // An empty working directory: no project instructions or files are in reach.
        let directory = FileManager.default.temporaryDirectory.appending(path: "redos-claude")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        process.currentDirectoryURL = directory
        process.environment = environment(executable: call.executable)
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        do {
            try process.run()
        } catch {
            throw ProviderError.commandFailed(error.localizedDescription)
        }
        // Writing blocks once the pipe is full (images), so it happens off the Swift concurrency threads.
        let writer = stdin.fileHandleForWriting
        let input = call.input
        DispatchQueue.global().async {
            try? writer.write(contentsOf: input)
            try? writer.close()
        }
        return (stdout.fileHandleForReading, stderr.fileHandleForReading)
    }

    private static func run(_ box: Box, _ call: Call, onText: @escaping @Sendable (String) -> Void) async throws {
        let (output, errorHandle) = try launch(box, call)
        let timeout = call.timeout
        let errors = Task.detached { errorHandle.readDataToEndOfFile() }
        let watchdog = DispatchWorkItem {
            box.timedOut = true
            box.stop()
        }
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: watchdog)
        defer { watchdog.cancel() }

        var failure: String?
        var finished = false
        for try await line in output.bytes.lines {
            switch ClaudeCodeClient.event(line) {
            case .text(let text): onText(text)
            case .finished: finished = true
            case .failed(let detail): failure = detail
            case nil: break
            }
        }
        let errorData = await errors.value
        if box.timedOut { throw ProviderError.commandFailed(String(localized: "The command timed out.")) }
        if let failure { throw ProviderError.commandFailed(failure) }
        if !finished {
            let detail = String(bytes: errorData.prefix(300), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ProviderError.commandFailed(detail.isEmpty ? "claude ended without a reply" : detail)
        }
    }
}
