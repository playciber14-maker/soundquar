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
        guard SQDesign.monochromeArt else { return Color(hex: hex, opacity: opacity) }
        let r = Double((hex >> 16) & 255), g = Double((hex >> 8) & 255), b = Double(hex & 255)
        let luma = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
        return Color(white: 0.42 + 0.55 * luma, opacity: opacity)
    }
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
