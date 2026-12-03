import SwiftUI
import AppKit

extension AccentKind {
    var color: Color {
        switch self {
        case .success: return Palette.swiftSuccess
        case .warning: return Palette.swiftWarning
        case .error: return Palette.swiftError
        case .accent: return Palette.swiftAccent
        case .neutral: return Color.secondary
        }
    }
}

private let labelFont = Font.system(size: 11, weight: .semibold)
private let bodyFont = Font.system(size: 11)
private let tinyFont = Font.system(size: 10)

// MARK: - Tappable pieces
//
// Menus and popovers are rendered with plain views + tap gestures instead of
// AppKit-backed controls (Button/Toggle/Picker): it keeps the popover visually
// identical when rendered off-screen for verification, and behaves the same for
// the user.

struct GlyphTap: View {
    let symbol: String
    let fallback: String
    let help: String
    let disabled: Bool
    let action: () -> Void

    init(symbol: String, fallback: String, help: String, disabled: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.fallback = fallback
        self.help = help
        self.disabled = disabled
        self.action = action
    }

    var body: some View {
        Group {
            if NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium))
            } else {
                Text(fallback).font(.system(size: 10, weight: .medium))
            }
        }
        .foregroundStyle(disabled ? Color.secondary.opacity(0.4) : Color.secondary)
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture {
            if !disabled { action() }
        }
        .help(help)
        .accessibilityAddTraits(.isButton)
    }
}

struct TextTap: View {
    let text: String
    var tint: Color = .secondary
    var help: String = ""
    let action: () -> Void

    var body: some View {
        Text(text)
            .font(bodyFont.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.10)))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .help(help)
            .accessibilityAddTraits(.isButton)
    }
}

struct ChipTap: View {
    let text: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            SymbolOrText(name: on ? "checkmark" : "plus", fallback: on ? "✓" : "+")
                .font(.system(size: 8, weight: .bold))
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(on ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05)))
        .overlay(Capsule().stroke(on ? Color.accentColor.opacity(0.4) : Color.primary.opacity(0.12), lineWidth: 1))
        .foregroundStyle(on ? Color.accentColor : Color.secondary)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityAddTraits(.isButton)
    }
}

struct SymbolOrText: View {
    let name: String
    let fallback: String

    var body: some View {
        if NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            Image(systemName: name)
        } else {
            Text(fallback).font(.system(size: 10, weight: .medium))
        }
    }
}

// MARK: - Panel

struct PanelView: View {
    @EnvironmentObject private var store: QuotaStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if store.showSettings {
                SettingsView()
            } else {
                accounts
            }
            Divider()
            footer
        }
        .frame(width: 360)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.overallAccent.color)
                        .frame(width: 8, height: 8)
                    Text("账户额度")
                        .font(labelFont)
                        .tracking(0.7)
                        .foregroundStyle(.secondary)
                    if store.refreshing {
                        Text("刷新中")
                            .font(tinyFont)
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(store.updatedText)
                    .font(bodyFont)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            GlyphTap(symbol: "arrow.clockwise", fallback: "刷新", help: "立即刷新", disabled: store.refreshing) {
                Task { await store.refresh(force: true) }
            }
            GlyphTap(
                symbol: store.showSettings ? "gearshape.fill" : "gearshape",
                fallback: "设置",
                help: "设置账户与密钥"
            ) {
                store.showSettings.toggle()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var accounts: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.enabledIDs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("尚未选择账户")
                        .font(labelFont)
                        .foregroundStyle(.secondary)
                    Text("点右上角齿轮勾选 Kimi For Coding、OpenCode、OpenCode Go 或 DeepSeek；已配置凭据的账户会自动出现。")
                        .font(bodyFont)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
            } else {
                ForEach(Array(store.enabledIDs.enumerated()), id: \.element) { index, id in
                    if index > 0 { Divider().padding(.leading, 14) }
                    AccountSection(
                        snapshot: store.snapshots[id] ?? AccountSnapshot(id: id, kind: id.kind, loading: true)
                    )
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("每 30 分钟自动刷新 · 数据来自厂商官方接口")
                .font(tinyFont)
                .foregroundStyle(.tertiary)
            Spacer(minLength: 8)
            TextTap(text: "退出", tint: .secondary) { NSApp.terminate(nil) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

// MARK: - One account

struct AccountSection: View {
    let snapshot: AccountSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Title row: status dot + name (+ the balance amount on the right).
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(snapshot.accentKind.color)
                    .frame(width: 8, height: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                Text(snapshot.id.title)
                    .font(labelFont)
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if snapshot.loading {
                    Text("查询中").font(tinyFont).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                if snapshot.kind == .balance {
                    Text(snapshot.summaryValue ?? "—")
                        .font(.system(size: 21, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(snapshot.accentKind.color)
                }
            }

            Text(snapshot.statusText)
                .font(bodyFont)
                .foregroundStyle(snapshot.error == nil ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)

            if snapshot.kind == .usage {
                PeriodChips(periods: Array(snapshot.periods.prefix(4)))
                    .padding(.top, 1)
                if snapshot.periods.count > 4 {
                    Text("另有 \(snapshot.periods.count - 4) 个预算窗口未显示")
                        .font(tinyFont)
                        .foregroundStyle(.tertiary)
                }
            }

            if snapshot.kind == .usage, !snapshot.periods.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(snapshot.periods) { period in
                        PeriodBar(period: period)
                    }
                }
            }

            if let note = snapshot.note {
                Text(note)
                    .font(tinyFont)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct PeriodChips: View {
    let periods: [UsagePeriod]

    private var visible: [UsagePeriod] { Array(periods.prefix(3)) }
    private var overflow: Int { max(0, periods.count - 3) }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(visible) { period in
                Chip(period: period)
            }
            if overflow > 0 {
                Text("+\(overflow)")
                    .font(tinyFont.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
        }
    }
}

struct Chip: View {
    let period: UsagePeriod

    private var color: Color { Palette.swiftUsage(period.percent) }

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 4, height: 4)
            Text(period.chipName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(color.opacity(0.85))
                .lineLimit(1)
                .fixedSize()
            Text(Format.percent(period.percent))
                .font(.system(size: 11, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(color)
                .fixedSize()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().stroke(color.opacity(0.25), lineWidth: 1))
        .help(tooltip)
    }

    private var tooltip: String {
        var text = "\(period.name) 已用 \(Format.percent(period.percent))"
        if let spent = period.spent, let limit = period.limit {
            text += " · \(Format.money(spent, currency: period.currency)) / \(Format.money(limit, currency: period.currency))"
        }
        if let reset = period.resetsAt {
            text += " · \(Format.reset(reset)) 重置"
        }
        return text
    }
}

struct PeriodBar: View {
    let period: UsagePeriod

    private var color: Color { Palette.swiftUsage(period.percent) }

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Text(period.name)
                    .font(tinyFont)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                if let reset = period.resetsAt {
                    Text("\(Format.reset(reset)) 重置")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
                Text(Format.percent(period.percent))
                    .font(tinyFont.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .frame(minWidth: 30, alignment: .trailing)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.15))
                    Capsule()
                        .fill(color)
                        .frame(width: max(3, geometry.size.width * min(1, max(0, period.percent / 100))))
                }
            }
            .frame(height: 4)
            if let spent = period.spent, let limit = period.limit {
                HStack {
                    Text("已用 \(Format.money(spent, currency: period.currency)) / \(Format.money(limit, currency: period.currency))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject private var store: QuotaStore
    @State private var account: AccountID = .kimiCoding
    @State private var key: String = ""
    @State private var org: String = ""
    @State private var loadedFor: AccountID? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("显示哪些账户")
                .font(labelFont)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(AccountID.allCases) { id in
                    ChipTap(text: id.short, on: store.enabledIDs.contains(id)) {
                        store.setEnabled(id, !store.enabledIDs.contains(id))
                    }
                }
            }

            Divider()

            Text("编辑账户")
                .font(labelFont)
                .foregroundStyle(.secondary)
            HStack(spacing: 5) {
                ForEach(AccountID.allCases) { id in
                    let selected = account == id
                    Text(id.short)
                        .font(.system(size: 11, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(selected ? Color.accentColor.opacity(0.12) : Color.clear)
                        )
                        .overlay(
                            Capsule().stroke(selected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.10), lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture { account = id }
                        .accessibilityAddTraits(.isButton)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("API Key（可选，留空则用 DSH 凭据 / 环境变量 / CLI 登录）")
                    .font(tinyFont)
                    .foregroundStyle(.tertiary)
                SecureField("sk-…", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .font(bodyFont)
            }

            if account == .opencode || account == .opencodeGo {
                VStack(alignment: .leading, spacing: 4) {
                    Text("组织 ID（可选，x-org-id）")
                        .font(tinyFont)
                        .foregroundStyle(.tertiary)
                    TextField("wrk_…", text: $org)
                        .textFieldStyle(.roundedBorder)
                        .font(bodyFont)
                }
            }

            Text(hint)
                .font(tinyFont)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                if !(store.config.keys[account.rawValue] ?? "").isEmpty {
                    TextTap(text: "清除本地 Key", tint: .red) {
                        store.clearLocalKey(account: account)
                        key = ""
                    }
                }
                Spacer()
                TextTap(text: "保存并刷新", tint: .accentColor) {
                    store.saveSettings(account: account, key: key, org: org)
                    key = ""
                    loadedFor = nil
                }
            }
        }
        .padding(14)
        .onAppear { load() }
        .onChange(of: account) { _ in load() }
    }

    private var hint: String {
        let refs = account.credentialRefs.joined(separator: " / ")
        switch account {
        case .kimiCoding:
            return "查询 \(account.endpoint) 的 5 小时 / 每月额度。凭据顺序：本机设置 → DSH \(refs) → 环境变量 → Kimi CLI 登录（\(account.cliHint ?? "")，过期会自动续期并写回）。"
        case .opencode:
            return "OpenCode Zen 没有订阅窗口接口，这里读取 Console 预算（\(account.endpoint)），按已用金额 / 上限显示。凭据顺序：本机设置 → DSH \(refs) → 环境变量 → OpenCode CLI 登录。"
        case .opencodeGo:
            return "查询 \(account.endpoint) 的 5h / 每周 / 每月三个窗口。凭据顺序：本机设置 → DSH \(refs) → 环境变量 → OpenCode CLI 登录。"
        case .deepseek:
            return "查询 \(account.endpoint) 的账户余额。凭据顺序：本机设置 → DSH \(refs) → 环境变量。"
        case .cursor:
            return "读取 Cursor 的当期用量（\(account.endpoint)）：胶囊显示总用量，面板里另有 Auto / API 分桶与额外用量。凭据顺序：本机设置 → 环境变量 \(refs) → Cursor 本地登录（\(account.cliHint ?? "")，只读打开）。"
        }
    }

    private func load() {
        guard loadedFor != account else { return }
        key = store.config.keys[account.rawValue] ?? ""
        org = store.config.org
        loadedFor = account
    }
}
