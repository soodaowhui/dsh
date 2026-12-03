import Foundation

/// One account's remote endpoint and its parser. Adding a provider is an entry
/// in `Providers.all` plus a parse function; the UI only knows the two result
/// shapes ("usage windows" and "balance items").
struct Provider {
    let id: AccountID
    let url: URL
    var method: String = "GET"
    var body: Data? = nil
    var orgHeader: String? = nil
    var extraHeaders: [String: String] = [:]
    let parse: (Any) -> AccountSnapshot

    func request(bearer: String, org: String?) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (name, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let orgHeader, let org, !org.isEmpty {
            request.setValue(org, forHTTPHeaderField: orgHeader)
        }
        return request
    }
}

enum Providers {
    /// A token read from another app's storage must never be forwarded to a
    /// different host, so redirects are refused outright.
    private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    /// Ephemeral session: quota data must never come from a cache, and it keeps
    /// the app from writing an on-disk network cache.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration, delegate: RedirectBlocker(), delegateQueue: nil)
    }()

    static func provider(for id: AccountID) -> Provider {
        switch id {
        case .kimiCoding:
            return Provider(
                id: id,
                url: URL(string: "https://api.kimi.com/coding/v1/usages")!,
                orgHeader: nil,
                parse: { Payloads.kimi($0) }
            )
        case .opencode:
            return Provider(
                id: id,
                url: URL(string: "https://opencode.ai/console/api/policies/current-budgets")!,
                orgHeader: "x-org-id",
                parse: { Payloads.openCodeBudgets($0) }
            )
        case .opencodeGo:
            return Provider(
                id: id,
                url: URL(string: "https://opencode.ai/zen/go/v1/usage")!,
                orgHeader: "x-opencode-org-id",
                parse: { Payloads.openCodeGo($0) }
            )
        case .deepseek:
            return Provider(
                id: id,
                url: URL(string: "https://api.deepseek.com/user/balance")!,
                orgHeader: nil,
                parse: { Payloads.deepSeek($0) }
            )
        case .cursor:
            // ConnectRPC unary call, the same one the Cursor editor makes.
            return Provider(
                id: id,
                url: URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage")!,
                method: "POST",
                body: Data("{}".utf8),
                extraHeaders: ["Connect-Protocol-Version": "1"],
                parse: { Payloads.cursor($0) }
            )
        }
    }

    struct FetchFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func fetch(
        account: AccountID,
        credential: String,
        org: String?,
        label: String?
    ) async -> AccountSnapshot {
        let provider = provider(for: account)
        var snapshot = AccountSnapshot(id: account, kind: account.kind, loading: true, credentialLabel: label)
        // Cursor 3.27+ encrypts the token in its local store; sending the blob
        // would just come back as 401, so say what is actually wrong.
        if account == .cursor, credential.hasPrefix("cursor-safe-storage:") {
            snapshot.loading = false
            snapshot.error = "这是 Cursor 加密后的令牌（cursor-safe-storage:v1），不能当 Bearer 用；请在设置里填 Cursor 的 access token（JWT，以 eyJ 开头）"
            return snapshot
        }
        do {
            let (data, response) = try await session.data(for: provider.request(bearer: credential, org: org))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                snapshot.loading = false
                snapshot.error = httpMessage(account: account, status: status)
                return snapshot
            }
            guard let payload = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                snapshot.loading = false
                snapshot.error = "上游返回的不是 JSON"
                return snapshot
            }
            var parsed = provider.parse(payload)
            parsed.loading = false
            parsed.updatedAt = Date()
            parsed.credentialLabel = label
            snapshot = parsed
            if parsed.periods.isEmpty && parsed.items.isEmpty {
                snapshot.error = "接口未返回可显示的数据"
            }
            return snapshot
        } catch let error as URLError where error.code == .timedOut {
            snapshot.loading = false
            snapshot.error = "\(account.title) 查询超时"
            return snapshot
        } catch {
            snapshot.loading = false
            snapshot.error = "\(account.title) 查询失败：\(error.localizedDescription)"
            return snapshot
        }
    }

    private static func httpMessage(account: AccountID, status: Int) -> String {
        switch status {
        case 401: return "\(account.title) 的凭据无效或未授权（401）"
        case 403: return "\(account.title) 拒绝访问（403）：该密钥可能没有此套餐，或工作区未开通"
        case 429: return "\(account.title) 请求过于频繁，请稍后再试（429）"
        default: return "\(account.title) 查询失败（\(status)）"
        }
    }
}

// MARK: - Parsers (same rules as the DSH plugin host)

enum Payloads {
    private static func ratioPeriod(id: String, raw: Any?) -> UsagePeriod? {
        guard let object = raw as? [String: Any],
              let ratio = JSON.number(object["used_ratio"] ?? object["usedRatio"])
        else { return nil }
        return UsagePeriod(
            id: id,
            label: nil,
            percent: JSON.clampPercent(ratio * 100),
            resetsAt: JSON.date(JSON.first(object, ["reset_time", "resetTime", "resetsAt"]))
        )
    }

    private static func laterDate(_ a: Date?, _ b: Date?) -> Date? {
        switch (a, b) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }

    static func kimi(_ payload: Any) -> AccountSnapshot {
        var snapshot = AccountSnapshot(id: .kimiCoding, kind: .usage)
        guard let root = payload as? [String: Any] else { return snapshot }

        var periods: [UsagePeriod] = []
        if let usages = root["usages"] as? [String: Any] {
            if let p = ratioPeriod(id: "rolling", raw: usages["limit_5h"]) { periods.append(p) }
            if let p = ratioPeriod(id: "weekly", raw: usages["limit_7d"]) { periods.append(p) }
            let monthTotal = ratioPeriod(id: "monthly", raw: usages["limit_month_total"])
            let monthCode = ratioPeriod(id: "monthly", raw: usages["limit_month_code"])
            if let monthTotal, let monthCode {
                var binding = monthTotal.percent >= monthCode.percent ? monthTotal : monthCode
                binding.resetsAt = laterDate(monthTotal.resetsAt, monthCode.resetsAt)
                periods.append(binding)
            } else if let one = monthTotal ?? monthCode {
                periods.append(one)
            }
        }

        if periods.isEmpty, let limits = root["limits"] as? [[String: Any]] {
            for entry in limits {
                guard let percent = percentFromCounts(entry) else { continue }
                let minutes = windowMinutes(entry["window"])
                var id = "rolling"
                if let minutes, minutes > 8 * 24 * 60 { id = "monthly" }
                else if let minutes, minutes > 6 * 60 { id = "weekly" }
                let detail = entry["detail"] as? [String: Any]
                periods.append(UsagePeriod(
                    id: id,
                    label: minutes.map(windowLabel),
                    percent: percent,
                    resetsAt: JSON.date(JSON.first(detail ?? [:], ["resetTime", "reset_time"]))
                ))
            }
            if let legacy = root["usage"] as? [String: Any], let percent = percentFromCounts(legacy) {
                periods.append(UsagePeriod(
                    id: "weekly",
                    label: nil,
                    percent: percent,
                    resetsAt: JSON.date(JSON.first(legacy, ["resetTime", "reset_time"]))
                ))
            }
        }

        snapshot.periods = dedupe(periods)
        return snapshot
    }

    private static func percentFromCounts(_ object: [String: Any]) -> Double? {
        let detail = (object["detail"] as? [String: Any]) ?? object
        guard let limit = JSON.number(JSON.first(detail, ["limit", "total", "quota"])), limit > 0 else { return nil }
        if let used = JSON.number(JSON.first(detail, ["used", "usage"])) {
            return JSON.clampPercent(used / limit * 100)
        }
        if let remaining = JSON.number(JSON.first(detail, ["remaining", "left"])) {
            return JSON.clampPercent((limit - remaining) / limit * 100)
        }
        return nil
    }

    private static func windowMinutes(_ raw: Any?) -> Double? {
        guard let window = raw as? [String: Any], let duration = JSON.number(window["duration"]), duration > 0 else {
            return nil
        }
        let unit = (JSON.string(window["timeUnit"]) ?? JSON.string(window["time_unit"]) ?? "").uppercased()
        if unit.contains("MINUTE") { return duration }
        if unit.contains("HOUR") { return duration * 60 }
        if unit.contains("DAY") { return duration * 24 * 60 }
        if unit.contains("WEEK") { return duration * 7 * 24 * 60 }
        return nil
    }

    private static func windowLabel(_ minutes: Double) -> String {
        if minutes < 60 { return "\(Int(minutes)) 分钟" }
        if minutes < 24 * 60 { return "\(Int((minutes / 60).rounded()))h" }
        return "\(Int((minutes / (24 * 60)).rounded()))天"
    }

    private static func dedupe(_ periods: [UsagePeriod]) -> [UsagePeriod] {
        var result: [UsagePeriod] = []
        for period in periods {
            if let index = result.firstIndex(where: { $0.id == period.id }) {
                if period.percent > result[index].percent { result[index] = period }
            } else {
                result.append(period)
            }
        }
        return result
    }

    static func openCodeGo(_ payload: Any) -> AccountSnapshot {
        var snapshot = AccountSnapshot(id: .opencodeGo, kind: .usage)
        guard let root = payload as? [String: Any] else { return snapshot }
        let usage = (root["usage"] as? [String: Any]) ?? root
        for id in ["rolling", "weekly", "monthly"] {
            guard let raw = usage[id] as? [String: Any], let percent = JSON.number(raw["percent"]) else { continue }
            snapshot.periods.append(UsagePeriod(
                id: id,
                label: nil,
                percent: JSON.clampPercent(percent),
                resetsAt: JSON.date(JSON.first(raw, ["resetsAt", "resets_at", "resetTime"]))
            ))
        }
        return snapshot
    }

    static func openCodeBudgets(_ payload: Any) -> AccountSnapshot {
        var snapshot = AccountSnapshot(id: .opencode, kind: .usage)
        snapshot.note = "OpenCode Zen 没有订阅窗口接口，这里显示 Console 预算（已用 / 上限）。"
        let list: [[String: Any]]
        if let array = payload as? [[String: Any]] {
            list = array
        } else if let root = payload as? [String: Any], let array = root["data"] as? [[String: Any]] {
            list = array
        } else if let root = payload as? [String: Any], let array = root["budgets"] as? [[String: Any]] {
            list = array
        } else {
            list = []
        }
        for raw in list {
            guard let limit = JSON.number(JSON.first(raw, ["limitDollars", "limit_dollars", "limit"])), limit > 0 else {
                continue
            }
            let spent = JSON.number(JSON.first(raw, ["spentDollars", "spent_dollars", "spent"])) ?? 0
            let models = (raw["models"] as? [[String: Any]]) ?? []
            let coverage = JSON.string(raw["coverage"]) ?? ""
            var label: String
            if coverage == "all" {
                label = "全部模型"
            } else if models.count == 1 {
                label = JSON.string(models[0]["name"]) ?? JSON.string(models[0]["modelID"]) ?? "指定模型"
            } else if models.count > 1 {
                label = "指定模型 · \(models.count) 个"
            } else {
                label = "指定模型"
            }
            if (raw["per"] as? String) == "each" { label += " · 每人" }
            snapshot.periods.append(UsagePeriod(
                id: "budget-\(snapshot.periods.count)",
                label: label,
                percent: JSON.clampPercent(spent / limit * 100),
                resetsAt: JSON.date(JSON.first(raw, ["resetsAt", "resets_at"])),
                spent: spent,
                limit: limit,
                currency: (JSON.string(raw["currency"]) ?? "USD").uppercased()
            ))
        }
        return snapshot
    }

    /// `aiserver.v1.DashboardService.GetCurrentPeriodUsage`:
    /// planUsage carries 0–100 percentages for the overall pool plus the Auto and
    /// API sub-buckets; spend numbers are in cents. The headline percentage is the
    /// one worth showing in the capsule, the sub-buckets go in the panel.
    static func cursor(_ payload: Any) -> AccountSnapshot {
        var snapshot = AccountSnapshot(id: .cursor, kind: .usage)
        guard let root = payload as? [String: Any] else { return snapshot }
        let plan = (root["planUsage"] as? [String: Any]) ?? [:]
        let reset = JSON.millisDate(root["billingCycleEnd"])
        let limitCents = JSON.number(plan["limit"])
        let spentCents = JSON.number(plan["totalSpend"])
        let hasLimit = (limitCents ?? 0) > 0

        func addPeriod(id: String, label: String, value: Any?, inCapsule: Bool) {
            guard let raw = JSON.number(value) else { return }
            snapshot.periods.append(UsagePeriod(
                id: id,
                label: label,
                percent: JSON.clampPercent(raw),
                resetsAt: reset,
                spent: hasLimit ? (spentCents ?? 0) / 100 : nil,
                limit: hasLimit ? (limitCents ?? 0) / 100 : nil,
                currency: "USD",
                inCapsule: inCapsule
            ))
        }

        addPeriod(id: "total", label: "总用量", value: plan["totalPercentUsed"], inCapsule: true)
        if snapshot.periods.isEmpty {
            addPeriod(id: "total", label: "总用量", value: plan["apiPercentUsed"], inCapsule: true)
        }
        addPeriod(id: "auto", label: "Auto", value: plan["autoPercentUsed"], inCapsule: false)
        addPeriod(id: "api", label: "API", value: plan["apiPercentUsed"], inCapsule: false)

        // Extra usage-based spend, when the account has a cap for it.
        if let spend = root["spendLimitUsage"] as? [String: Any],
           let overallLimit = JSON.number(spend["overallLimit"]), overallLimit > 0 {
            let remaining = JSON.number(spend["overallRemaining"]) ?? 0
            snapshot.periods.append(UsagePeriod(
                id: "spend",
                label: "额外用量",
                percent: JSON.clampPercent((overallLimit - remaining) / overallLimit * 100),
                resetsAt: reset,
                spent: (overallLimit - remaining) / 100,
                limit: overallLimit / 100,
                currency: "USD",
                inCapsule: false
            ))
        }

        if let message = JSON.string(root["autoModelSelectedDisplayMessage"]) {
            snapshot.note = message
        }
        return snapshot
    }

    static func deepSeek(_ payload: Any) -> AccountSnapshot {
        var snapshot = AccountSnapshot(id: .deepseek, kind: .balance)
        guard let root = payload as? [String: Any] else { return snapshot }
        let data = (root["data"] as? [String: Any]) ?? root
        var infos = root["balance_infos"] as? [[String: Any]]
        if infos == nil { infos = data["balance_infos"] as? [[String: Any]] }
        if infos == nil {
            if JSON.first(data, ["total_balance", "balance", "total"]) != nil { infos = [data] }
        }
        for raw in infos ?? [] {
            let total = JSON.number(JSON.first(raw, ["total_balance", "total", "balance", "amount", "available_balance"]))
            let granted = JSON.number(JSON.first(raw, ["granted_balance", "granted", "free_balance", "free", "gift_balance"]))
            let toppedUp = JSON.number(JSON.first(raw, ["topped_up_balance", "topped_up", "paid_balance", "recharge_balance", "top_up_balance"]))
            if total == nil && granted == nil && toppedUp == nil { continue }
            snapshot.items.append(BalanceItem(
                currency: (JSON.string(raw["currency"]) ?? JSON.string(raw["currency_code"]) ?? "CNY").uppercased(),
                total: total,
                granted: granted,
                toppedUp: toppedUp,
                used: JSON.number(JSON.first(raw, ["used", "used_balance"])),
                label: JSON.string(raw["label"])
            ))
        }
        let available = JSON.first(root, ["is_available"]) ?? JSON.first(data, ["is_available"])
        snapshot.available = available as? Bool
        return snapshot
    }
}
