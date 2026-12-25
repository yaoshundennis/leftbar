import Foundation

enum UsageProvider: String, Codable, Sendable {
    case claude = "Claude"
    case codex = "Codex"
}

struct UsageWindow: Identifiable, Codable, Equatable, Sendable {
    var id: String
    /// Set only when a limit covers one model, for example "Fable".
    var name: String?
    var usedPercent: Double
    var durationMinutes: Int?
    var resetsAt: Date?

    /// Built when shown, so the cache never stores text in one language.
    var label: String {
        let period = UsageFormatters.windowLabel(minutes: durationMinutes)
        return name.map { "\($0) · \(period)" } ?? period
    }

    var clampedPercent: Double {
        min(max(usedPercent, 0), 100)
    }

    var remainingPercent: Double {
        100 - clampedPercent
    }
}

extension UsageWindow {
    private enum LegacyKeys: String, CodingKey { case label }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        usedPercent = try values.decode(Double.self, forKey: .usedPercent)
        durationMinutes = try values.decodeIfPresent(Int.self, forKey: .durationMinutes)
        resetsAt = try values.decodeIfPresent(Date.self, forKey: .resetsAt)
        name = try values.decodeIfPresent(String.self, forKey: .name)
        // LeftBar 0.2.10 and earlier cached a Chinese label such as "Fable · 7天".
        if name == nil, let label = try decoder.container(keyedBy: LegacyKeys.self)
            .decodeIfPresent(String.self, forKey: .label),
           let separator = label.range(of: " · ", options: .backwards) {
            name = String(label[..<separator.lowerBound])
        }
    }
}

/// Identifiers saved in the cache. These are never shown, so do not translate them.
enum UsageSource {
    static let claudeLive = "claude-live"
    static let claudeStatusLine = "claude-status-line"
    static let codex = "codex-app-server"

    static func isClaudeLive(_ source: String) -> Bool {
        // The second value was written by LeftBar 0.2.10 and earlier.
        source == claudeLive || source == "Claude 帳號即時用量（相容模式）"
    }
}

struct ProviderUsage: Codable, Equatable, Sendable {
    var provider: UsageProvider
    var windows: [UsageWindow]
    var fetchedAt: Date
    var source: String

    var headlinePercent: Double? {
        windows.first?.usedPercent
    }

    var headlineRemainingPercent: Double? {
        windows.first?.remainingPercent
    }
}

enum ProviderLoadState: Equatable {
    case loading
    case loaded(ProviderUsage)
    case unavailable(String)
    case authenticationRequired(String)
}

enum UsageFormatters {
    static let resetDate = formatter("MdHHmm")
    static let updateHeader = formatter("MdHHmmss")

    /// Follows the user's region for day and month order, and keeps the 24-hour clock.
    private static func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    static func windowLabel(minutes: Int?, language: String = L10n.language) -> String {
        guard let minutes else { return L10n.text(.windowUnknown, language: language) }
        switch minutes {
        case let value where value > 1_440 && value.isMultiple(of: 1_440):
            return L10n.text(.windowDays, ["count": "\(value / 1_440)"], language: language)
        case let value where value >= 60 && value.isMultiple(of: 60):
            return L10n.text(.windowHours, ["count": "\(value / 60)"], language: language)
        default:
            return L10n.text(.windowMinutes, ["count": "\(minutes)"], language: language)
        }
    }
}
