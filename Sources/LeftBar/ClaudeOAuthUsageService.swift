import Foundation

enum ClaudeOAuthUsageError: LocalizedError, Equatable {
    case credentialsNotFound
    case credentialsDenied
    case invalidCredentials
    case authenticationExpired
    case accessTokenExpired
    case credentialRefreshUnavailable
    case invalidResponse
    case rateLimited(Date)
    case serverError(Int, String?)

    var errorDescription: String? {
        switch self {
        case .credentialsNotFound:
            return L10n.text(.claudeCredentialsNotFound)
        case .credentialsDenied:
            return L10n.text(.claudeCredentialsDenied)
        case .invalidCredentials:
            return L10n.text(.claudeCredentialsInvalid)
        case .authenticationExpired:
            return L10n.text(.claudeAuthExpired)
        case .accessTokenExpired, .credentialRefreshUnavailable:
            return L10n.text(.claudeRenewalPending)
        case .invalidResponse:
            return L10n.text(.claudeInvalidResponse)
        case .rateLimited(let retryAt):
            let time = DateFormatter.localizedString(from: retryAt, dateStyle: .none, timeStyle: .short)
            return L10n.text(.claudeRateLimited, ["time": time])
        case .serverError(let status, let detail):
            guard let detail else { return L10n.text(.claudeServerError, ["status": "\(status)"]) }
            return L10n.text(.claudeServerErrorDetail, ["status": "\(status)", "detail": detail])
        }
    }

    var requiresLogin: Bool {
        switch self {
        case .credentialsNotFound, .authenticationExpired:
            return true
        default:
            return false
        }
    }
}

struct ClaudeOAuthUsageService: Sendable {
    private static let credentialsService = "Claude Code-credentials"
    private static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage?at_wall=1&skip_spend=1")!
    private static let retryAfterKey = "claudeOAuthRetryAfter"
    private static let minimumFetchInterval: TimeInterval = 30 * 60

    var session: URLSession = .shared
    var defaultsSuiteName: String?
    var readToken: @Sendable () throws -> String = { try ClaudeOAuthUsageService.readAccessToken() }
    var readCache: @Sendable () throws -> ProviderUsage = { try ClaudeCache.read() }
    var refreshCredentials: @Sendable () async throws -> Void = { try await ClaudeCredentialRefreshService.refresh() }

    private var defaults: UserDefaults {
        defaultsSuiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    func fetch(forceRefresh: Bool = false) async throws -> ProviderUsage {
        let now = Date()
        if let retryAt = defaults.object(forKey: Self.retryAfterKey) as? Date,
           retryAt > now {
            throw ClaudeOAuthUsageError.rateLimited(retryAt)
        }
        if !forceRefresh, let cached = try? readCache(),
           UsageSource.isClaudeLive(cached.source),
           now.timeIntervalSince(cached.fetchedAt) < Self.minimumFetchInterval {
            return cached
        }

        let token: String
        var didRefresh = false
        do { token = try await currentToken() } catch ClaudeOAuthUsageError.accessTokenExpired {
            token = try await renewedToken()
            didRefresh = true
        }
        return try await fetchLive(token: token, didRefresh: didRefresh)
    }

    private func currentToken() async throws -> String {
        let reader = readToken
        return try await Task.detached(priority: .utility) { try reader() }.value
    }

    private func renewedToken() async throws -> String {
        do { try await refreshCredentials() } catch {
            if error is CancellationError { throw error }
            if (error as? ClaudeOAuthUsageError)?.requiresLogin == true { throw error }
            // The CLI clears dead credentials after an explicit invalid_grant response.
            do { _ = try await currentToken() } catch let credentialError as ClaudeOAuthUsageError {
                if credentialError.requiresLogin { throw credentialError }
            } catch {}
            throw ClaudeOAuthUsageError.credentialRefreshUnavailable
        }
        do { return try await currentToken() } catch ClaudeOAuthUsageError.accessTokenExpired {
            throw ClaudeOAuthUsageError.credentialRefreshUnavailable
        }
    }

    private func fetchLive(token: String, didRefresh: Bool) async throws -> ProviderUsage {

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("LeftBar/0.2.10", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClaudeOAuthUsageError.invalidResponse
        }
        if http.statusCode == 401 {
            guard !didRefresh else { throw ClaudeOAuthUsageError.credentialRefreshUnavailable }
            let token = try await renewedToken()
            return try await fetchLive(token: token, didRefresh: true)
        }
        if http.statusCode == 429 {
            let retryAt = Self.retryDate(from: http) ?? Date().addingTimeInterval(60 * 60)
            defaults.set(retryAt, forKey: Self.retryAfterKey)
            throw ClaudeOAuthUsageError.rateLimited(retryAt)
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = Self.errorDetail(from: data, response: http)
            throw ClaudeOAuthUsageError.serverError(http.statusCode, detail)
        }
        defaults.removeObject(forKey: Self.retryAfterKey)
        return try Self.parseResponse(data, fetchedAt: Date())
    }

    static func parseResponse(_ data: Data, fetchedAt: Date) throws -> ProviderUsage {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClaudeOAuthUsageError.invalidResponse
        }

        let rateLimits = root["rate_limits"] as? [String: Any]
        var windows: [UsageWindow] = []
        if let window = parseWindow(
            root["five_hour"],
            fallback: rateLimits?["five_hour"],
            id: "claude-five-hour",
            minutes: 300
        ) {
            windows.append(window)
        }
        if let window = parseWindow(
            root["seven_day"],
            fallback: rateLimits?["seven_day"],
            id: "claude-seven-day",
            minutes: 10_080
        ) {
            windows.append(window)
        }

        let namedWeeklyWindows: [(String, String, String)] = [
            ("seven_day_fable", "claude-fable-seven-day", "Fable"),
            ("seven_day_opus", "claude-opus-seven-day", "Opus"),
            ("seven_day_sonnet", "claude-sonnet-seven-day", "Sonnet"),
        ]
        for (key, id, name) in namedWeeklyWindows {
            if let window = parseWindow(
                root[key],
                fallback: nil,
                id: id,
                name: name,
                minutes: 10_080
            ) {
                windows.append(window)
            }
        }

        guard !windows.isEmpty else {
            throw ClaudeOAuthUsageError.invalidResponse
        }
        return ProviderUsage(
            provider: .claude,
            windows: windows,
            fetchedAt: fetchedAt,
            source: UsageSource.claudeLive
        )
    }

    private static func readAccessToken() throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", credentialsService, "-w"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw ClaudeOAuthUsageError.credentialsDenied
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            if process.terminationStatus == 44 {
                throw ClaudeOAuthUsageError.credentialsNotFound
            }
            throw ClaudeOAuthUsageError.credentialsDenied
        }
        return try parseCredentials(data)
    }

    static func parseCredentials(_ data: Data, now: Date = Date()) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any] else {
            throw ClaudeOAuthUsageError.invalidCredentials
        }
        // Claude Code 2.1.289 stores this marker after the server rejects a refresh grant.
        if oauth["refreshToken"] as? String == "", oauth["accessToken"] as? String == "",
           (oauth["expiresAt"] as? NSNumber)?.doubleValue == 0 {
            throw ClaudeOAuthUsageError.authenticationExpired
        }
        guard let token = oauth["accessToken"] as? String, !token.isEmpty else {
            throw ClaudeOAuthUsageError.invalidCredentials
        }
        if let expiresAt = oauth["expiresAt"] as? NSNumber,
           expiresAt.doubleValue <= now.timeIntervalSince1970 * 1000 {
            guard let refreshToken = oauth["refreshToken"] as? String, !refreshToken.isEmpty else {
                throw ClaudeOAuthUsageError.authenticationExpired
            }
            throw ClaudeOAuthUsageError.accessTokenExpired
        }
        return token
    }

    private static func errorDetail(from data: Data, response: HTTPURLResponse) -> String? {
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let error = root?["error"] as? [String: Any]
        let message = (error?["message"] as? String) ?? (root?["message"] as? String)
        let retryAfter = response.value(forHTTPHeaderField: "Retry-After")
        return [message, retryAfter.map { "Retry-After \($0)" }]
            .compactMap { $0 }
            .joined(separator: "; ")
            .nilIfEmpty
    }

    private static func retryDate(from response: HTTPURLResponse) -> Date? {
        guard
            let value = response.value(forHTTPHeaderField: "Retry-After"),
            let seconds = TimeInterval(value)
        else { return nil }
        return Date().addingTimeInterval(max(0, seconds))
    }

    private static func parseWindow(
        _ raw: Any?,
        fallback: Any?,
        id: String,
        name: String? = nil,
        minutes: Int
    ) -> UsageWindow? {
        guard let item = (raw as? [String: Any]) ?? (fallback as? [String: Any]) else {
            return nil
        }
        let percent = number(item["utilization"])
            ?? number(item["used_percentage"])
            ?? number(item["usedPercent"])
        guard let percent else { return nil }
        return UsageWindow(
            id: id,
            name: name,
            usedPercent: percent,
            durationMinutes: minutes,
            resetsAt: parseDate(item["resets_at"] ?? item["resetsAt"])
        )
    }

    private static func number(_ raw: Any?) -> Double? {
        if let value = raw as? NSNumber { return value.doubleValue }
        if let value = raw as? String { return Double(value) }
        return nil
    }

    private static func parseDate(_ raw: Any?) -> Date? {
        if let value = raw as? NSNumber {
            return Date(timeIntervalSince1970: value.doubleValue)
        }
        guard let value = raw as? String else { return nil }
        if let timestamp = Double(value) {
            return Date(timeIntervalSince1970: timestamp)
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
