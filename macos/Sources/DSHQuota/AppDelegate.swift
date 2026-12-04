import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = QuotaStore()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var appearanceObservation: NSKeyValueObservation?
    private var lastAppearanceName: NSAppearance.Name?
    private var updatingPill = false
    private let hover = MenuBarHover()
    private var trackingArea: NSTrackingArea?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        AppLog.prepare()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "DSH 额度 · 点击展开"
        }
        statusItem = item

        // Pointer tracking on the status button drives icon <-> capsule.
        if let button = item.button {
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            button.addTrackingArea(area)
            trackingArea = area
        }
        hover.pointerInside = { [weak self] in self?.pointerInsideStatusItem() ?? false }
        hover.keepExpanded = { [weak self] in self?.popover?.isShown ?? false }
        hover.onChange = { [weak self] in
            guard let self else { return }
            self.updatePill()
            AppLog.write("menu bar item \(self.hover.expanded ? "expanded" : "collapsed")")
        }

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let host = NSHostingController(rootView: PanelView().environmentObject(store))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        self.popover = popover

        // The menu bar tints itself from the wallpaper, so redraw whenever the
        // button's own appearance actually changes. Assigning `button.image`
        // can itself nudge the appearance KVO, hence the re-entrancy guard.
        appearanceObservation = item.button?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            guard let self else { return }
            Task { @MainActor in
                guard let button = self.statusItem?.button else { return }
                if self.lastAppearanceName == button.effectiveAppearance.name { return }
                AppLog.write("menu bar appearance changed to \(button.effectiveAppearance.name.rawValue)")
                self.updatePill()
            }
        }

        store.onChange = { [weak self] in self?.updatePill() }
        store.start()
        updatePill()

        if let image = statusItem?.button?.image {
            AppLog.write("status item ready, item \(Int(image.size.width))x\(Int(image.size.height))")
        } else {
            AppLog.write("status item MISSING image")
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self else { return }
            let accounts = self.store.enabledIDs.map(\.rawValue).joined(separator: ",")
            let values = self.store.pillItems.map(\.spoken).joined(separator: " | ")
            AppLog.write("first refresh: accounts=[\(accounts)] values=[\(values)]")
            if let image = self.statusItem?.button?.image {
                AppLog.write("menu bar item \(Int(image.size.width))x\(Int(image.size.height))")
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

    @objc(mouseEntered:) private func statusItemMouseEntered(_ event: NSEvent) {
        hover.pointerEntered()
    }

    @objc(mouseExited:) private func statusItemMouseExited(_ event: NSEvent) {
        hover.pointerExited()
    }

    /// The pointer position in the status button's own coordinates.
    private func pointerInsideStatusItem() -> Bool {
        guard let button = statusItem?.button, let window = button.window else { return false }
        let point = button.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return button.bounds.contains(point)
    }

    @objc private func appearanceChanged() {
        updatePill()
    }

    private func updatePill() {
        guard let button = statusItem?.button, !updatingPill else { return }
        updatingPill = true
        defer { updatingPill = false }
        let appearance = button.effectiveAppearance
        lastAppearanceName = appearance.name
        let image = hover.expanded
            ? PillRenderer.capsule(for: store, appearance: appearance)
            : PillRenderer.icon(for: store, appearance: appearance)
        button.image = image
        button.toolTip = store.pillTooltip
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

extension AppDelegate {
    func popoverDidClose(_ notification: Notification) {
        hover.recheck()
    }
}
