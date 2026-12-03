import Foundation

// MARK: - Accounts

enum AccountKind {
    case usage
    case balance
}

enum AccountID: String, CaseIterable, Identifiable {
    case kimiCoding = "kimi-coding"
    case opencode = "opencode"
    case opencodeGo = "opencode-go"
    case deepseek = "deepseek"
    case cursor = "cursor"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .kimiCoding: return "Kimi For Coding"
        case .opencode: return "OpenCode"
        case .opencodeGo: return "OpenCode Go"
        case .deepseek: return "DeepSeek 余额"
        case .cursor: return "Cursor 用量"
        }
    }

    var short: String {
        switch self {
        case .kimiCoding: return "Kimi"
        case .opencode: return "OpenCode"
        case .opencodeGo: return "OC Go"
        case .deepseek: return "DeepSeek"
        case .cursor: return "Cursor"
        }
    }

    /// Very compact label for the menu-bar capsule.
    var capsuleName: String {
        switch self {
        case .kimiCoding: return "Kimi"
        case .opencode: return "OpenCode"
        case .opencodeGo: return "Go"
        case .deepseek: return "DS"
        case .cursor: return "Cursor"
        }
    }

    /// Only the accounts that expose a dollar balance.
    /// Shown when no credential could be found, with the concrete next step.
    var missingCredentialHint: String {
        switch self {
        case .cursor:
            return "未找到 Cursor 的凭据：在设置里填 access token、设置 CURSOR_ACCESS_TOKEN，或先在 Cursor 里登录一次（会写入钥匙串 cursor-access-token）"
        default:
            return "未找到 \(title) 的凭据：在设置里填写 Key，或先登录对应的 CLI"
        }
    }

    var kind: AccountKind {
        self == .deepseek ? .balance : .usage
    }

    var credentialRefs: [String] {
        switch self {
        case .kimiCoding: return ["KIMI_API_KEY", "KIMI_CODE_API_KEY"]
        case .opencode: return ["OPENCODE_ZEN_API_KEY", "OPENCODE_API_KEY"]
        case .opencodeGo: return ["OPENCODE_GO_API_KEY", "OPENCODE_API_KEY"]
        case .deepseek: return ["DEEPSEEK_API_KEY"]
        case .cursor: return ["CURSOR_ACCESS_TOKEN"]
        }
    }

    var endpoint: String {
        switch self {
        case .kimiCoding: return "api.kimi.com/coding/v1/usages"
        case .opencode: return "opencode.ai/console/api/policies/current-budgets"
        case .opencodeGo: return "opencode.ai/zen/go/v1/usage"
        case .deepseek: return "api.deepseek.com/user/balance"
        case .cursor: return "api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage"
        }
    }

    /// which local CLI stores a usable login for this account
    var cliHint: String? {
        switch self {
        case .kimiCoding: return "~/.kimi-code/credentials/kimi-code.json"
        case .opencode, .opencodeGo: return "~/.local/share/opencode/auth.json"
        case .deepseek: return nil
        case .cursor: return "Cursor 的 state.vscdb 或钥匙串 cursor-access-token"
        }
    }
}

// MARK: - Snapshots

struct UsagePeriod: Identifiable, Equatable {
    var id: String
    var label: String?
    var percent: Double
    var resetsAt: Date?
    var spent: Double?
    var limit: Double?
    var currency: String?
    var note: String?
    /// Cursor reports sub-buckets (Auto / API) next to the overall spend. They
    /// are useful in the panel but would make the capsule noisy, so only the
    /// headline window is listed there.
    var inCapsule: Bool = true

    var name: String {
        if let label, !label.isEmpty { return label }
        switch id {
        case "rolling": return "5h"
        case "weekly": return "每周"
        case "monthly": return "每月"
        default: return id.hasPrefix("budget-") ? "预算" : id
        }
    }

    /// Very short label for the chips in the panel (Cursor's "总用量" would
    /// otherwise squeeze the row into two lines).
    var chipName: String {
        switch id {
        case "total": return "总"
        case "spend": return "额外"
        default: return shortName
        }
    }

    /// Compact label for the menu-bar capsule, where every window is listed.
    var shortName: String {
        if let label, !label.isEmpty { return label }
        switch id {
        case "rolling": return "5h"
        case "weekly": return "周"
        case "monthly": return "月"
        default: return id.hasPrefix("budget-") ? "预算" : id
        }
    }
}

struct BalanceItem: Identifiable, Equatable {
    var currency: String
    var total: Double?
    var granted: Double?
    var toppedUp: Double?
    var used: Double?
    var label: String?

    var id: String { (label ?? "") + "|" + currency }
}

struct AccountSnapshot: Equatable {
    var id: AccountID
    var kind: AccountKind
    var periods: [UsagePeriod] = []
    var items: [BalanceItem] = []
    var available: Bool? = nil
    var note: String? = nil
    var error: String? = nil
    var updatedAt: Date? = nil
    var loading: Bool = false
    var credentialLabel: String? = nil

    var worstPercent: Double { periods.map(\.percent).max() ?? 0 }

    var primaryPercent: Double? { periods.first?.percent }

    var primaryItem: BalanceItem? {
        items.first { $0.total != nil } ?? items.first
    }

    var summaryValue: String? {
        switch kind {
        case .usage:
            guard let p = primaryPercent else { return nil }
            return "\(Int(p.rounded()))%"
        case .balance:
            guard let item = primaryItem else { return nil }
            return Format.money(item.total, currency: item.currency)
        }
    }

    var statusText: String {
        if let error, !error.isEmpty { return error }
        if loading { return kind == .usage ? "正在查询套餐用量…" : "正在查询余额…" }
        switch kind {
        case .usage:
            guard let first = periods.first else { return "接口未返回用量窗口" }
            guard let reset = first.resetsAt else {
                return updatedAt.map { "更新于 " + Format.clock($0) } ?? ""
            }
            return "\(first.name) \(Format.reset(reset)) 重置"
        case .balance:
            if available == false { return "当前账户不可用" }
            return updatedAt.map { "更新于 " + Format.clock($0) } ?? ""
        }
    }

    /// colour used for the status dot / pill value; nil means neutral
    var accentKind: AccentKind {
        if error != nil { return .error }
        if periods.isEmpty && items.isEmpty { return .neutral }
        switch kind {
        case .usage:
            let p = worstPercent
            if p >= 95 { return .error }
            if p >= 80 { return .warning }
            return .success
        case .balance:
            return available == false ? .error : .accent
        }
    }
}

enum AccentKind {
    case success, warning, error, accent, neutral

    /// 已用百分比 -> 颜色：<80% 绿、80–95% 黄、≥95% 红
    static func usage(_ percent: Double) -> AccentKind {
        if percent >= 95 { return .error }
        if percent >= 80 { return .warning }
        return .success
    }
}

// MARK: - Config

struct AppConfig: Codable, Equatable {
    /// nil = pick automatically from the credentials found on this Mac
    var enabled: [String]? = nil
    /// Accounts already offered to the user; a provider that gains credentials
    /// later is enabled once, instead of staying hidden behind the saved list.
    var known: [String]? = nil
    var keys: [String: String] = [:]
    var org: String = ""

    func key(for id: AccountID) -> String {
        (keys[id.rawValue] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Formatting

enum Format {
    static func money(_ value: Double?, currency: String?) -> String {
        guard let value else { return "—" }
        let symbol: String
        switch (currency ?? "CNY").uppercased() {
        case "CNY": symbol = "¥"
        case "USD": symbol = "$"
        case "EUR": symbol = "€"
        case "GBP": symbol = "£"
        case "JPY": symbol = "JP¥"
        default: symbol = (currency ?? "CNY").uppercased() + " "
        }
        return symbol + String(format: "%.2f", value)
    }

    static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func reset(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M/d HH:mm"
        return f.string(from: date)
    }
}

// MARK: - JSON helpers

enum JSON {
    static func number(_ value: Any?) -> Double? {
        if value is NSNull { return nil }
        if let d = value as? Double { return d.isFinite ? d : nil }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue.isFinite ? n.doubleValue : nil }
        if let s = value as? String {
            let text = s.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { return nil }
            let filtered = text.filter { "0123456789.-".contains($0) }
            if let d = Double(filtered) { return d }
        }
        return nil
    }

    static func string(_ value: Any?) -> String? {
        guard let s = value as? String, !s.isEmpty else { return nil }
        return s
    }

    static func first(_ object: [String: Any], _ keys: [String]) -> Any? {
        for key in keys {
            if let value = object[key], !(value is NSNull) { return value }
        }
        return nil
    }

    static func clampPercent(_ value: Double) -> Double {
        min(100, max(0, value.isFinite ? value : 0))
    }

    static func date(_ value: Any?) -> Date? {
        guard let raw = value as? String else { return nil }
        return ISO.date(raw)
    }

    /// Cursor sends cycle boundaries as epoch milliseconds in a string.
    static func millisDate(_ value: Any?) -> Date? {
        guard let millis = number(value), millis > 0 else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }
}

enum ISO {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Some providers send microseconds, which ISO8601DateFormatter rejects.
    static func normalize(_ text: String) -> String {
        guard let dot = text.firstIndex(of: ".") else { return text }
        let rest = text[text.index(after: dot)...]
        let digits = rest.prefix { $0.isNumber }
        guard digits.count > 3 else { return text }
        let tail = rest.dropFirst(digits.count)
        return String(text[..<dot]) + "." + digits.prefix(3) + String(tail)
    }

    static func date(_ text: String) -> Date? {
        if let d = withFraction.date(from: text) { return d }
        let normalized = normalize(text)
        if let d = withFraction.date(from: normalized) { return d }
        if let d = plain.date(from: normalized) { return d }
        return nil
    }
}
