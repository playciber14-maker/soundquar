import AppKit
import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255,
                  opacity: opacity)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

/// Colours and sizes of the current design preset (see `Design`). Pages read these on every render,
/// so switching the preset changes them everywhere.
enum Palette {
    static var sidebarTop: Color { Color(hex: SQDesign.tokens.sidebarTop) }
    static var sidebarBottom: Color { Color(hex: SQDesign.tokens.sidebarBottom) }
    static var contentTop: Color { Color(hex: SQDesign.tokens.contentTop) }
    static var contentBottom: Color { Color(hex: SQDesign.tokens.contentBottom) }

    static var surface: Color { Color(hex: SQDesign.tokens.surface) }
    static var divider: Color { Color(hex: SQDesign.tokens.divider) }
    static var textPrimary: Color { Color(hex: SQDesign.tokens.textPrimary) }
    static var textSecondary: Color { Color(hex: SQDesign.tokens.textSecondary) }
    static var textMuted: Color { Color(hex: SQDesign.tokens.textMuted) }

    static var defaultAccent: Color { Color(hex: SQDesign.tokens.accent) }
    static var accent2: Color { Color(hex: SQDesign.tokens.accent2) }
    static var ornament: Color { Color(hex: SQDesign.tokens.ornament) }
    /// A decorative colour (genre bars, dots, tags). Gothic turns it into a grey of similar lightness.
    static func tone(_ hex: UInt32, opacity: Double = 1) -> Color {
        // the light table: the pale status colours of the dark presets would fade away on it
        if SQDesign.look == .ribs, let dark = [0x6ee7b7: 0x1a7048, 0xfcd34d: 0x7d5200, 0xc4b5fd: 0x2f4450][hex] as UInt32? { return Color(hex: dark, opacity: opacity) }
        // white: the pale status colours would fade away on it
        if SQDesign.preset == .white, let dark = [0x6ee7b7: 0x1a7048, 0xfcd34d: 0x7a5200, 0xc4b5fd: 0x484848][hex] as UInt32? { return Color(hex: dark, opacity: opacity) }
        guard SQDesign.monochromeArt else { return Color(hex: hex, opacity: opacity) }
        let r = Double((hex >> 16) & 255), g = Double((hex >> 8) & 255), b = Double(hex & 255)
        let luma = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
        return Color(white: 0.42 + 0.55 * luma, opacity: opacity)
    }
    /// The i-th colour of a chart (genre bars and their dots). The plain presets step from the text colour to the panel.
    static func bar(_ i: Int, _ colors: [UInt32]) -> Color {
        guard SQDesign.plain else { return tone(colors[i % colors.count]) }
        let steps = [0.92, 0.70, 0.52, 0.37, 0.24], t = SQDesign.tokens, k = steps[i % steps.count]
        return Color(white: (Double(t.textPrimary & 255) * k + Double(t.surface & 255) * (1 - k)) / 255)
    }
    /// The text of an error on the page: pale red on the dark presets, deep red on the light ones.
    static var alarm: Color { Color(hex: SQDesign.tokens.light ? 0xb3261e : 0xfca5a5) }
    /// A shadow under a panel or a cover: on the plain white one the usual depth would look like dirt.
    static func shade(_ opacity: Double) -> Color { .black.opacity(SQDesign.preset == .white ? opacity * 0.35 : opacity) }
    /// White over dark presets, black over the light one (faint lines, hovers, fills).
    static var ink: Color { Color(hex: SQDesign.tokens.ink) }
    /// Blood red for small creepy cute details.
    static let blood = Color(hex: 0xc4002f)
    static var onAccent: Color { Color(hex: SQDesign.tokens.onAccent) }

    static let sidebarWidth: CGFloat = 232
    static let sidebarCollapsedWidth: CGFloat = 68
    static let topBarHeight: CGFloat = 56
    static let rowHeight: CGFloat = 40
    static var corner: CGFloat { SQDesign.tokens.corner }
}
