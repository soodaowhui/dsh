import AppKit

/// The menu-bar capsule: a rounded pill with a status dot plus, for every
/// enabled account, one percentage per rate window that account reported
/// (`Kimi 20% 9%  ·  Go 0% 6% 3%  ·  DS ¥55.24`). Window names live in the
/// tooltip and in the panel, which keeps the capsule short.
///
/// The menu bar is translucent and can be dark even in light mode, so the caller
/// passes the status button's own appearance; colours are resolved against it
/// (see `Palette`) and the image is redrawn whenever that appearance changes.
enum PillRenderer {
    @MainActor
    static func capsule(for store: QuotaStore, appearance: NSAppearance? = nil) -> NSImage {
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

    /// The collapsed menu-bar item: a small ring whose fill and colour show the
    /// worst usage across the enabled accounts.
    @MainActor
    static func icon(for store: QuotaStore, appearance: NSAppearance? = nil, size: CGFloat = 18) -> NSImage {
        let accent = store.menuBarAccent
        let progress = min(1, max(0, store.worstUsagePercent / 100))
        let resolved = appearance ?? NSApp?.effectiveAppearance ?? NSAppearance(named: .aqua)!

        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            var ok = false
            resolved.performAsCurrentDrawingAppearance {
                let color = Palette.accent(for: accent)
                let center = NSPoint(x: rect.midX, y: rect.midY)
                let strokeWidth = max(1.6, size * 0.16)
                let radius = min(rect.width, rect.height) / 2 - strokeWidth / 2 - size * 0.04

                let track = NSBezierPath()
                track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
                track.lineWidth = strokeWidth
                color.withAlphaComponent(accent == .neutral ? 0.45 : 0.26).setStroke()
                track.stroke()

                if progress > 0.001 {
                    let arc = NSBezierPath()
                    arc.appendArc(
                        withCenter: center,
                        radius: radius,
                        startAngle: 90,
                        endAngle: 90 - 360 * progress,
                        clockwise: true
                    )
                    arc.lineWidth = strokeWidth
                    arc.lineCapStyle = .round
                    color.setStroke()
                    arc.stroke()
                }

                let dot = max(1.4, size * 0.12)
                color.setFill()
                NSBezierPath(ovalIn: NSRect(
                    x: center.x - dot / 2,
                    y: center.y - dot / 2,
                    width: dot,
                    height: dot
                )).fill()
                ok = true
            }
            return ok
        }
    }

    @MainActor
    private static func buildText(items: [QuotaStore.PillItem], colored: Bool) -> NSAttributedString {
        let nameFont = NSFont.systemFont(ofSize: 11, weight: .medium)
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
                text.append(NSAttributedString(
                    string: segment.text,
                    attributes: attributes(valueFont, Palette.accent(for: segment.accent))
                ))
            }
        }
        return text
    }
}
