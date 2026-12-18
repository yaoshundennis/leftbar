import Foundation

enum UsageProvider: String, Codable, Sendable {
    case claude = "Claude"
    case codex = "Codex"
}

struct UsageWindow: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var label: String
    var usedPercent: Double
    var durationMinutes: Int?
    var resetsAt: Date?

    var clampedPercent: Double {
        min(max(usedPercent, 0), 100)
    }

    var remainingPercent: Double {
        100 - clampedPercent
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
    static let resetDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.dateFormat = "M/d HH:mm"
        return formatter
    }()

    static let updatedTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    static let updateHeader: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.dateFormat = "M/d HH:mm:ss"
        return formatter
    }()

    static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    static func windowLabel(minutes: Int?) -> String {
        guard let minutes else { return "用量" }
        switch minutes {
        case 300: return "5 小時"
        case 10_080: return "7天"
        case 1_440: return "24 小時"
        case let value where value >= 1_440 && value.isMultiple(of: 1_440):
            return "\(value / 1_440) 天"
        case let value where value >= 60 && value.isMultiple(of: 60):
            return "\(value / 60) 小時"
        default:
            return "\(minutes) 分鐘"
        }
    }

    static func remaining(until date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        if seconds == 0 { return "即將重置" }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 { return "\(days)天 \(hours)小時後" }
        if hours > 0 { return "\(hours)小時 \(minutes)分後" }
        return "\(max(1, minutes))分後"
    }
}
