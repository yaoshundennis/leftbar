import Foundation
import Dispatch

enum SelfTests {
    static func runAll() -> Never {
        Task { @MainActor in
            guard run() == 0 else { Foundation.exit(1) }
            do {
                try await testClaudeLoginProcess()
                try await testClaudeAuthenticationRecovery()
                try await testClaudeAutomaticRenewal()
                try await testClaudeRefreshProcess()
                try testClaudeRefreshResults()
                try testClaudeLoginErrors()
                try await testExpiredCredentialHidesCachedUsage()
                try await testTemporaryRefreshFailureDoesNotRequestLogin()
                print("CLAUDE LOGIN TEST PASS")
                Foundation.exit(0)
            } catch {
                FileHandle.standardError.write(Data("CLAUDE LOGIN TEST FAIL: \(error)\n".utf8))
                Foundation.exit(1)
            }
        }
        dispatchMain()
    }

    @MainActor
    private static func testExpiredCredentialHidesCachedUsage() async throws {
        let suite = "leftbar-view-test-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let service = ClaudeOAuthUsageService(defaultsSuiteName: suite, readToken: {
            throw ClaudeOAuthUsageError.authenticationExpired
        }, readCache: {
            throw ClaudeOAuthUsageError.invalidResponse
        })
        let model = UsageViewModel(
            codexService: CodexUsageService(executableOverride: "/usr/bin/false"),
            claudeOAuthService: service, claudeOAuthEnabledOverride: true
        )
        let stale = ProviderUsage(provider: .claude, windows: [
            UsageWindow(id: "claude-seven-day", usedPercent: 92, durationMinutes: 10_080, resetsAt: nil)
        ], fetchedAt: .distantPast, source: "test cache")
        model.claudeState = .loaded(stale)
        model.refresh()
        let deadline = Date().addingTimeInterval(3)
        while model.isRefreshing, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        try expect(!model.isRefreshing, "refresh did not finish")
        try expect(model.claudeRequiresLogin, "expired credential left old percentages on screen")
        try expect(model.menuSegments[0].percent == nil, "menu bar still presents old Claude usage")
        try expect(model.setupMessage == nil, "login error was duplicated below the card")
        model.refresh()
        try expect(model.claudeRequiresLogin, "timer refresh temporarily restored stale usage")
        while model.isRefreshing, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
    }

    private static func testClaudeLoginErrors() throws {
        try expect(ClaudeOAuthUsageError.authenticationExpired.requiresLogin, "expired credential must offer login")
        try expect(ClaudeOAuthUsageError.credentialsNotFound.requiresLogin, "missing credential must offer login")
        try expect(!ClaudeOAuthUsageError.credentialsDenied.requiresLogin, "Keychain denial is not expired login")
        try expect(!ClaudeOAuthUsageError.serverError(403, nil).requiresLogin, "403 must not claim expiry")
        try expect(!ClaudeOAuthUsageError.rateLimited(Date()).requiresLogin, "rate limit must not request login")
        try expect(!ClaudeOAuthUsageError.accessTokenExpired.requiresLogin, "short-lived expiry must renew first")
        try expect(!ClaudeOAuthUsageError.credentialRefreshUnavailable.requiresLogin, "temporary refresh failure must not request login")
        try expect(!ClaudeOAuthUsageError.invalidCredentials.requiresLogin, "malformed storage must not claim revoked auth")
    }

    @MainActor
    private static func testTemporaryRefreshFailureDoesNotRequestLogin() async throws {
        let suite = "leftbar-temporary-refresh-test-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let cached = ProviderUsage(provider: .claude, windows: [
            UsageWindow(id: "claude-seven-day", usedPercent: 92, durationMinutes: 10_080, resetsAt: nil)
        ], fetchedAt: Date(), source: UsageSource.claudeLive)
        let service = ClaudeOAuthUsageService(
            defaultsSuiteName: suite,
            readToken: { throw ClaudeOAuthUsageError.accessTokenExpired },
            readCache: { cached },
            refreshCredentials: { throw URLError(.notConnectedToInternet) }
        )
        let model = UsageViewModel(
            codexService: CodexUsageService(executableOverride: "/usr/bin/false"),
            claudeOAuthService: service, claudeOAuthEnabledOverride: true
        )
        model.claudeState = .authenticationRequired("previous authentication error")
        model.refresh(forceClaudeRefresh: true)
        let deadline = Date().addingTimeInterval(3)
        while model.isRefreshing, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        try expect(!model.isRefreshing, "temporary refresh did not finish")
        try expect(!model.claudeRequiresLogin, "offline renewal left a false login button")
        try expect(model.menuSegments[0].percent == nil, "offline renewal restored stale percentages")
        if case .unavailable = model.claudeState {} else {
            try expect(false, "offline renewal must be unavailable, not authenticationRequired")
        }
        model.refresh()
        try expect(model.menuSegments[0].percent == nil, "automatic retry briefly restored stale percentages")
        while model.isRefreshing, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        try expect(!model.claudeRequiresLogin, "automatic retry falsely requested login")
        try expect(model.menuSegments[0].percent == nil, "automatic retry accepted cache without validating credentials")
    }

    private static func testClaudeAuthenticationRecovery() async throws {
        let suite = "leftbar-self-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ClaudeTestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let cached = ProviderUsage(provider: .claude, windows: [
            UsageWindow(id: "claude-seven-day", usedPercent: 92, durationMinutes: 10_080, resetsAt: nil)
        ], fetchedAt: Date(), source: UsageSource.claudeLive)
        let service = ClaudeOAuthUsageService(
            session: session, defaultsSuiteName: suite,
            readToken: { "test-token" }, readCache: { cached },
            refreshCredentials: { throw ClaudeOAuthUsageError.authenticationExpired }
        )
        ClaudeTestURLProtocol.statusCode = 401
        let previous = try await service.fetch()
        try expect(previous == cached, "normal fetch must honor 30-minute cache")
        do {
            _ = try await service.fetch(forceRefresh: true)
            throw NSError(domain: "SelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "401 was accepted"])
        } catch ClaudeOAuthUsageError.authenticationExpired {}
        ClaudeTestURLProtocol.statusCode = 403
        do {
            _ = try await service.fetch(forceRefresh: true)
            throw NSError(domain: "SelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "403 was accepted"])
        } catch ClaudeOAuthUsageError.serverError(403, _) {}
        ClaudeTestURLProtocol.statusCode = 200
        let fresh = try await service.fetch(forceRefresh: true)
        try expect(fresh.windows.first?.usedPercent == 12, "post-login fetch returned old cache")
        defaults.set(Date().addingTimeInterval(600), forKey: "claudeOAuthRetryAfter")
        do {
            _ = try await service.fetch(forceRefresh: true)
            throw NSError(domain: "SelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "post-login refresh bypassed server backoff"])
        } catch ClaudeOAuthUsageError.rateLimited {}
    }

    @MainActor
    private static func testClaudeLoginProcess() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("leftbar-login-test-\(UUID().uuidString)")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("claude")
        func script(_ content: String) throws {
            try Data(("#!/bin/sh\n" + content).utf8).write(to: executable)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        }
        let service = ClaudeLoginService()
        // The fake CLI checks that this is subscription login, never API billing.
        try script("[ \"$#\" = 3 ] && [ \"$1\" = auth ] && [ \"$2\" = login ] && [ \"$3\" = --claudeai ]\n")
        try await service.signIn(executableURL: executable, timeout: 2)
        try script("exit 1\n")
        do {
            try await service.signIn(executableURL: executable, timeout: 2)
            throw NSError(domain: "SelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "failed login was accepted"])
        } catch ClaudeLoginError.failed {}
        try script("exec /bin/sleep 10\n")
        do {
            try await service.signIn(executableURL: executable, timeout: 0.1)
            throw NSError(domain: "SelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "login did not time out"])
        } catch ClaudeLoginError.timedOut {}
        let task = Task { try await service.signIn(executableURL: executable, timeout: 2) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        service.cancel()
        do {
            try await task.value
            throw NSError(domain: "SelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "cancelled login was accepted"])
        } catch is CancellationError {}
        // A cancelled/timed-out attempt must not leave a lock blocking the next login.
        try script("exit 0\n")
        try await service.signIn(executableURL: executable, timeout: 2)
    }

    private static func testClaudeAutomaticRenewal() async throws {
        let suite = "leftbar-renewal-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            ClaudeTestURLProtocol.responses = []
            ClaudeTestURLProtocol.authorizationHeaders = []
            ClaudeTestURLProtocol.responseHeaders = [:]
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ClaudeTestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let probe = ClaudeRenewalProbe()
        let service = ClaudeOAuthUsageService(
            session: session, defaultsSuiteName: suite,
            readToken: { try probe.read() },
            readCache: { throw ClaudeOAuthUsageError.invalidResponse },
            refreshCredentials: { try probe.refresh() }
        )
        func prepare(_ responses: [Int], expired: Bool = false, failure: ClaudeOAuthUsageError? = nil,
                     clearsCredentials: Bool = false) {
            probe.reset(expired: expired, failure: failure, clearsCredentials: clearsCredentials)
            ClaudeTestURLProtocol.responses = responses
            ClaudeTestURLProtocol.authorizationHeaders = []
            ClaudeTestURLProtocol.statusCode = 200
            defaults.removeObject(forKey: "claudeOAuthRetryAfter")
        }
        prepare([200])
        _ = try await service.fetch(forceRefresh: true)
        try expect(probe.refreshCount == 0, "valid credentials unnecessarily renewed")

        prepare([200], expired: true)
        _ = try await service.fetch(forceRefresh: true)
        try expect(probe.refreshCount == 1, "expired access token was not renewed")
        try expect(ClaudeTestURLProtocol.authorizationHeaders == ["Bearer fresh-token"], "expired token was sent before renewal")

        prepare([401, 200])
        let usage = try await service.fetch(forceRefresh: true)
        try expect(usage.windows.first?.usedPercent == 12, "renewal failed to fetch fresh usage")
        try expect(probe.refreshCount == 1, "401 recovery must renew exactly once")
        try expect(ClaudeTestURLProtocol.authorizationHeaders == ["Bearer old-token", "Bearer fresh-token"], "401 retry did not reread credentials")

        prepare([401, 401])
        do {
            _ = try await service.fetch(forceRefresh: true)
            try expect(false, "repeated 401 was accepted")
        } catch ClaudeOAuthUsageError.credentialRefreshUnavailable {}
        try expect(probe.refreshCount == 1 && ClaudeTestURLProtocol.authorizationHeaders.count == 2, "401 retry loop is unbounded")

        for expired in [false, true] {
            prepare([401], expired: expired, failure: .credentialRefreshUnavailable)
            do {
                _ = try await service.fetch(forceRefresh: true)
                try expect(false, "temporary renewal failure was accepted")
            } catch ClaudeOAuthUsageError.credentialRefreshUnavailable {}
            try expect(probe.refreshCount == 1, "temporary failure skipped renewal")
        }

        prepare([401], failure: .authenticationExpired)
        do {
            _ = try await service.fetch(forceRefresh: true)
            try expect(false, "revoked grant was accepted")
        } catch ClaudeOAuthUsageError.authenticationExpired {}

        prepare([401], failure: .credentialRefreshUnavailable, clearsCredentials: true)
        do {
            _ = try await service.fetch(forceRefresh: true)
            try expect(false, "CLI dead-grant marker was ignored")
        } catch ClaudeOAuthUsageError.authenticationExpired {}

        prepare([429])
        ClaudeTestURLProtocol.responseHeaders = ["Retry-After": "600"]
        do { _ = try await service.fetch(forceRefresh: true); try expect(false, "429 was accepted") }
        catch ClaudeOAuthUsageError.rateLimited {}
        do { _ = try await service.fetch(forceRefresh: true); try expect(false, "backoff was ignored") }
        catch ClaudeOAuthUsageError.rateLimited {}
        try expect(probe.refreshCount == 0 && ClaudeTestURLProtocol.authorizationHeaders.count == 1, "429 attempted renewal or bypassed backoff")

        for status in [403, 503] {
            prepare([status])
            do { _ = try await service.fetch(forceRefresh: true); try expect(false, "server error was accepted") }
            catch ClaudeOAuthUsageError.serverError(let actual, _) { try expect(actual == status, "wrong server status") }
            try expect(probe.refreshCount == 0, "non-auth server error attempted renewal")
        }
    }

    private static func testClaudeRefreshResults() throws {
        func result(_ text: String, error: Bool = false, turns: Int = 0, cost: Double = 0) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "type": "result", "local_command": "usage", "is_error": error,
                "num_turns": turns, "total_cost_usd": cost, "result": text,
            ])
        }
        try ClaudeCredentialRefreshService.validateResult(try result("Current session: 2% used\nTop skills: invalid_grant 2%"), exitCode: 0)
        for text in ["Not logged in · Please run /login", "OAuth access token has expired", "invalid_grant"] {
            do {
                try ClaudeCredentialRefreshService.validateResult(try result(text, error: true), exitCode: 1)
                try expect(false, "explicit login failure was accepted")
            } catch ClaudeOAuthUsageError.authenticationExpired {}
        }
        for data in [
            Data("not JSON".utf8),
            try result("Network timeout while refreshing OAuth token"),
            try result("HTTP 429: retry later"),
            try result("Current session: 2% used", turns: 1),
            try result("Current session: 2% used", cost: 0.01),
        ] {
            do {
                try ClaudeCredentialRefreshService.validateResult(data, exitCode: 0)
                try expect(false, "unexpected CLI response was accepted")
            } catch ClaudeOAuthUsageError.credentialRefreshUnavailable {}
        }
        let now = Date(timeIntervalSince1970: 100)
        let valid = try ClaudeOAuthUsageService.parseCredentials(Data(#"{"claudeAiOauth":{"accessToken":"valid","refreshToken":"","expiresAt":101000}}"#.utf8), now: now)
        try expect(valid == "valid", "valid unrefreshable access token was prematurely rejected")
        do {
            _ = try ClaudeOAuthUsageService.parseCredentials(Data(#"{"claudeAiOauth":{"accessToken":"old","refreshToken":"present","expiresAt":99000}}"#.utf8), now: now)
            try expect(false, "expired access token was accepted")
        } catch ClaudeOAuthUsageError.accessTokenExpired {}
        do {
            _ = try ClaudeOAuthUsageService.parseCredentials(Data(#"{"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0}}"#.utf8), now: now)
            try expect(false, "CLI dead-grant marker was accepted")
        } catch ClaudeOAuthUsageError.authenticationExpired {}
        do {
            _ = try ClaudeOAuthUsageService.parseCredentials(Data(#"{"claudeAiOauth":{"accessToken":"old","expiresAt":99000}}"#.utf8), now: now)
            try expect(false, "unrefreshable expired token was accepted")
        } catch ClaudeOAuthUsageError.authenticationExpired {}
    }

    private static func testClaudeRefreshProcess() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("leftbar-refresh-test-\(UUID().uuidString)")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("claude")
        func script(_ content: String) throws {
            try Data(("#!/bin/sh\n" + content).utf8).write(to: executable)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        }
        try script("""
        [ "$#" = 11 ] && [ "$1" = --safe-mode ] && [ "$2" = --setting-sources ] && [ -z "$3" ] &&
        [ "$4" = --strict-mcp-config ] && [ "$5" = --tools ] && [ -z "$6" ] &&
        [ "$7" = --no-session-persistence ] && [ "$8" = --output-format ] && [ "$9" = json ] &&
        [ "${10}" = -p ] && [ "${11}" = /usage ] || exit 9
        [ -z "$CLAUDECODE$ANTHROPIC_API_KEY$ANTHROPIC_AUTH_TOKEN$CLAUDE_CODE_OAUTH_TOKEN$CLAUDE_CONFIG_DIR" ] || exit 8
        printf '%s' '{"type":"result","local_command":"usage","is_error":false,"num_turns":0,"total_cost_usd":0,"result":"Current session: 2% used"}'
        """)
        try await ClaudeCredentialRefreshService.refresh(executableURL: executable, timeout: 2)
        try script("exit 1\n")
        do {
            try await ClaudeCredentialRefreshService.refresh(executableURL: executable, timeout: 2)
            try expect(false, "CLI execution failure was accepted")
        } catch ClaudeOAuthUsageError.credentialRefreshUnavailable {}
        try script("exec /bin/sleep 10\n")
        do {
            try await ClaudeCredentialRefreshService.refresh(executableURL: executable, timeout: 0.1)
            try expect(false, "background refresh did not time out")
        } catch ClaudeOAuthUsageError.credentialRefreshUnavailable {}
        let task = Task { try await ClaudeCredentialRefreshService.refresh(executableURL: executable, timeout: 2) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        do {
            try await task.value
            try expect(false, "background refresh ignored cancellation")
        } catch is CancellationError {}
    }

    static func run() -> Int32 {
        do {
            try testCodexParser()
            try testWriteToExitedChild()
            try testClaudeRateLimitParser()
            try testClaudeOAuthParser()
            try testClaudeCredentialsParser()
            try testRemainingPercent()
            try testTranslations()
            try testLegacyCache()
            try testClaudeCoexistInstaller()
            print("SELF TEST PASS")
            return 0
        } catch {
            FileHandle.standardError.write(Data("SELF TEST FAIL: \(error)\n".utf8))
            return 1
        }
    }

    private static func testCodexParser() throws {
        let json = """
        {"id":0,"result":{"userAgent":"test"}}
        {"id":1,"result":{"rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":4,"windowDurationMins":10080,"resetsAt":1789805386},"secondary":null},"codex_spark":{"limitId":"codex_spark","limitName":"Spark","primary":{"usedPercent":11,"windowDurationMins":300,"resetsAt":1789220589},"secondary":{"usedPercent":22,"windowDurationMins":10080,"resetsAt":1789807389}}}}}
        """
        let usage = try CodexUsageService.parseResponse(Data(json.utf8), fetchedAt: Date(timeIntervalSince1970: 100))
        try expect(usage.provider == .codex, "wrong provider")
        try expect(usage.windows.count == 3, "wrong window count")
        try expect(usage.windows[0].name == nil && usage.windows[0].durationMinutes == 10_080, "wrong primary label")
        try expect(usage.windows[0].usedPercent == 4, "wrong primary percent")
        try expect(usage.windows[1].name == "Spark" && usage.windows[1].durationMinutes == 300, "wrong named label")
    }

    private static func testWriteToExitedChild() throws {
        let pipe = Pipe()
        try pipe.fileHandleForReading.close()
        // Without protection this ends the whole process, so reaching the next test is the check.
        pipe.fileHandleForWriting.writeToChild(Data("x".utf8))
    }

    private static func testTranslations() throws {
        let rows = L10n.rows(in: L10n.source)
        try expect(!rows.isEmpty, "translations.tsv is missing from the app bundle")
        let languages = Array(rows[0].dropFirst(2))
        let declared = Bundle.main.object(forInfoDictionaryKey: "CFBundleLocalizations") as? [String] ?? []
        try expect(Set(languages) == Set(declared), "translations.tsv and CFBundleLocalizations list different languages")
        try expect(languages.contains(L10n.language), "macOS picked a language without translations")

        let keys = rows.dropFirst().map { $0[0] }
        try expect(Set(keys).count == keys.count, "translations.tsv has a duplicate key")
        let difference = Set(keys).symmetricDifference(L10nKey.allCases.map(\.rawValue))
        try expect(difference.isEmpty, "keys differ between translations.tsv and L10nKey: \(difference.sorted())")
        for row in rows.dropFirst() {
            try expect(row.count == rows[0].count, "\(row[0]) has \(row.count) columns, expected \(rows[0].count)")
            let placeholders = row.dropFirst(2).map { $0.matches(of: #/\{\w+\}/#).map { String($0.output) }.sorted() }
            for (index, text) in row.dropFirst(2).enumerated() {
                try expect(!text.trimmingCharacters(in: .whitespaces).isEmpty, "\(row[0]) has no \(languages[index]) text")
                try expect(!text.hasPrefix("\""), "\(row[0]) was quoted by a spreadsheet app")
                try expect(placeholders[index] == placeholders[0], "\(row[0]) has different placeholders in \(languages[index])")
            }
        }
        try expect(UsageFormatters.windowLabel(minutes: 10_080, language: "en") == "7 days", "wrong English label")
        try expect(UsageFormatters.windowLabel(minutes: 300, language: "zh-Hant") == "5 小時", "wrong Chinese label")
        try expect(L10n.text(.quit, language: "xx") == L10n.text(.quit, language: "en"), "missing English fallback")
    }

    private static func testLegacyCache() throws {
        let json = """
        {"provider":"Claude","fetchedAt":100,"source":"Claude 帳號即時用量（相容模式）","windows":[
        {"id":"claude-seven-day","label":"7天","usedPercent":34,"durationMinutes":10080},
        {"id":"claude-fable-seven-day","label":"Fable · 7天","usedPercent":56,"durationMinutes":10080}]}
        """
        let usage = try JSONDecoder().decode(ProviderUsage.self, from: Data(json.utf8))
        try expect(UsageSource.isClaudeLive(usage.source), "0.2.10 cache source was not recognized")
        try expect(usage.windows.map(\.name) == [nil, "Fable"], "0.2.10 cache labels were not migrated")
        let copy = try JSONDecoder().decode(ProviderUsage.self, from: JSONEncoder().encode(usage))
        try expect(copy == usage, "usage cache did not round-trip")
    }

    private static func testRemainingPercent() throws {
        let window = UsageWindow(
            id: "remaining",
            usedPercent: 48,
            durationMinutes: 300,
            resetsAt: nil
        )
        try expect(window.remainingPercent == 52, "wrong remaining percent")
    }

    private static func testClaudeOAuthParser() throws {
        let json = """
        {
          "five_hour": {"utilization": 48, "resets_at": "2026-09-15T12:00:00Z"},
          "seven_day": {"utilization": 11, "resets_at": "2026-09-18T12:00:00Z"}
        }
        """
        let usage = try ClaudeOAuthUsageService.parseResponse(
            Data(json.utf8),
            fetchedAt: Date(timeIntervalSince1970: 100)
        )
        try expect(usage.provider == .claude, "wrong Claude OAuth provider")
        try expect(usage.windows.count == 2, "wrong Claude OAuth window count")
        try expect(usage.windows[0].usedPercent == 48, "wrong Claude OAuth 5-hour percent")
        try expect(usage.windows[0].remainingPercent == 52, "wrong Claude OAuth remaining percent")
        try expect(usage.windows[1].usedPercent == 11, "wrong Claude OAuth 7-day percent")
        try expect(usage.windows[0].resetsAt != nil, "Claude OAuth reset date missing")
    }

    private static func testClaudeCredentialsParser() throws {
        let credentials = """
        {
          "claudeAiOauth": {
            "accessToken": "test-access-token",
            "refreshToken": "must-not-be-used"
          }
        }
        """
        let token = try ClaudeOAuthUsageService.parseCredentials(Data(credentials.utf8))
        try expect(token == "test-access-token", "wrong Claude access token")
    }

    private static func testClaudeRateLimitParser() throws {
        let limits: [String: Any] = [
            "five_hour": ["used_percentage": 12, "resets_at": 1_789_220_589],
            "seven_day": ["used_percentage": 34, "resets_at": 1_789_807_389],
            "seven_day_fable": ["used_percentage": 56, "resets_at": 1_789_807_389],
        ]
        let windows = ClaudeStatuslineBridge.parseWindows(from: limits)
        try expect(windows.map(\.id) == [
            "claude-five-hour",
            "claude-seven-day",
            "claude-fable-seven-day",
        ], "wrong Claude windows")
        try expect(windows[1].name == nil, "aggregate weekly limit was mislabeled")
        try expect(windows[2].name == "Fable", "Fable label missing")
        try expect(windows[2].usedPercent == 56, "wrong Fable percent")
    }

    private static func testClaudeCoexistInstaller() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory
            .appendingPathComponent("leftbar-self-test-\(UUID().uuidString)", isDirectory: true)
        let settings = directory.appendingPathComponent("settings.json")
        defer { try? manager.removeItem(at: directory) }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)

        let original: [String: Any] = [
            "theme": "dark",
            "statusLine": [
                "type": "command",
                "command": "printf original",
                "refreshInterval": 30,
            ],
        ]
        let originalData = try JSONSerialization.data(withJSONObject: original, options: [.prettyPrinted])
        try originalData.write(to: settings)

        let executable = URL(fileURLWithPath: "/Applications/LeftBar.app/Contents/MacOS/LeftBar")
        func binding() -> ClaudeStatuslineInstaller.Binding {
            ClaudeStatuslineInstaller.binding(executableURL: executable, settingsURL: settings)
        }
        try expect(binding() == .unconfigured, "third-party status line incorrectly treated as linked")
        let result = try ClaudeStatuslineInstaller.install(executableURL: executable, settingsURL: settings)
        try expect(binding() == .current, "linked proxy still offers setup")
        guard case .installedAlongside(let backup) = result else {
            throw NSError(domain: "LeftBarSelfTest", code: 2, userInfo: [NSLocalizedDescriptionKey: "coexist mode not selected"])
        }

        let installedData = try Data(contentsOf: settings)
        let installed = try JSONSerialization.jsonObject(with: installedData) as? [String: Any]
        let statusLine = installed?["statusLine"] as? [String: Any]
        let command = statusLine?["command"] as? String
        try expect(installed?["theme"] as? String == "dark", "unrelated Claude setting changed")
        try expect(statusLine?["refreshInterval"] as? Int == 30, "existing refresh interval changed")
        try expect(command?.contains("--claude-statusline-proxy") == true, "proxy command missing")
        try expect(command?.contains(backup.path) == true, "backup path missing from proxy")

        let backupData = try Data(contentsOf: backup)
        let backedUp = try JSONSerialization.jsonObject(with: backupData) as? [String: Any]
        let backedUpStatusLine = backedUp?["statusLine"] as? [String: Any]
        try expect(backedUpStatusLine?["command"] as? String == "printf original", "original status line was not preserved")

        let oldPath = "/Applications/AIUsage.app/Contents/MacOS/AIUsage"
        for suffix in ["--claude-statusline", "--claude-statusline-proxy '\(backup.path)'"] {
            let legacy = ["type": "command", "command": "'\(oldPath)' \(suffix)", "refreshInterval": 30] as [String: Any]
            let before = try JSONSerialization.data(withJSONObject: ["statusLine": legacy, "theme": "dark"])
            try before.write(to: settings)
            try expect(binding() == .needsUpdate, "old path should offer migration")
            let migrated = try ClaudeStatuslineInstaller.install(executableURL: executable, settingsURL: settings)
            try expect(binding() == .current, "updated bridge still offers setup")
            guard case .installed(let saved?) = migrated else {
                throw NSError(domain: "LeftBarSelfTest", code: 3, userInfo: [NSLocalizedDescriptionKey: "migration skipped"])
            }
            let savedData = try Data(contentsOf: saved)
            try expect(savedData == before, "migration backup changed")
            let updated = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any]
            let line = updated?["statusLine"] as? [String: Any]
            try expect(line?["command"] as? String == "'\(executable.path)' \(suffix)", "bridge path or backup changed")
            try expect(line?["refreshInterval"] as? Int == 30, "migration lost interval")
            try expect(updated?["theme"] as? String == "dark", "migration lost other settings")
            let retry = try ClaudeStatuslineInstaller.install(executableURL: executable, settingsURL: settings)
            try expect(retry == .alreadyInstalled, "migration was not idempotent")
        }
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() {
            throw NSError(domain: "LeftBarSelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}

private final class ClaudeTestURLProtocol: URLProtocol, @unchecked Sendable {
    // Self-tests run serially; the session has finished each request before changing this.
    nonisolated(unsafe) static var statusCode = 200
    nonisolated(unsafe) static var responses: [Int] = []
    nonisolated(unsafe) static var authorizationHeaders: [String] = []
    nonisolated(unsafe) static var responseHeaders: [String: String] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.authorizationHeaders.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
        let status = Self.responses.isEmpty ? Self.statusCode : Self.responses.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: Self.responseHeaders)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{\"seven_day\":{\"utilization\":12}}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class ClaudeRenewalProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var expired = false
    private var renewed = false
    private var dead = false
    private var failure: ClaudeOAuthUsageError?
    private var clearsCredentials = false
    private var count = 0
    var refreshCount: Int { lock.withLock { count } }
    func reset(expired: Bool, failure: ClaudeOAuthUsageError?, clearsCredentials: Bool) {
        lock.withLock {
            self.expired = expired; self.failure = failure; self.clearsCredentials = clearsCredentials
            renewed = false; dead = false; count = 0
        }
    }
    func read() throws -> String {
        try lock.withLock {
            if dead { throw ClaudeOAuthUsageError.authenticationExpired }
            if expired && !renewed { throw ClaudeOAuthUsageError.accessTokenExpired }
            return renewed ? "fresh-token" : "old-token"
        }
    }
    func refresh() throws {
        try lock.withLock {
            count += 1
            if clearsCredentials { dead = true }
            if let failure { throw failure }
            renewed = true
        }
    }
}

enum CodexSmokeTest {
    static func run() -> Int32 {
        do {
            let usage = try CodexUsageService.fetchSynchronously()
            let values = usage.windows.map {
                "\($0.label)=\(UsageFormatters.percent($0.usedPercent))"
            }.joined(separator: ", ")
            print("CODEX FETCH PASS: \(values)")
            return 0
        } catch {
            FileHandle.standardError.write(Data("CODEX FETCH FAIL: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}

enum ClaudeSmokeTest {
    static func run(renewFirst: Bool = false) -> Never {
        Task.detached {
            do {
                if renewFirst {
                    try await ClaudeCredentialRefreshService.refresh()
                    print("CLAUDE OFFICIAL CLI REFRESH CHECK PASS (no model request)")
                }
                let usage = try await ClaudeOAuthUsageService().fetch(forceRefresh: true)
                let values = usage.windows.map {
                    "\($0.label)=\(UsageFormatters.percent($0.usedPercent))"
                }.joined(separator: ", ")
                print("CLAUDE FETCH PASS: \(values)")
                Foundation.exit(0)
            } catch {
                FileHandle.standardError.write(Data("CLAUDE FETCH FAIL: \(error.localizedDescription)\n".utf8))
                Foundation.exit(1)
            }
        }
        dispatchMain()
    }
}
