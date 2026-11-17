import AppKit

/// The menu-bar capsule: a rounded pill with a status dot and one coloured value
/// per enabled account.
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

        let nameFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        let separatorFont = NSFont.systemFont(ofSize: 11, weight: .regular)

        // Layout is appearance independent (fixed fonts), so it can be measured here.
        var measure = NSMutableAttributedString()
        if items.isEmpty {
            measure.append(NSAttributedString(string: "额度", attributes: [.font: nameFont]))
        } else {
            for (index, item) in items.enumerated() {
                if index > 0 {
                    measure.append(NSAttributedString(string: "  ·  ", attributes: [.font: separatorFont]))
                }
                measure.append(NSAttributedString(string: item.short + " ", attributes: [.font: nameFont]))
                measure.append(NSAttributedString(string: item.value, attributes: [.font: valueFont]))
            }
        }
        let textSize = measure.size()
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

                let text = NSMutableAttributedString()
                if items.isEmpty {
                    text.append(NSAttributedString(string: "额度", attributes: [
                        .font: nameFont,
                        .foregroundColor: Palette.secondary,
                    ]))
                } else {
                    for (index, item) in items.enumerated() {
                        if index > 0 {
                            text.append(NSAttributedString(string: "  ·  ", attributes: [
                                .font: separatorFont,
                                .foregroundColor: Palette.secondary.withAlphaComponent(0.55),
                            ]))
                        }
                        text.append(NSAttributedString(string: item.short + " ", attributes: [
                            .font: nameFont,
                            .foregroundColor: Palette.secondary,
                        ]))
                        text.append(NSAttributedString(string: item.value, attributes: [
                            .font: valueFont,
                            .foregroundColor: Palette.accent(for: item.accent),
                        ]))
                    }
                }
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
}
