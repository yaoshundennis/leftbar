import AppKit
import Combine
import Foundation

@MainActor
final class UsageViewModel: ObservableObject {
    @Published var claudeState: ProviderLoadState = .loading
    @Published var codexState: ProviderLoadState = .loading
    @Published var isRefreshing = false
    @Published var setupMessage: String?
    @Published private(set) var isClaudeOAuthEnabled: Bool
    @Published private(set) var claudeBinding = ClaudeStatuslineInstaller.binding()
    @Published private(set) var isClaudeSigningIn = false

    private let codexService: CodexUsageService
    private let claudeOAuthService: ClaudeOAuthUsageService
    private let claudeLoginService = ClaudeLoginService()
    private var claudeLoginTask: Task<Void, Never>?
    private var claudeCredentialRecoveryPending = false
    private var timer: Timer?
    private static let claudeOAuthEnabledKey = "claudeOAuthUsageEnabled"

    init(
        codexService: CodexUsageService = CodexUsageService(),
        claudeOAuthService: ClaudeOAuthUsageService = ClaudeOAuthUsageService(),
        claudeOAuthEnabledOverride: Bool? = nil
    ) {
        self.codexService = codexService
        self.claudeOAuthService = claudeOAuthService
        self.isClaudeOAuthEnabled = claudeOAuthEnabledOverride
            ?? UserDefaults.standard.bool(forKey: Self.claudeOAuthEnabledKey)
    }

    var menuTitle: String {
        let claude = shortValue(for: claudeState)
        let codex = shortValue(for: codexState)
        return "Claude \(claude) · Codex \(codex)"
    }

    var menuSegments: [(provider: UsageProvider, text: String, percent: Double?)] {
        [
            statusSegment(provider: .claude, state: claudeState),
            statusSegment(provider: .codex, state: codexState),
        ]
    }

    var lastUpdateText: String {
        let updatedTimes = [claudeState, codexState].compactMap { state -> Date? in
            guard case .loaded(let usage) = state else { return nil }
            return usage.fetchedAt
        }
        guard let latest = updatedTimes.max() else { return "—" }
        return UsageFormatters.updateHeader.string(from: latest)
    }

    func menuColor(for percent: Double?) -> NSColor {
        guard let percent else { return .secondaryLabelColor }
        if percent >= 90 { return .systemRed }
        if percent >= 70 { return .systemYellow }
        return .labelColor
    }

    var menuSymbol: String {
        let values = [claudeState, codexState].compactMap { state -> Double? in
            guard case .loaded(let usage) = state else { return nil }
            return usage.windows.map(\.usedPercent).max()
        }
        let maximum = values.max() ?? 0
        if maximum >= 90 { return "exclamationmark.triangle.fill" }
        if maximum >= 70 { return "gauge.with.dots.needle.67percent" }
        return "gauge.with.dots.needle.33percent"
    }

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh(forceClaudeRefresh: Bool = false) {
        guard !isRefreshing else { return }
        isRefreshing = true
        if !forceClaudeRefresh, !isClaudeSigningIn, !claudeRequiresLogin, !claudeCredentialRecoveryPending { refreshClaudeCache() }
        Task {
            if isClaudeOAuthEnabled, !isClaudeSigningIn {
                do {
                    let usage = try await claudeOAuthService.fetch(forceRefresh: forceClaudeRefresh || claudeCredentialRecoveryPending)
                    claudeState = .loaded(usage)
                    claudeCredentialRecoveryPending = false
                    try? ClaudeCache.write(usage)
                    setupMessage = nil
                } catch {
                    if (error as? ClaudeOAuthUsageError)?.requiresLogin == true {
                        claudeCredentialRecoveryPending = true
                        claudeState = .authenticationRequired(error.localizedDescription)
                        setupMessage = nil
                    } else if claudeCredentialRecoveryPending || claudeRequiresLogin || (error as? ClaudeOAuthUsageError) == .credentialRefreshUnavailable {
                        claudeCredentialRecoveryPending = true
                        claudeState = .unavailable(error.localizedDescription)
                        setupMessage = nil
                    } else {
                        refreshClaudeCache()
                        setupMessage = "Claude 即時更新失敗：\(error.localizedDescription) 暫時顯示最近快取。"
                    }
                }
            }
            do {
                codexState = .loaded(try await codexService.fetch())
            } catch {
                codexState = .unavailable(error.localizedDescription)
            }
            isRefreshing = false
        }
    }

    var claudeRequiresLogin: Bool {
        if case .authenticationRequired = claudeState { return true }
        return false
    }

    func signInToClaude() {
        guard !isClaudeSigningIn, !isRefreshing else { return }
        isClaudeSigningIn = true
        setupMessage = nil
        claudeLoginTask = Task {
            do {
                try await claudeLoginService.signIn()
                // Ignore the pre-login cache, while still respecting server backoff.
                // Wait for any concurrent Codex-only refresh to finish first.
                while isRefreshing { try await Task.sleep(for: .milliseconds(100)) }
                try Task.checkCancellation()
                isClaudeSigningIn = false
                claudeState = .loading
                refresh(forceClaudeRefresh: true)
            } catch {
                isClaudeSigningIn = false
                claudeState = .authenticationRequired(
                    error is CancellationError ? "登入已取消。" : error.localizedDescription
                )
            }
            claudeLoginTask = nil
        }
    }

    func cancelClaudeSignIn() {
        claudeLoginTask?.cancel()
        claudeLoginService.cancel()
    }

    func enableClaudeOAuthUsage() {
        let alert = NSAlert()
        alert.messageText = "啟用 Claude 即時用量？"
        alert.informativeText = "LeftBar 會讀取 macOS Keychain 中的 Claude Code access token，只在記憶體中用來向 Anthropic 查詢帳號用量。憑證到期時，會透過官方 Claude Code 的 /usage 指令在背景續期；refresh token 的傳送、輪替與儲存由官方 CLI 處理。授權確定失效時才需要重新登入。權杖不會被顯示或寫入紀錄。用量查詢使用 Anthropic 未公開的相容端點，未來可能失效。"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "同意並啟用")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        UserDefaults.standard.set(true, forKey: Self.claudeOAuthEnabledKey)
        isClaudeOAuthEnabled = true
        setupMessage = "Claude 即時用量已啟用。macOS 詢問鑰匙圈權限時，請選擇允許。"
        refresh()
    }

    func refreshClaudeBinding() {
        claudeBinding = ClaudeStatuslineInstaller.binding()
    }

    func installClaudeBridge() {
        do {
            switch try ClaudeStatuslineInstaller.install() {
            case .alreadyInstalled:
                setupMessage = "Claude 用量同步已設定。完成一次 Claude Code 回應後即可顯示。"
            case .installed(let backup):
                if let backup {
                    setupMessage = "Claude 用量同步已啟用，原設定備份於 \(backup.lastPathComponent)。請重新啟動 Claude Code。"
                } else {
                    setupMessage = "Claude 用量同步已啟用。請重新啟動 Claude Code。"
                }
            case .installedAlongside(let backup):
                setupMessage = "Claude 用量同步已和原 status line 共存，備份於 \(backup.lastPathComponent)。請重新啟動 Claude Code。"
            }
            refreshClaudeBinding()
        } catch {
            setupMessage = error.localizedDescription
        }
    }

    func openClaude() {
        let candidates = [
            URL(fileURLWithPath: "/Applications/Claude.app"),
            URL(fileURLWithPath: "\(NSHomeDirectory())/Applications/Claude.app"),
        ]
        if let appURL = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            NSWorkspace.shared.openApplication(at: appURL, configuration: .init())
        }
    }

    private func refreshClaudeCache() {
        do {
            claudeState = .loaded(try ClaudeCache.read())
        } catch {
            claudeState = .unavailable("尚未收到 Claude 用量。同步設定完成後，請讓 Claude Code 完成一次回應。")
        }
    }

    private func statusSegment(provider: UsageProvider, state: ProviderLoadState) -> (provider: UsageProvider, text: String, percent: Double?) {
        let (text, value): (String, Double?) = {
            switch state {
            case .loading:
                return ("…", nil)
            case .loaded(let usage):
                let percent = provider == .claude
                    ? usage.windows.first(where: { $0.id == "claude-seven-day" })?.usedPercent
                    : usage.headlinePercent
                guard let percent else { return ("--", nil) }
                return (UsageFormatters.percent(percent), percent)
            case .unavailable, .authenticationRequired:
                return ("--", nil)
            }
        }()
        return (provider, text, value)
    }

    private func shortValue(for state: ProviderLoadState) -> String {
        switch state {
        case .loading:
            return "…"
        case .loaded(let usage):
            let percent = usage.provider == .claude
                ? usage.windows.first(where: { $0.id == "claude-seven-day" })?.usedPercent
                : usage.headlinePercent
            guard let percent else { return "--" }
            return UsageFormatters.percent(percent)
        case .unavailable, .authenticationRequired:
            return "--"
        }
    }
}
