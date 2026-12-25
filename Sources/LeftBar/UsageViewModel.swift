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
                        setupMessage = L10n.text(.liveUpdateFailed, ["error": error.localizedDescription])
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
                    error is CancellationError ? L10n.text(.signInCancelled) : error.localizedDescription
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
        alert.messageText = L10n.text(.liveUsageTitle)
        alert.informativeText = L10n.text(.liveUsageDetails)
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.text(.agreeAndEnable))
        alert.addButton(withTitle: L10n.text(.cancel))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        UserDefaults.standard.set(true, forKey: Self.claudeOAuthEnabledKey)
        isClaudeOAuthEnabled = true
        setupMessage = L10n.text(.liveUsageEnabled)
        refresh()
    }

    func refreshClaudeBinding() {
        claudeBinding = ClaudeStatuslineInstaller.binding()
    }

    func installClaudeBridge() {
        do {
            switch try ClaudeStatuslineInstaller.install() {
            case .alreadyInstalled:
                setupMessage = L10n.text(.syncAlreadySet)
            case .installed(let backup):
                if let backup {
                    setupMessage = L10n.text(.syncEnabledWithBackup, ["file": backup.lastPathComponent])
                } else {
                    setupMessage = L10n.text(.syncEnabled)
                }
            case .installedAlongside(let backup):
                setupMessage = L10n.text(.syncEnabledAlongside, ["file": backup.lastPathComponent])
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
            claudeState = .unavailable(L10n.text(.noClaudeUsageYet))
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
