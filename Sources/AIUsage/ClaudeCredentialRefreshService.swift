import Foundation

/// The unmodified CLI owns refresh tokens, rotation locks, and Keychain writes.
struct ClaudeCredentialRefreshService {
    static func refresh(executableURL override: URL? = nil, timeout: TimeInterval = 60) async throws {
        let candidates = [
            NSHomeDirectory() + "/.local/bin/claude",
            "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
        ]
        guard let executable = override ?? candidates.first(where: FileManager.default.isExecutableFile(atPath:))
            .map({ URL(fileURLWithPath: $0) }) else {
            throw ClaudeOAuthUsageError.credentialRefreshUnavailable
        }
        let child = Process()
        child.executableURL = executable
        // /usage is a built-in local command: no model request, hooks, tools, or browser login.
        child.arguments = [
            "--safe-mode", "--setting-sources", "", "--strict-mcp-config", "--tools", "",
            "--no-session-persistence", "--output-format", "json", "-p", "/usage",
        ]
        child.currentDirectoryURL = FileManager.default.temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        for key in [
            "CLAUDECODE", "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR",
            "CLAUDE_CODE_API_KEY_FILE_DESCRIPTOR", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN",
            "ANTHROPIC_BASE_URL", "CLAUDE_CONFIG_DIR", "CLAUDE_SECURESTORAGE_CONFIG_DIR",
            "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY",
        ] { environment.removeValue(forKey: key) }
        environment["PATH"] = [
            NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
            "/usr/bin", "/bin",
        ].joined(separator: ":")
        child.environment = environment
        let output = Pipe()
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch {
            throw ClaudeOAuthUsageError.credentialRefreshUnavailable
        }
        let readTask = Task.detached { output.fileHandleForReading.readDataToEndOfFile() }
        defer { if child.isRunning { child.terminate() } }
        let deadline = Date().addingTimeInterval(timeout)
        while child.isRunning {
            try Task.checkCancellation()
            guard Date() < deadline else { throw ClaudeOAuthUsageError.credentialRefreshUnavailable }
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        let data = await readTask.value
        try validateResult(data, exitCode: child.terminationStatus)
    }

    static func validateResult(_ data: Data, exitCode: Int32) throws {
        guard let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              result["type"] as? String == "result",
              let message = result["result"] as? String else {
            throw ClaudeOAuthUsageError.credentialRefreshUnavailable
        }
        // Classify explicit authentication failures only; a CLI/network/format failure is retryable.
        let authFailure = #"(?i)^(?:(?:API )?Error: (?:401 )?)?(not logged in\b|please (?:run )?/?login\b|oauth (?:access )?token (?:has )?(?:expired|revoked)\b|invalid authentication credentials\b|invalid refresh token\b|invalid_grant\b)"#
        if message.trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: authFailure, options: .regularExpression) != nil {
            throw ClaudeOAuthUsageError.authenticationExpired
        }
        guard exitCode == 0, result["is_error"] as? Bool == false,
              result["local_command"] as? String == "usage",
              (result["num_turns"] as? NSNumber)?.intValue == 0,
              (result["total_cost_usd"] as? NSNumber)?.doubleValue == 0,
              message.range(of: #"Current (session|week[^:\n]*): \d+% used"#, options: .regularExpression) != nil else {
            throw ClaudeOAuthUsageError.credentialRefreshUnavailable
        }
    }
}
