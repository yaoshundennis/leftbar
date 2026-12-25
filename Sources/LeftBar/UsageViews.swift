import AppKit
import SwiftUI

extension UsageProvider {
    var logo: NSImage? {
        guard let url = Bundle.main.url(forResource: rawValue + "Logo", withExtension: "svg"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = self == .codex
        return image
    }
}

struct UsageMenuContent: View {
    @ObservedObject var model: UsageViewModel

    var body: some View {
        VStack(spacing: 0) {
            Group {
                HStack {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LeftBar")
                            .font(.headline)
                        Text(L10n.text(.lastUpdated, ["time": model.lastUpdateText]))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        model.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.isRefreshing)
                    .help(L10n.text(.refreshNow))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .frame(height: UsageMenuLayout.headerHeight)
            .overlay(alignment: .bottom) {
                Divider()
            }

            VStack(alignment: .leading, spacing: 10) {
                ProviderCard(
                    provider: .claude,
                    state: model.claudeState,
                    isSigningIn: model.isClaudeSigningIn,
                    signInDisabled: model.isRefreshing,
                    onSignIn: { model.signInToClaude() },
                    onCancelSignIn: { model.cancelClaudeSignIn() }
                )
                if model.claudeBinding == .needsUpdate {
                    Button(L10n.text(.updateSyncPath)) { model.installClaudeBridge() }
                        .font(.caption)
                } else if model.claudeBinding == .unconfigured && !model.isClaudeOAuthEnabled {
                    HStack {
                        Button(L10n.text(.enableLiveUsage)) { model.enableClaudeOAuthUsage() }
                        Button(L10n.text(.enableSync)) { model.installClaudeBridge() }
                    }
                    .font(.caption)
                }
                if case .unavailable = model.claudeState {
                    Button(L10n.text(.openClaude)) {
                        model.openClaude()
                    }
                    .font(.caption)
                }

                ProviderCard(provider: .codex, state: model.codexState)

                if let message = model.setupMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, UsageMenuLayout.contentInset)
            .overlay(alignment: .bottom) {
                Divider()
            }

            HStack {
                Spacer()
                Button(L10n.text(.quit)) {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(GrayButtonStyle())
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 14)
            .frame(height: UsageMenuLayout.footerHeight)
        }
        .frame(width: UsageMenuLayout.pageWidth)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            model.start()
        }
    }
}

enum UsageMenuLayout {
    static let pageWidth: CGFloat = 370
    static let headerHeight: CGFloat = 55
    static let footerHeight: CGFloat = 40
    static let contentInset: CGFloat = 16
}

private struct GrayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color(.sRGB, red: 0.90, green: 0.90, blue: 0.90, opacity: 1))
            .foregroundColor(Color(.sRGB, red: 0.20, green: 0.20, blue: 0.20, opacity: 1))
            .cornerRadius(8)
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

struct ProviderCard: View {
    let provider: UsageProvider
    let state: ProviderLoadState
    var isSigningIn = false
    var signInDisabled = false
    var onSignIn: () -> Void = {}
    var onCancelSignIn: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                if let logo = provider.logo {
                    Image(nsImage: logo)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                }
                Text(provider.rawValue)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                statusText
            }

            switch state {
            case .loading:
                ProgressView()
                    .controlSize(.small)
            case .unavailable(let message):
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .authenticationRequired(let message):
                VStack(alignment: .leading, spacing: 10) {
                    Text(isSigningIn ? L10n.text(.signInInBrowser) : message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if isSigningIn {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(L10n.text(.waitingForSignIn)).font(.caption)
                            Spacer()
                            Button(L10n.text(.cancel), action: onCancelSignIn).font(.caption)
                        }
                    } else {
                        Button(action: onSignIn) {
                            Label(L10n.text(.signInAgain), systemImage: "arrow.up.right.square")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(providerTint)
                        .disabled(signInDisabled)
                    }
                }
            case .loaded(let usage):
                VStack(spacing: 14) {
                    ForEach(usage.windows) { window in
                        UsageWindowRow(window: window)
                    }
                }
            }
        }
        .padding(11)
        .background(
            LinearGradient(
                colors: [providerTint.opacity(0.17), providerTint.opacity(0.075)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(providerTint.opacity(0.18), lineWidth: 0.75)
        }
    }

    @ViewBuilder
    private var statusText: some View {
        switch state {
        case .loading:
            Text(L10n.text(.statusUpdating))
        case .unavailable:
            Text(L10n.text(.statusDisconnected))
        case .authenticationRequired:
            Text(isSigningIn ? L10n.text(.statusSigningIn) : L10n.text(.statusSignInRequired))
        case .loaded(let usage):
            Text(usage.headlinePercent.map(UsageFormatters.percent) ?? "--")
        }
    }

    private var providerTint: Color {
        switch provider {
        case .claude:
            return Color(red: 0.96, green: 0.48, blue: 0.28)
        case .codex:
            return Color(red: 0.18, green: 0.62, blue: 0.96)
        }
    }
}

struct UsageWindowRow: View {
    let window: UsageWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(window.label)
                    .font(.caption)
                    .lineLimit(1)
                Spacer()
                Text(UsageFormatters.percent(window.usedPercent))
                    .font(.caption.monospacedDigit().weight(.semibold))
            }
            VStack(alignment: .leading, spacing: 2) {
                ProgressView(value: window.clampedPercent, total: 100)
                    .tint(tint)
                if let reset = window.resetsAt {
                    Text(L10n.text(.resetsAt, ["time": UsageFormatters.resetDate.string(from: reset)]))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var tint: Color {
        if window.usedPercent >= 90 { return .red }
        if window.usedPercent >= 70 { return .yellow }
        return .accentColor
    }
}
