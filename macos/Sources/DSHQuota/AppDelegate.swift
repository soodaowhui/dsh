import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = QuotaStore()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var appearanceObservation: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "DSH 额度 · 点击展开"
        }
        statusItem = item

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        let host = NSHostingController(rootView: PanelView().environmentObject(store))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        self.popover = popover

        // The menu bar tints itself from the wallpaper, so redraw whenever the
        // button's own appearance changes (light/dark menu bar).
        appearanceObservation = item.button?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            guard let self else { return }
            Task { @MainActor in
                self.updatePill()
            }
        }

        store.onChange = { [weak self] in self?.updatePill() }
        store.start()
        updatePill()

        if let image = statusItem?.button?.image {
            AppLog.write("status item ready, capsule \(Int(image.size.width))x\(Int(image.size.height))")
        } else {
            AppLog.write("status item MISSING image")
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self else { return }
            let accounts = self.store.enabledIDs.map(\.rawValue).joined(separator: ",")
            let values = self.store.pillItems.map { "\($0.short)=\($0.value)" }.joined(separator: " ")
            AppLog.write("first refresh: accounts=[\(accounts)] values=[\(values)]")
            if let image = self.statusItem?.button?.image {
                AppLog.write("capsule now \(Int(image.size.width))x\(Int(image.size.height))")
            }
        }

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(appearanceChanged),
            name: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func appearanceChanged() {
        updatePill()
    }

    private func updatePill() {
        guard let button = statusItem?.button else { return }
        let appearance = button.effectiveAppearance
        button.image = PillRenderer.image(for: store, appearance: appearance)
        let values = store.pillItems.map { "\($0.short)=\($0.value)" }.joined(separator: " ")
        let family = appearance.bestMatch(from: [.aqua, .darkAqua])?.rawValue ?? "unknown"
        AppLog.write("capsule appearance=\(appearance.name.rawValue) family=\(family) size=\(Int(button.image?.size.width ?? 0))x18 values=[\(values)]")
    }

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem?.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showMenu() {
        guard let button = statusItem?.button else { return }
        let menu = NSMenu()
        let refresh = NSMenuItem(title: "立即刷新", action: #selector(menuRefresh), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)
        let settings = NSMenuItem(title: "设置…", action: #selector(menuSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func menuRefresh() {
        Task { await store.refresh(force: true) }
    }

    @objc private func menuSettings() {
        store.showSettings = true
        if let popover, !popover.isShown { togglePopover() }
    }
}
