import Foundation

enum ClaudeLoginError: LocalizedError {
    case cliNotFound
    case failed
    case timedOut

    var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return L10n.text(.loginCLINotFound)
        case .failed:
            return L10n.text(.loginFailed)
        case .timedOut:
            return L10n.text(.loginTimedOut)
        }
    }
}

/// Let the official CLI own the browser callback and credential storage.
/// LeftBar never handles authorization codes or refresh tokens.
@MainActor
final class ClaudeLoginService {
    private var process: Process?

    static func executableURL() -> URL? {
        let candidates = [
            NSHomeDirectory() + "/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
        ]
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:))
            .map { URL(fileURLWithPath: $0) }
    }

    func signIn(executableURL override: URL? = nil, timeout: TimeInterval = 300) async throws {
        guard process == nil else { return }
        guard let executable = override ?? Self.executableURL() else {
            throw ClaudeLoginError.cliNotFound
        }
        let child = Process()
        child.executableURL = executable
        child.arguments = ["auth", "login", "--claudeai"]
        child.currentDirectoryURL = FileManager.default.temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = [
            NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
            "/usr/bin", "/bin", environment["PATH"] ?? "",
        ].joined(separator: ":")
        environment.removeValue(forKey: "CLAUDECODE")
        child.environment = environment
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        process = child
        defer {
            if child.isRunning { child.terminate() }
            process = nil
        }
        let deadline = Date().addingTimeInterval(timeout)
        while child.isRunning {
            try Task.checkCancellation()
            guard Date() < deadline else { throw ClaudeLoginError.timedOut }
            try await Task.sleep(for: .milliseconds(200))
        }
        try Task.checkCancellation()
        guard child.terminationReason == .exit, child.terminationStatus == 0 else {
            throw ClaudeLoginError.failed
        }
    }

    func cancel() {
        if let process, process.isRunning { process.terminate() }
    }
}
