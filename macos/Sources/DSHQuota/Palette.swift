import AppKit
import SwiftUI

/// Colours for the capsule and the panel.
///
/// The menu bar is translucent (macOS tints it from the wallpaper), so it can be
/// dark even while the system appearance is light. Every colour here is therefore
/// resolved against the *menu bar's* appearance, and each one is picked for at
/// least 4.5:1 contrast on a typical light or dark menu bar.
enum Palette {
    static func hex(_ value: String) -> NSColor {
        var text = value.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let number = UInt32(text, radix: 16) else { return .labelColor }
        return NSColor(
            srgbRed: CGFloat((number >> 16) & 0xFF) / 255,
            green: CGFloat((number >> 8) & 0xFF) / 255,
            blue: CGFloat(number & 0xFF) / 255,
            alpha: 1
        )
    }

    static func dynamic(light: String, dark: String) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return hex(isDark ? dark : light)
        }
    }

    /// names / secondary labels on the capsule
    static let primary = NSColor.labelColor
    static let secondary = dynamic(light: "3A3A3C", dark: "D8DCE4")

    /// usage thresholds: enough / close to the limit / nearly exhausted
    static let success = dynamic(light: "0A6E2F", dark: "4ADE80")
    static let warning = dynamic(light: "8A4B00", dark: "FBBF24")
    static let error = dynamic(light: "B3261E", dark: "FF7B72")

    /// money / accent values
    static let accent = dynamic(light: "0B57D0", dark: "82B1FF")

    /// capsule fill and hairline
    static let capsuleFill = dynamic(light: "FFFFFF", dark: "1B2028")
    static let capsuleStroke = dynamic(light: "000000", dark: "FFFFFF")

    static func usage(_ percent: Double) -> NSColor {
        if percent >= 95 { return error }
        if percent >= 80 { return warning }
        return success
    }

    static func accent(for kind: AccentKind) -> NSColor {
        switch kind {
        case .success: return success
        case .warning: return warning
        case .error: return error
        case .accent: return Palette.accent
        case .neutral: return secondary
        }
    }

    // SwiftUI mirrors of the same tokens.
    static var swiftSuccess: Color { Color(nsColor: success) }
    static var swiftWarning: Color { Color(nsColor: warning) }
    static var swiftError: Color { Color(nsColor: error) }
    static var swiftAccent: Color { Color(nsColor: accent) }
    static var swiftSecondary: Color { Color(nsColor: secondary) }

    static func swiftUsage(_ percent: Double) -> Color {
        if percent >= 95 { return swiftError }
        if percent >= 80 { return swiftWarning }
        return swiftSuccess
    }

    /// WCAG contrast ratio, used by the render self-test to prove readability.
    static func contrast(_ foreground: NSColor, over background: NSColor) -> Double {
        func luminance(_ color: NSColor) -> Double {
            let srgb = color.usingColorSpace(.sRGB) ?? color
            func channel(_ value: CGFloat) -> Double {
                let v = Double(value)
                return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(srgb.redComponent)
                + 0.7152 * channel(srgb.greenComponent)
                + 0.0722 * channel(srgb.blueComponent)
        }
        let a = luminance(foreground)
        let b = luminance(background)
        let hi = max(a, b)
        let lo = min(a, b)
        return (hi + 0.05) / (lo + 0.05)
    }
}
