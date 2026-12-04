import Foundation
import AppKit
import Combine

enum ConfigFile {
    static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DSHQuota", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("config.json")
    }

    static func load() -> AppConfig {
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(AppConfig.self, from: data)
        else { return AppConfig() }
        return config
    }

    static func save(_ config: AppConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        do {
            try data.write(to: url, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            NSLog("DSHQuota: cannot save config: \(error.localizedDescription)")
        }
    }
}

@MainActor
final class QuotaStore: ObservableObject {
    @Published private(set) var snapshots: [AccountID: AccountSnapshot] = [:]
    @Published private(set) var refreshing = false
    @Published private(set) var updatedAt: Date?
    @Published private(set) var available: Set<AccountID> = []
    @Published private(set) var config: AppConfig = ConfigFile.load()
    @Published var showSettings = false {
        didSet { onChange?() }
    }

    private let credentials = CredentialStore()
    private var timer: Timer?
    private var bootstrapped = false

    /// Called whenever something the menu-bar capsule shows has changed.
    var onChange: (() -> Void)?

    var enabledIDs: [AccountID] {
        if let list = config.enabled {
            let set = Set(list)
            return AccountID.allCases.filter { set.contains($0.rawValue) }
        }
        return AccountID.allCases.filter { available.contains($0) }
    }

    var overallAccent: AccentKind {
        let enabled = enabledIDs.compactMap { snapshots[$0] }
        if enabled.isEmpty { return .neutral }
        if enabled.contains(where: { $0.error != nil }) { return .error }
        if enabled.contains(where: { $0.loading }) { return .warning }
        let usage = enabled.filter { $0.kind == .usage }
        if usage.isEmpty { return .success }
        if usage.contains(where: { $0.worstPercent >= 95 }) { return .error }
        if usage.contains(where: { $0.worstPercent >= 80 }) { return .warning }
        return .success
    }

    /// Colour of the small menu-bar ring: any account running low turns it
    /// amber (>=80% used) or red (>=95%). A failed lookup is "unknown", not
    /// "empty", so it gets the neutral colour instead of red.
    var menuBarAccent: AccentKind {
        let accounts = enabledIDs.compactMap { snapshots[$0] }
        guard !accounts.isEmpty else { return .neutral }
        let usage = accounts.filter { $0.kind == .usage && $0.error == nil }
        if usage.contains(where: { $0.worstPercent >= 95 }) { return .error }
        if usage.contains(where: { $0.worstPercent >= 80 }) { return .warning }
        if accounts.contains(where: { $0.error != nil || $0.loading }) { return .neutral }
        return .success
    }

    /// Highest "used" percentage across the enabled usage accounts, for the ring.
    var worstUsagePercent: Double {
        enabledIDs.compactMap { snapshots[$0] }
            .filter { $0.kind == .usage && $0.error == nil }
            .map(\.worstPercent)
            .max() ?? 0
    }

    var updatedText: String {
        guard let updatedAt else { return "尚未刷新" }
        return "更新于 " + Format.clock(updatedAt)
    }

    /// The menu-bar capsule lists every window an account reported, so Kimi
    /// shows 5h + 周 while OpenCode Go shows 5h + 周 + 月.
    struct PillSegment: Identifiable {
        let id: String
        let label: String?
        let text: String
        let accent: AccentKind

        var spoken: String {
            label.map { "\($0) \(text)" } ?? text
        }
    }

    struct PillItem: Identifiable {
        let id: String
        let short: String
        let segments: [PillSegment]

        var spoken: String { short + " " + segments.map(\.spoken).joined(separator: "  ") }
    }

    var pillItems: [PillItem] {
        enabledIDs.map { id in
            let snapshot = snapshots[id]
            switch snapshot?.kind ?? id.kind {
            case .usage:
                let periods = snapshot?.periods ?? []
                if periods.isEmpty {
                    let text = snapshot?.error != nil ? "—" : "…"
                    return PillItem(id: id.rawValue, short: id.capsuleName, segments: [
                        PillSegment(id: id.rawValue + "-empty", label: nil, text: text, accent: .neutral),
                    ])
                }
                let capsulePeriods = periods.filter(\.inCapsule)
                return PillItem(
                    id: id.rawValue,
                    short: id.capsuleName,
                    segments: (capsulePeriods.isEmpty ? periods : capsulePeriods).map { period in
                        PillSegment(
                            id: id.rawValue + "-" + period.id,
                            label: period.shortName,
                            text: Format.percent(period.percent),
                            accent: .usage(period.percent)
                        )
                    }
                )
            case .balance:
                let text = snapshot?.primaryItem.map { Format.money($0.total, currency: $0.currency) }
                    ?? (snapshot?.error != nil ? "—" : "…")
                let accent: AccentKind = snapshot?.available == false ? .error
                    : (snapshot?.error != nil ? .error : .accent)
                return PillItem(id: id.rawValue, short: id.capsuleName, segments: [
                    PillSegment(id: id.rawValue + "-balance", label: nil, text: text, accent: accent),
                ])
            }
        }
    }

    /// Multi-line tooltip on the status button: every window with its reset time.
    var pillTooltip: String {
        var lines: [String] = []
        for id in enabledIDs {
            let snapshot = snapshots[id]
            var parts: [String] = []
            switch snapshot?.kind ?? id.kind {
            case .usage:
                for period in snapshot?.periods ?? [] {
                    var part = "\(period.shortName) 已用 \(Format.percent(period.percent))"
                    if let reset = period.resetsAt { part += "，\(Format.reset(reset)) 重置" }
                    parts.append(part)
                }
                if parts.isEmpty { parts.append(snapshot?.error ?? "查询中…") }
            case .balance:
                if let item = snapshot?.primaryItem {
                    parts.append(Format.money(item.total, currency: item.currency))
                } else {
                    parts.append(snapshot?.error ?? "查询中…")
                }
            }
            lines.append(id.title + "：" + parts.joined(separator: " · "))
        }
        if lines.isEmpty { return "DSH 额度" }
        return lines.joined(separator: "\n")
    }

    func start() {
        guard !bootstrapped else { return }
        bootstrapped = true
        Task { [weak self] in
            await self?.bootstrap()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                await self.refresh(force: false)
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.onChange?() }
        }
    }

    func bootstrap() async {
        await detectAvailability()
        rememberKnownAccounts()
        await refresh(force: false)
    }

    /// A provider that gains credentials after the account list was saved is a
    /// newcomer: enable it once and remember it, so turning it off later sticks.
    private func rememberKnownAccounts() {
        var next = config
        let availableIDs = available.map(\.rawValue)
        var known = Set(next.known ?? [])
        let newcomers = Set(availableIDs).subtracting(known)
        known.formUnion(availableIDs)
        known.formUnion(next.enabled ?? [])
        next.known = AccountID.allCases.map(\.rawValue).filter { known.contains($0) }
        if let explicit = next.enabled, !newcomers.isEmpty {
            var enabled = Set(explicit)
            enabled.formUnion(newcomers)
            next.enabled = AccountID.allCases.map(\.rawValue).filter { enabled.contains($0) }
        }
        guard next != config else { return }
        config = next
        ConfigFile.save(next)
    }

    private func detectAvailability() async {
        let cfg = config
        let store = credentials
        var found: Set<AccountID> = []
        await withTaskGroup(of: (AccountID, Bool).self) { group in
            for id in AccountID.allCases {
                group.addTask {
                    let credential = await store.credential(for: id, config: cfg)
                    return (id, credential != nil)
                }
            }
            for await (id, ok) in group where ok {
                found.insert(id)
            }
        }
        available = found
    }

    func refresh(force: Bool) async {
        guard !refreshing else { return }
        let ids = enabledIDs
        guard !ids.isEmpty else {
            snapshots = [:]
            onChange?()
            return
        }
        refreshing = true
        onChange?()

        var pending = snapshots
        for id in ids {
            var snapshot = pending[id] ?? AccountSnapshot(id: id, kind: id.kind)
            if snapshot.updatedAt == nil { snapshot.loading = true }
            pending[id] = snapshot
        }
        snapshots = pending

        let cfg = config
        let store = credentials
        let org = await store.organization(config: cfg)

        await withTaskGroup(of: AccountSnapshot.self) { group in
            for id in ids {
                group.addTask {
                    guard let credential = await store.credential(for: id, config: cfg) else {
                        var snapshot = AccountSnapshot(id: id, kind: id.kind)
                        snapshot.error = id.missingCredentialHint
                        return snapshot
                    }
                    return await Providers.fetch(
                        account: id,
                        credential: credential.value,
                        org: org,
                        label: credential.label
                    )
                }
            }
            for await snapshot in group {
                snapshots[snapshot.id] = snapshot
            }
        }

        updatedAt = Date()
        refreshing = false
        onChange?()
    }

    // MARK: - settings

    func setEnabled(_ id: AccountID, _ enabled: Bool) {
        var list = enabledIDs
        if enabled {
            if !list.contains(id) { list.append(id) }
        } else {
            list.removeAll { $0 == id }
        }
        let ordered = AccountID.allCases.filter { list.contains($0) }
        config.enabled = ordered.map(\.rawValue)
        ConfigFile.save(config)
        Task { await refresh(force: true) }
    }

    func saveSettings(account: AccountID, key: String, org: String) {
        var next = config
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            next.keys.removeValue(forKey: account.rawValue)
        } else {
            next.keys[account.rawValue] = trimmed
        }
        next.org = org.trimmingCharacters(in: .whitespacesAndNewlines)
        var enabled = enabledIDs
        if !enabled.contains(account) { enabled.append(account) }
        next.enabled = AccountID.allCases.filter { enabled.contains($0) }.map(\.rawValue)
        config = next
        ConfigFile.save(next)
        Task {
            await detectAvailability()
            await refresh(force: true)
        }
    }

    func clearLocalKey(account: AccountID) {
        var next = config
        next.keys.removeValue(forKey: account.rawValue)
        config = next
        ConfigFile.save(next)
        Task {
            await detectAvailability()
            await refresh(force: true)
        }
    }
}
