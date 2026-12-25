import Foundation

/// Every row in Resources/translations.tsv. Edit wording there, not here.
enum L10nKey: String, CaseIterable {
    case refreshNow
    case lastUpdated
    case quit
    case updateSyncPath
    case enableLiveUsage
    case enableSync
    case openClaude
    case cancel
    case signInAgain
    case signInInBrowser
    case waitingForSignIn
    case statusUpdating
    case statusDisconnected
    case statusSigningIn
    case statusSignInRequired
    case resetsAt
    case windowUnknown
    case windowDays
    case windowHours
    case windowMinutes
    case liveUsageTitle
    case liveUsageDetails
    case agreeAndEnable
    case liveUsageEnabled
    case liveUpdateFailed
    case syncAlreadySet
    case syncEnabledWithBackup
    case syncEnabled
    case syncEnabledAlongside
    case noClaudeUsageYet
    case signInCancelled
    case loginCLINotFound
    case loginFailed
    case loginTimedOut
    case claudeCredentialsNotFound
    case claudeCredentialsDenied
    case claudeCredentialsInvalid
    case claudeAuthExpired
    case claudeRenewalPending
    case claudeInvalidResponse
    case claudeRateLimited
    case claudeServerError
    case claudeServerErrorDetail
    case claudeSettingsInvalid
    case appExecutableNotFound
    case codexNotFound
    case codexLaunchFailed
    case codexInvalidResponse
    case codexServerError
    case unknownError
    case statusLineNoData
    case statusLineFirstResponse
    case statusLineWaiting
}

enum L10n {
    typealias Table = [String: [String: String]]

    static let fallbackLanguage = "en"
    static let source = Bundle.main.url(forResource: "translations", withExtension: "tsv")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    static let table = parse(source)
    /// macOS matches the user's preferred languages against CFBundleLocalizations.
    static let language = Bundle.main.preferredLocalizations.first ?? fallbackLanguage

    static func text(_ key: L10nKey, _ values: [String: String] = [:], language: String = language) -> String {
        let row = table[key.rawValue]
        let template = row?[language] ?? row?[fallbackLanguage] ?? key.rawValue
        return values.reduce(template) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
    }

    /// Columns: key, where it appears, then one column per language.
    static func parse(_ source: String) -> Table {
        let rows = rows(in: source)
        guard let languages = rows.first?.dropFirst(2) else { return [:] }
        return rows.dropFirst().reduce(into: [:]) { table, row in
            table[row[0]] = Dictionary(zip(languages, row.dropFirst(2)), uniquingKeysWith: { first, _ in first })
        }
    }

    static func rows(in source: String) -> [[String]] {
        source.split(whereSeparator: \.isNewline)
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }
}
