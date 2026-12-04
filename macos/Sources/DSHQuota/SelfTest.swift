import AppKit
import SwiftUI

/// Developer helpers used to verify the app without opening a window:
///   DSHQuota --selftest          print what every account resolves to
///   DSHQuota --render <dir>      render the panel, the settings view and the capsule to PNG
enum SelfTest {
    @MainActor
    private static func makeStore() async -> QuotaStore {
        let store = QuotaStore()
        await store.bootstrap()
        return store
    }

    /// Exercises the icon <-> capsule decisions without a mouse.
    @MainActor
    static func hoverTest() -> String {
        let hover = MenuBarHover()
        var inside = false
        var keep = false
        var changes = 0
        hover.pointerInside = { inside }
        hover.keepExpanded = { keep }
        hover.onChange = { changes += 1 }

        hover.evaluate(true)
        let ignoreOutside = !hover.expanded

        inside = true
        hover.evaluate(true)
        let expandsInside = hover.expanded

        inside = false
        keep = true
        hover.evaluate(false)
        let staysWhilePanelOpen = hover.expanded

        keep = false
        hover.evaluate(false)
        let collapsesOutside = !hover.expanded

        let all = ignoreOutside && expandsInside && staysWhilePanelOpen && collapsesOutside
        return [
            "ignore expand while pointer outside: \(ignoreOutside)",
            "expand when pointer inside: \(expandsInside)",
            "stay expanded while panel open: \(staysWhilePanelOpen)",
            "collapse when outside and panel closed: \(collapsesOutside)",
            "state changes: \(changes)",
            all ? "HOVER CHECKS PASSED" : "HOVER CHECKS FAILED",
        ].joined(separator: "\n")
    }

    /// Which credential each account resolves to (labels only, never values).
    @MainActor
    static func credentialReport() async -> String {
        let store = CredentialStore()
        let config = ConfigFile.load()
        var lines: [String] = []
        for id in AccountID.allCases {
            let credential = await store.credential(for: id, config: config)
            lines.append("\(id.rawValue): " + (credential.map { "\($0.label) (len \($0.value.count))" } ?? "nil"))
        }
        return lines.joined(separator: "\n")
    }

    @MainActor
    static func dump() async -> String {
        let store = await makeStore()
        var lines: [String] = []
        lines.append("available: " + (store.available.map(\.rawValue).sorted().joined(separator: ", ")))
        lines.append("enabled: " + (store.enabledIDs.map(\.rawValue).joined(separator: ", ")))
        for id in store.enabledIDs {
            guard let snapshot = store.snapshots[id] else {
                lines.append("\(id.rawValue): <no snapshot>")
                continue
            }
            var line = "\(id.rawValue): "
            if let error = snapshot.error {
                line += "ERROR " + error
            } else if snapshot.kind == .usage {
                line += snapshot.periods.map { "\($0.name)=\(Int($0.percent.rounded()))%" }.joined(separator: " ")
                line += "  [" + (snapshot.credentialLabel ?? "?") + "]"
            } else {
                line += snapshot.items.map {
                    "\($0.currency) total=\($0.total.map { String(format: "%.2f", $0) } ?? "-")"
                }.joined(separator: " ")
                line += "  available=\(snapshot.available.map(String.init) ?? "?")"
                line += "  [" + (snapshot.credentialLabel ?? "?") + "]"
            }
            lines.append(line)
        }
        if store.enabledIDs.isEmpty {
            lines.append("no accounts enabled (no credentials found)")
        }
        return lines.joined(separator: "\n")
    }

    @MainActor
    static func render(to directory: String) async -> String {
        let store = await makeStore()
        let directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var written: [String] = []

        if let image = renderImage(PanelView().environmentObject(store)),
           write(image, to: directoryURL.appendingPathComponent("panel.png")) {
            written.append("panel.png")
        }

        store.showSettings = true
        if let image = renderImage(PanelView().environmentObject(store)),
           write(image, to: directoryURL.appendingPathComponent("panel-settings.png")) {
            written.append("panel-settings.png")
        }
        store.showSettings = false

        let pill = PillRenderer.capsule(for: store, appearance: NSAppearance(named: .aqua))
        if write(pill, to: directoryURL.appendingPathComponent("pill.png")) {
            written.append("pill.png")
        }

        // The menu bar can be light or dark regardless of the system appearance,
        // so both variants are rendered on a simulated menu bar background.
        for variant in ["light", "dark"] {
            let appearanceName: NSAppearance.Name = variant == "light" ? .aqua : .darkAqua
            let appearance = NSAppearance(named: appearanceName)!
            let pillImage = PillRenderer.capsule(for: store, appearance: appearance)
            let background: NSColor = variant == "light"
                ? NSColor(srgbRed: 0.953, green: 0.953, blue: 0.961, alpha: 1)
                : NSColor(srgbRed: 0.113, green: 0.137, blue: 0.176, alpha: 1)
            let canvas = NSImage(
                size: NSSize(width: pillImage.size.width + 28, height: 34),
                flipped: false
            ) { rect in
                background.setFill()
                rect.fill()
                pillImage.draw(in: NSRect(x: 14, y: (rect.height - pillImage.size.height) / 2, width: pillImage.size.width, height: pillImage.size.height))
                return true
            }
            if write(canvas, to: directoryURL.appendingPathComponent("pill-on-\(variant).png")) {
                written.append("pill-on-\(variant).png")
            }

            let iconSize: CGFloat = 54
            let icon = PillRenderer.icon(for: store, appearance: appearance, size: iconSize)
            let iconCanvas = NSImage(
                size: NSSize(width: iconSize + 28, height: iconSize + 16),
                flipped: false
            ) { rect in
                background.setFill()
                rect.fill()
                icon.draw(in: NSRect(
                    x: 14,
                    y: (rect.height - iconSize) / 2,
                    width: iconSize,
                    height: iconSize
                ))
                return true
            }
            if write(iconCanvas, to: directoryURL.appendingPathComponent("icon-on-\(variant).png")) {
                written.append("icon-on-\(variant).png")
            }
        }

        return "rendered: " + written.joined(separator: ", ") + "\n" + contrastReport()
    }

    @MainActor
    static func probe(to directory: String) async -> String {
        let directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let view = VStack(alignment: .leading, spacing: 6) {
            Text("A: plain text")
            Text("B: tap gesture")
                .padding(4)
                .contentShape(Rectangle())
                .onTapGesture {}
            Image(systemName: "arrow.clockwise")
            Image(systemName: "gearshape")
            Button("D: button text") {}
            Button { } label: { Image(systemName: "arrow.clockwise") }
            Label("F: label", systemImage: "gearshape")
            Circle().fill(.green).frame(width: 8, height: 8)
            TextField("G: textfield", text: .constant("abc"))
                .textFieldStyle(.roundedBorder)
            SecureField("H: securefield", text: .constant("abc"))
                .textFieldStyle(.roundedBorder)
            Toggle("I: toggle", isOn: .constant(true))
            Picker("J: picker", selection: .constant(0)) {
                Text("one").tag(0)
                Text("two").tag(1)
            }
            HStack {
                Text("K: tap chip").padding(4).background(Capsule().fill(.blue.opacity(0.2)))
                    .contentShape(Rectangle()).onTapGesture {}
                Divider().frame(height: 10)
                ProgressView().controlSize(.mini)
            }
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
        guard let image = renderImage(view), write(image, to: directoryURL.appendingPathComponent("probe.png")) else {
            return "probe failed"
        }
        return "probe rendered"
    }

    /// Contrast of every palette token on both simulated menu-bar backgrounds.
    /// Dynamic colours must be resolved inside the matching appearance, exactly
    /// like the capsule does before drawing.
    static func contrastReport() -> String {
        let variants: [(String, NSAppearance.Name, NSColor)] = [
            ("light menu bar", .aqua, NSColor(srgbRed: 0.953, green: 0.953, blue: 0.961, alpha: 1)),
            ("dark  menu bar", .darkAqua, NSColor(srgbRed: 0.113, green: 0.137, blue: 0.176, alpha: 1)),
        ]
        let tokens: [(String, () -> NSColor)] = [
            ("name", { Palette.secondary }),
            ("success", { Palette.success }),
            ("warning", { Palette.warning }),
            ("error", { Palette.error }),
            ("accent", { Palette.accent }),
        ]
        var lines = ["contrast ratios (>=4.5 is readable for small text):"]
        for (label, appearanceName, background) in variants {
            let appearance = NSAppearance(named: appearanceName)!
            var row = ""
            appearance.performAsCurrentDrawingAppearance {
                for (tokenName, makeColor) in tokens {
                    let ratio = Palette.contrast(makeColor(), over: background)
                    row += String(format: "  %@=%.2f", tokenName, ratio)
                }
            }
            lines.append("  \(label):" + row)
        }
        return lines.joined(separator: "\n")
    }

    @MainActor
    private static func renderImage<V: View>(_ view: V) -> NSImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return renderer.nsImage
    }

    private static func write(_ image: NSImage, to url: URL) -> Bool {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:])
        else { return false }
        do {
            try png.write(to: url)
            return true
        } catch {
            NSLog("DSHQuota: cannot write \(url.path): \(error.localizedDescription)")
            return false
        }
    }
}
