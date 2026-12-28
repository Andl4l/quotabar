import Foundation

struct QuotaMetric: Identifiable {
    let id: String
    let label: String
    let percent: Int?
    let fraction: Double?
    let primaryValue: String
    let subtitle: String
    let isWarning: Bool
}

struct ProviderSection: Identifiable {
    let id: String
    let name: String
    let symbol: String
    let metrics: [QuotaMetric]
    let error: String?
    let needsLogin: Bool
}

enum BarDisplayMode: String, CaseIterable, Identifiable {
    case iconOnly
    case iconAndPercent
    case percentOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .iconOnly: return "Icon"
        case .iconAndPercent: return "Icon + %"
        case .percentOnly: return "%"
        }
    }
}

enum RefreshInterval: Int, CaseIterable, Identifiable {
    case oneMin = 60
    case fiveMin = 300
    case fifteenMin = 900
    case manual = 0

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .oneMin: return "1m"
        case .fiveMin: return "5m"
        case .fifteenMin: return "15m"
        case .manual: return "Off"
        }
    }
}

enum KeychainKeys {
    static let openRouter = "openrouter_key"
    static let openAIAdmin = "openai_admin_key"
    static let anthropicAdmin = "anthropic_admin_key"
    static let deepSeek = "deepseek_key"
}

func formatCurrency(_ amount: Double, currency: String = "USD") -> String {
    let code = currency.uppercased()
    if code == "USD" {
        return String(format: "$%.2f", amount)
    }
    if code == "CNY" {
        return String(format: "¥%.2f", amount)
    }
    return String(format: "%.2f %@", amount, code)
}

func formatResetCountdown(_ date: Date?) -> String {
    guard let date = date else { return "full" }
    let diff = Int(date.timeIntervalSinceNow)
    if diff <= 0 { return "resetting soon" }
    let days = diff / 86400
    let hours = (diff % 86400) / 3600
    let mins = (diff % 3600) / 60
    if days > 0 { return "resets in \(days)d \(hours)h" }
    if hours > 0 { return "resets in \(hours)h \(mins)m" }
    return "resets in \(max(1, mins))m"
}
