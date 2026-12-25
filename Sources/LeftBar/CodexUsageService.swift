import Foundation

enum CodexUsageError: LocalizedError {
    case executableNotFound
    case launchFailed(String)
    case invalidResponse
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .executableNotFound:
            return L10n.text(.codexNotFound)
        case .launchFailed(let message):
            return L10n.text(.codexLaunchFailed, ["error": message])
        case .invalidResponse:
            return L10n.text(.codexInvalidResponse)
        case .serverError(let message):
            return L10n.text(.codexServerError, ["error": message])
        }
    }
}

struct CodexUsageService: Sendable {
    private let executableOverride: String?

    init(executableOverride: String? = nil) {
        self.executableOverride = executableOverride
    }

    func fetch() async throws -> ProviderUsage {
        let executableOverride = executableOverride
        return try await Task.detached(priority: .utility) {
            try Self.fetchSynchronously(executableOverride: executableOverride)
        }.value
    }

    static func fetchSynchronously(executableOverride: String? = nil) throws -> ProviderUsage {
        let executable = try resolveExecutable(override: executableOverride)
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()

        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["app-server"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        do {
            try process.run()
        } catch {
            throw CodexUsageError.launchFailed(error.localizedDescription)
        }

        let processBox = ProcessBox(process)
        let timeout = DispatchWorkItem {
            if processBox.process.isRunning {
                processBox.process.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 12, execute: timeout)

        defer {
            timeout.cancel()
            input.fileHandleForWriting.closeFile()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }

        writeLine(
            "{\"method\":\"initialize\",\"id\":0,\"params\":{\"clientInfo\":{\"name\":\"leftbar\",\"title\":\"LeftBar\",\"version\":\"0.2.10\"}}}",
            to: input.fileHandleForWriting
        )

        var initialized = false
        while let line = readLine(from: output.fileHandleForReading) {
            guard
                let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                let identifier = (object["id"] as? NSNumber)?.intValue
            else { continue }

            if identifier == 0, !initialized {
                initialized = true
                writeLine("{\"method\":\"initialized\",\"params\":{}}", to: input.fileHandleForWriting)
                writeLine("{\"method\":\"account/rateLimits/read\",\"id\":1}", to: input.fileHandleForWriting)
            } else if identifier == 1 {
                return try parseResponse(line + Data("\n".utf8), fetchedAt: Date())
            }
        }

        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        let message = String(data: errorData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let message, !message.isEmpty {
            throw CodexUsageError.serverError(message)
        }
        throw CodexUsageError.invalidResponse
    }

    static func parseResponse(_ data: Data, fetchedAt: Date) throws -> ProviderUsage {
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        var response: [String: Any]?

        for line in lines {
            guard
                let lineData = String(line).data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                (object["id"] as? NSNumber)?.intValue == 1
            else { continue }
            response = object
            break
        }

        guard let response else { throw CodexUsageError.invalidResponse }
        if let error = response["error"] as? [String: Any] {
            throw CodexUsageError.serverError(error["message"] as? String ?? L10n.text(.unknownError))
        }
        guard let result = response["result"] as? [String: Any] else {
            throw CodexUsageError.invalidResponse
        }

        var windows: [UsageWindow] = []
        if let buckets = result["rateLimitsByLimitId"] as? [String: Any] {
            let sortedKeys = buckets.keys.sorted { lhs, rhs in
                if lhs == "codex" { return true }
                if rhs == "codex" { return false }
                return lhs < rhs
            }
            for key in sortedKeys {
                guard let bucket = buckets[key] as? [String: Any] else { continue }
                let bucketName = (bucket["limitName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let displayName = bucketName?.isEmpty == false ? bucketName! : "Codex"
                windows.append(contentsOf: parseWindows(bucket, bucketID: key, displayName: displayName))
            }
        } else if let bucket = result["rateLimits"] as? [String: Any] {
            windows = parseWindows(bucket, bucketID: "codex", displayName: "Codex")
        }

        guard !windows.isEmpty else { throw CodexUsageError.invalidResponse }
        return ProviderUsage(provider: .codex, windows: windows, fetchedAt: fetchedAt, source: UsageSource.codex)
    }

    private static func parseWindows(
        _ bucket: [String: Any],
        bucketID: String,
        displayName: String
    ) -> [UsageWindow] {
        [("primary", bucket["primary"]), ("secondary", bucket["secondary"])].compactMap { role, raw in
            guard
                let item = raw as? [String: Any],
                let percent = (item["usedPercent"] as? NSNumber)?.doubleValue
            else { return nil }

            let minutes = (item["windowDurationMins"] as? NSNumber)?.intValue
            let timestamp = (item["resetsAt"] as? NSNumber)?.doubleValue
            return UsageWindow(
                id: "\(bucketID)-\(role)",
                name: displayName == "Codex" ? nil : displayName,
                usedPercent: percent,
                durationMinutes: minutes,
                resetsAt: timestamp.map(Date.init(timeIntervalSince1970:))
            )
        }
    }

    private static func resolveExecutable(override: String?) throws -> String {
        let manager = FileManager.default
        let candidates = [
            override,
            ProcessInfo.processInfo.environment["CODEX_USAGE_BIN"],
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(NSHomeDirectory())/.local/bin/codex",
        ].compactMap { $0 }

        if let match = candidates.first(where: { manager.isExecutableFile(atPath: $0) }) {
            return match
        }
        throw CodexUsageError.executableNotFound
    }

    private static func writeLine(_ text: String, to handle: FileHandle) {
        handle.writeToChild(Data((text + "\n").utf8))
    }

    private static func readLine(from handle: FileHandle) -> Data? {
        var line = Data()
        while true {
            guard let byte = try? handle.read(upToCount: 1), !byte.isEmpty else {
                return line.isEmpty ? nil : line
            }
            if byte[byte.startIndex] == 0x0A {
                return line
            }
            line.append(byte)
        }
    }
}

private final class ProcessBox: @unchecked Sendable {
    let process: Process

    init(_ process: Process) {
        self.process = process
    }
}

extension FileHandle {
    /// A child process may exit before reading its input. A plain write would then end LeftBar,
    /// through SIGPIPE or an uncatchable exception. Callers detect the failure from the child's output.
    func writeToChild(_ data: Data) {
        _ = fcntl(fileDescriptor, F_SETNOSIGPIPE, 1)
        try? write(contentsOf: data)
    }
}
