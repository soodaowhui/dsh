import AppKit

/// The menu-bar capsule: a rounded pill with a status dot plus, for every
/// enabled account, every rate window that account reported
/// (`Kimi 5h 3% 周 5%  ·  OC Go 5h 7% 周 2% 月 1%  ·  DeepSeek ¥60.37`).
///
/// The menu bar is translucent and can be dark even in light mode, so the caller
/// passes the status button's own appearance; colours are resolved against it
/// (see `Palette`) and the image is redrawn whenever that appearance changes.
enum PillRenderer {
    @MainActor
    static func image(for store: QuotaStore, appearance: NSAppearance? = nil) -> NSImage {
        let items = store.pillItems
        let overall = store.overallAccent
        let resolved = appearance ?? NSApp?.effectiveAppearance ?? NSAppearance(named: .aqua)!

        // Layout is appearance independent (fixed fonts), so it can be measured here.
        let measureText = buildText(items: items, colored: false)
        let textSize = measureText.size()

        let dotSize: CGFloat = 6
        let gap: CGFloat = 5
        let horizontalPadding: CGFloat = 9
        let height: CGFloat = 18
        let width = max(34, ceil(horizontalPadding * 2 + dotSize + gap + textSize.width))

        return NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            var ok = false
            resolved.performAsCurrentDrawingAppearance {
                NSColor.labelColor.withAlphaComponent(0.14).setFill()
                let capsule = NSBezierPath(
                    roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                    xRadius: (rect.height - 1) / 2,
                    yRadius: (rect.height - 1) / 2
                )
                capsule.fill()
                NSColor.labelColor.withAlphaComponent(0.26).setStroke()
                capsule.lineWidth = 1
                capsule.stroke()

                Palette.accent(for: overall).setFill()
                NSBezierPath(ovalIn: NSRect(
                    x: horizontalPadding,
                    y: (rect.height - dotSize) / 2,
                    width: dotSize,
                    height: dotSize
                )).fill()

                let text = buildText(items: items, colored: true)
                let size = text.size()
                text.draw(at: NSPoint(
                    x: horizontalPadding + dotSize + gap,
                    y: (rect.height - size.height) / 2
                ))
                ok = true
            }
            return ok
        }
    }

    @MainActor
    private static func buildText(items: [QuotaStore.PillItem], colored: Bool) -> NSAttributedString {
        let nameFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        let labelFont = NSFont.systemFont(ofSize: 10, weight: .medium)
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        let separatorFont = NSFont.systemFont(ofSize: 10, weight: .regular)

        func attributes(_ font: NSFont, _ color: NSColor) -> [NSAttributedString.Key: Any] {
            colored ? [.font: font, .foregroundColor: color] : [.font: font]
        }

        let text = NSMutableAttributedString()
        guard !items.isEmpty else {
            text.append(NSAttributedString(string: "额度", attributes: attributes(nameFont, Palette.secondary)))
            return text
        }

        for (index, item) in items.enumerated() {
            if index > 0 {
                text.append(NSAttributedString(
                    string: "  ·  ",
                    attributes: attributes(separatorFont, Palette.secondary.withAlphaComponent(0.55))
                ))
            }
            text.append(NSAttributedString(string: item.short + " ", attributes: attributes(nameFont, Palette.secondary)))
            for (segmentIndex, segment) in item.segments.enumerated() {
                if segmentIndex > 0 {
                    text.append(NSAttributedString(
                        string: "  ",
                        attributes: attributes(separatorFont, Palette.secondary.withAlphaComponent(0.55))
                    ))
                }
                if let label = segment.label {
                    text.append(NSAttributedString(
                        string: label + " ",
                        attributes: attributes(labelFont, Palette.secondary.withAlphaComponent(0.8))
                    ))
                }
                text.append(NSAttributedString(
                    string: segment.text,
                    attributes: attributes(valueFont, Palette.accent(for: segment.accent))
                ))
            }
        }
        return text
    }
}
