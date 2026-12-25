import Foundation

enum ClaudeCache {
    // Keep existing installations' cached usage across the rename.
    static let directoryName = "AIUsageMenu"
    static let fileName = "claude-usage.json"

    static func fileURL(for provider: UsageProvider = .claude) -> URL {
        if let override = ProcessInfo.processInfo.environment["AI_USAGE_CLAUDE_CACHE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        precondition(provider == .claude)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(fileName)
    }

    static func read(_ provider: UsageProvider = .claude) throws -> ProviderUsage {
        precondition(provider == .claude)
        let data = try Data(contentsOf: fileURL(for: provider))
        return try JSONDecoder().decode(ProviderUsage.self, from: data)
    }

    static func write(_ usage: ProviderUsage) throws {
        let directory = fileURL(for: usage.provider).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(usage).write(to: fileURL(for: usage.provider), options: [.atomic])
    }

    static func writeSnapshot(windows: [UsageWindow]) {
        guard !windows.isEmpty else { return }
        let usage = ProviderUsage(
            provider: .claude,
            windows: windows,
            fetchedAt: Date(),
            source: UsageSource.claudeStatusLine
        )
        try? write(usage)
    }
}

enum ClaudeStatuslineBridge {
    static func run() -> Int32 {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let summary = ingest(input)
        print(summary ?? L10n.text(.statusLineNoData))
        return 0
    }

    static func ingest(_ input: Data) -> String? {
        guard
            let root = try? JSONSerialization.jsonObject(with: input) as? [String: Any]
        else {
            return nil
        }

        let model = ((root["model"] as? [String: Any])?["display_name"] as? String) ?? "Claude"
        guard let limits = root["rate_limits"] as? [String: Any] else {
            return L10n.text(.statusLineFirstResponse, ["model": model])
        }

        let windows = parseWindows(from: limits)

        guard !windows.isEmpty else {
            return L10n.text(.statusLineWaiting, ["model": model])
        }

        ClaudeCache.writeSnapshot(windows: windows)
        let summary = windows.map { "\($0.label) \(UsageFormatters.percent($0.usedPercent))" }.joined(separator: " · ")
        return "\(model) · \(summary)"
    }

    static func parseWindows(from limits: [String: Any]) -> [UsageWindow] {
        var windows: [UsageWindow] = []
        if let fiveHour = parseWindow(
            limits["five_hour"],
            id: "claude-five-hour",
            minutes: 300
        ) {
            windows.append(fiveHour)
        }
        if let sevenDay = parseWindow(
            limits["seven_day"],
            id: "claude-seven-day",
            minutes: 10_080
        ) {
            windows.append(sevenDay)
        }

        // Claude Code does not currently guarantee a Fable field in statusLine.
        // Accept both names if Anthropic exposes either one in a future release.
        let fableRaw = limits["seven_day_fable"] ?? limits["seven_day_overage_included"]
        if let fable = parseWindow(
            fableRaw,
            id: "claude-fable-seven-day",
            name: "Fable",
            minutes: 10_080
        ) {
            windows.append(fable)
        }
        return windows
    }

    private static func parseWindow(_ raw: Any?, id: String, name: String? = nil, minutes: Int) -> UsageWindow? {
        guard
            let item = raw as? [String: Any],
            let percent = (item["used_percentage"] as? NSNumber)?.doubleValue
        else { return nil }
        let timestamp = (item["resets_at"] as? NSNumber)?.doubleValue
        return UsageWindow(
            id: id,
            name: name,
            usedPercent: percent,
            durationMinutes: minutes,
            resetsAt: timestamp.map(Date.init(timeIntervalSince1970:))
        )
    }
}

enum ClaudeStatuslineProxy {
    static func run(backupPath: String?) -> Int32 {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let fallback = ClaudeStatuslineBridge.ingest(input) ?? L10n.text(.statusLineNoData)

        guard
            let backupPath,
            let data = try? Data(contentsOf: URL(fileURLWithPath: backupPath)),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let statusLine = root["statusLine"] as? [String: Any],
            let command = statusLine["command"] as? String,
            !command.isEmpty
        else {
            print(fallback)
            return 0
        }

        let process = Process()
        let inputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        process.standardInput = inputPipe
        process.standardOutput = FileHandle.standardOutput
        process.standardError = FileHandle.standardError

        do {
            try process.run()
            inputPipe.fileHandleForWriting.writeToChild(input)
            try? inputPipe.fileHandleForWriting.close()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            print(fallback)
            return 0
        }
    }
}

enum ClaudeStatuslineInstallResult: Equatable {
    case installed(backup: URL?)
    case installedAlongside(backup: URL)
    case alreadyInstalled
}

enum ClaudeStatuslineInstallError: LocalizedError {
    case invalidSettings
    case executableUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidSettings:
            return L10n.text(.claudeSettingsInvalid)
        case .executableUnavailable:
            return L10n.text(.appExecutableNotFound)
        }
    }
}

enum ClaudeStatuslineInstaller {
    enum Binding {
        case unconfigured, current, needsUpdate
    }

    static var settingsURL: URL {
        if let override = ProcessInfo.processInfo.environment["AI_USAGE_CLAUDE_SETTINGS"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    private static func reboundCommand(_ command: String, quotedExecutable: String) -> String? {
        // Rebind only our generated command, keeping the original proxy backup argument.
        let bridge = #/'/(?:[^']|'\\'')*/(?:AIUsage|LeftBar)'( --claude-statusline(?:-proxy '(?:[^']|'\\'')+')?)/#
        guard let match = command.wholeMatch(of: bridge) else { return nil }
        return quotedExecutable + match.1
    }

    static func binding(
        executableURL: URL? = Bundle.main.executableURL,
        settingsURL: URL = settingsURL
    ) -> Binding {
        guard let executableURL,
              let data = try? Data(contentsOf: settingsURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let line = root["statusLine"] as? [String: Any],
              let command = line["command"] as? String,
              let updated = reboundCommand(command, quotedExecutable: shellQuote(executableURL.path))
        else { return .unconfigured }
        return updated == command ? .current : .needsUpdate
    }

    static func install(
        executableURL: URL? = Bundle.main.executableURL,
        settingsURL overrideSettingsURL: URL? = nil
    ) throws -> ClaudeStatuslineInstallResult {
        guard let executableURL else { throw ClaudeStatuslineInstallError.executableUnavailable }
        let manager = FileManager.default
        let settings = overrideSettingsURL ?? settingsURL
        let quotedExecutable = shellQuote(executableURL.path)
        var root: [String: Any] = [:]
        var backupURL: URL?
        var existingStatusLine: [String: Any]?

        if manager.fileExists(atPath: settings.path) {
            let data = try Data(contentsOf: settings)
            guard let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ClaudeStatuslineInstallError.invalidSettings
            }
            root = decoded

            if let statusLine = root["statusLine"], !(statusLine is NSNull) {
                guard var existing = statusLine as? [String: Any],
                      let command = existing["command"] as? String else {
                    throw ClaudeStatuslineInstallError.invalidSettings
                }
                if let updated = reboundCommand(command, quotedExecutable: quotedExecutable) {
                    if updated == command { return .alreadyInstalled }
                    existing["command"] = updated
                    root["statusLine"] = existing
                } else {
                    existingStatusLine = existing
                }
            }

            let formatter = ISO8601DateFormatter()
            let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let candidate = settings.deletingLastPathComponent().appendingPathComponent("settings.backup-\(stamp)-\(UUID().uuidString).json")
            try manager.copyItem(at: settings, to: candidate)
            backupURL = candidate
        } else {
            try manager.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        }

        if var existingStatusLine, let backupURL {
            existingStatusLine["command"] = "\(quotedExecutable) --claude-statusline-proxy \(shellQuote(backupURL.path))"
            root["statusLine"] = existingStatusLine
        } else if root["statusLine"] == nil || root["statusLine"] is NSNull {
            root["statusLine"] = [
                "type": "command",
                "command": "\(quotedExecutable) --claude-statusline",
                "refreshInterval": 60,
            ]
        }

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: settings, options: [.atomic])
        if existingStatusLine != nil, let backupURL {
            return .installedAlongside(backup: backupURL)
        }
        return .installed(backup: backupURL)
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
