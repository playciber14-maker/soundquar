import AppKit
import SwiftUI

/// A design preset: the whole look of the app (colours, fonts, shapes, ornaments, motion).
/// Switching it re-renders every native page at once.
enum DesignPreset: String, CaseIterable, Codable, Identifiable {
    case gothic, cute, y2k, glitch, ribs, classic, black, white, gray
    var id: String { rawValue }

    /// The style a new install starts with (an install that already chose one keeps its choice).
    static let defaultForNewInstalls: DesignPreset = .gothic

    var title: String {
        switch self {
        case .gothic: return "Готика"
        case .cute: return "Creepy cute"
        case .y2k: return "Y2K"
        case .glitch: return "Glitchcore"
        case .ribs: return "На рёбрах"
        case .classic: return "Классика"
        case .black: return "Чёрная"
        case .white: return "Белая"
        case .gray: return "Серая"
        }
    }

    /// The plain presets: one flat black, white or grey, the shapes of Классика without its colours, glow and moving background.
    var plain: Bool { self == .black || self == .white || self == .gray }

    /// The shapes and layout a preset is drawn with.
    var look: DesignLook {
        switch self {
        case .gothic: return .gothic
        case .cute: return .cute
        case .y2k: return .y2k
        case .glitch: return .glitch
        case .ribs: return .ribs
        case .classic, .black, .white, .gray: return .classic
        }
    }

    var tokens: DesignTokens {
        switch self {
        case .classic: return .classic
        case .gothic: return .gothic
        case .cute: return .cute
        case .y2k: return .y2k
        case .glitch: return .glitch
        case .ribs: return .ribs
        case .black: return .black
        case .white: return .white
        case .gray: return .gray
        }
    }
}

/// The shapes a page can be drawn with: every preset has its own, the plain ones share Классика's.
enum DesignLook { case gothic, cute, y2k, glitch, ribs, classic }

/// How text is set in a preset. `nil` font names mean the system font.
struct FontSet: Equatable {
    var title: String?          // fixed page titles (Готика: blackletter, Latin only → English titles)
    var display: String?        // big headings with any text (track names, greetings)
    var body: String?           // everything else
    var label: String?          // small caps-style captions
    var rounded = false         // system font in its rounded design (when `body` is nil)
    var bodyScale: CGFloat = 1  // some book faces look small at UI sizes
    var displayScale: CGFloat = 1
}

/// Every value a page needs to draw itself in a preset.
struct DesignTokens: Equatable {
    var sidebarTop: UInt32
    var sidebarBottom: UInt32
    var contentTop: UInt32
    var contentBottom: UInt32
    var surface: UInt32         // search pill, buttons, placeholders
    var divider: UInt32
    var textPrimary: UInt32
    var textSecondary: UInt32
    var textMuted: UInt32
    var accent: UInt32          // default accent (the user can override it in Settings)
    var accent2: UInt32         // second accent (glows, details)
    var onAccent: UInt32        // icons and text drawn on the accent colour
    var ornament: UInt32        // crosses, frames, stitches
    var corner: CGFloat
    var fonts: FontSet
    var siteCSS: String         // Resources/themes/<name>.css for soundcloud.com pages
    var light = false           // a light preset: the app switches to the light appearance
    /// Base of faint lines, hovers and fills: white over dark presets, black over light ones.
    var ink: UInt32 { light ? 0x000000 : 0xffffff }

    static let classic = DesignTokens(
        sidebarTop: 0x2c1938, sidebarBottom: 0x120c19, contentTop: 0x2a1238, contentBottom: 0x1a0d26,
        surface: 0x352543, divider: 0x4c2f5d,
        textPrimary: 0xfaf4fe, textSecondary: 0xc4b3d1, textMuted: 0x7a6388,
        accent: 0xb44cf0, accent2: 0xd8b4fe, onAccent: 0xffffff, ornament: 0x4c2f5d, corner: 12,
        fonts: FontSet(), siteCSS: "violet")

    /// Black-and-white gothic: black metal / cracktro / xerox (the user's references, 2026-11-27).
    static let gothic = DesignTokens(
        sidebarTop: 0x0a0a0a, sidebarBottom: 0x000000, contentTop: 0x000000, contentBottom: 0x0a0a0a,
        surface: 0x101010, divider: 0x2c2c2c,
        textPrimary: 0xf2f2f2, textSecondary: 0xbdbdbd, textMuted: 0x7d7d7d,
        accent: 0xffffff, accent2: 0xd9d9d9, onAccent: 0x000000, ornament: 0xcfcfcf, corner: 2,
        fonts: FontSet(title: "UnifrakturMaguntia", display: "Hoefler Text", body: "Hoefler Text", label: "Menlo",
                       bodyScale: 1.08, displayScale: 1.0),
        siteCSS: "gothic")

    /// Light creepy cute: pixel art, scene/emo pink and white, black outlines, a little blood (2026-11-27).
    static let cute = DesignTokens(
        sidebarTop: 0xffe9f2, sidebarBottom: 0xffdbe9, contentTop: 0xfff6fa, contentBottom: 0xffe4ee,
        surface: 0xffffff, divider: 0xf2b8cf,
        textPrimary: 0x1c1418, textSecondary: 0x5a4650, textMuted: 0x8a6f7c,
        accent: 0xff4f9a, accent2: 0xd81b60, onAccent: 0x1c1418, ornament: 0x1c1418, corner: 0,
        fonts: FontSet(title: "Pixelify Sans", display: "Pixelify Sans", label: "Pixelify Sans", rounded: true),
        siteCSS: "creepycute", light: true)

    /// Light Y2K: sky, chrome drops, sparkles, glossy plastic, early-2000s windows (the user's references, 2026-11-27).
    static let y2k = DesignTokens(
        sidebarTop: 0xeef5ff, sidebarBottom: 0xdcebff, contentTop: 0xdcebff, contentBottom: 0xffffff,
        surface: 0xffffff, divider: 0xb9cdf0,
        textPrimary: 0x0a1f4d, textSecondary: 0x3a4f7a, textMuted: 0x5d6f96,
        accent: 0x1f4fd8, accent2: 0xff8ad8, onAccent: 0xffffff, ornament: 0x0b3a9e, corner: 14,
        fonts: FontSet(title: "Arial Black", display: "Arial Black", body: "Tahoma", label: "Andale Mono",
                       bodyScale: 0.98, displayScale: 0.9),
        siteCSS: "y2k", light: true)

    /// Dark glitchcore: acid green and violet neon, biohazard, glitch streaks, blown-out halftone (2026-11-27).
    static let glitch = DesignTokens(
        sidebarTop: 0x12061a, sidebarBottom: 0x07020b, contentTop: 0x0a0410, contentBottom: 0x14051c,
        surface: 0x1a0a24, divider: 0x3a1650,
        textPrimary: 0xf3ecff, textSecondary: 0xc9b3e0, textMuted: 0x8f78a8,
        accent: 0x39ff6a, accent2: 0xb026ff, onAccent: 0x000000, ornament: 0x39ff6a, corner: 4,
        fonts: FontSet(title: "Impact", display: "Impact", body: "Verdana", label: "Andale Mono",
                       bodyScale: 0.94, displayScale: 1.05),
        siteCSS: "glitchcore")

    /// "На рёбрах" (the user's own design, 2026-12): X-ray film on a light table, like the music cut on X-rays in the
    /// 1950s. Lamp white, aluminium rails, blue film, a red grease pencil; dressed up for New Year (Data/Season.swift).
    static let ribs = DesignTokens(
        sidebarTop: RibsColor.rail, sidebarBottom: RibsColor.rail, contentTop: RibsColor.lamp, contentBottom: RibsColor.lamp,
        surface: 0xdce6ea, divider: RibsColor.railEdge,
        textPrimary: RibsColor.ink, textSecondary: 0x2f4450, textMuted: 0x4c606c,
        accent: RibsColor.pencil, accent2: 0xb3231a, onAccent: 0xffffff, ornament: RibsColor.ink, corner: 3,
        fonts: FontSet(title: "Marck Script", display: "Fira Sans Condensed", body: "Fira Sans Condensed", label: "Fira Sans Condensed",
                       bodyScale: 1.1, displayScale: 1.08),
        siteCSS: "ribs", light: true)

    /// One colour for the whole window and greys for the rest (the user's wish, 2026-12-24).
    static let black = plain(0x000000, surface: 0x121212, line: 0x2b2b2b, ink: 0xf5f5f5, 0xbdbdbd, 0x8c8c8c, accent: 0xffffff, on: 0x000000, css: "black")
    static let white = plain(0xffffff, surface: 0xf4f4f4, line: 0xd6d6d6, ink: 0x111111, 0x484848, 0x707070, accent: 0x111111, on: 0xffffff, css: "white", light: true)
    static let gray = plain(0x3a3a3a, surface: 0x474747, line: 0x5f5f5f, ink: 0xf7f7f7, 0xd6d6d6, 0xb0b0b0, accent: 0xffffff, on: 0x1c1c1c, css: "gray")

    private static func plain(_ bg: UInt32, surface: UInt32, line: UInt32, ink: UInt32, _ ink2: UInt32, _ ink3: UInt32,
                              accent: UInt32, on: UInt32, css: String, light: Bool = false) -> DesignTokens {
        DesignTokens(sidebarTop: bg, sidebarBottom: bg, contentTop: bg, contentBottom: bg, surface: surface, divider: line,
                     textPrimary: ink, textSecondary: ink2, textMuted: ink3, accent: accent, accent2: accent, onAccent: on,
                     ornament: line, corner: 12, fonts: FontSet(), siteCSS: css, light: light)
    }
}

/// The preset in use. Set by ThemeManager (and by the preview renderer).
enum SQDesign {
    nonisolated(unsafe) static var preset: DesignPreset = .classic
    static var tokens: DesignTokens { preset.tokens }
    static var look: DesignLook { preset.look }
    /// A flat black, white or grey: nothing glows, no glass, no colour but the covers'.
    static var plain: Bool { preset.plain }

    /// A page title: English in the gothic preset (its blackletter font has no Cyrillic), Russian otherwise.
    static func title(_ ru: String, _ en: String) -> String { preset == .gothic ? en : ru }
    /// Gothic shows covers in black and white.
    static var monochromeArt: Bool { preset == .gothic }
}

// MARK: - Fonts

extension Font {
    /// Body text in the current preset.
    static func sq(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let f = SQDesign.tokens.fonts
        if let name = f.body { return .custom(name, size: size * f.bodyScale).weight(weight) }
        return .system(size: size, weight: weight, design: f.rounded ? .rounded : .default)
    }

    /// Page titles and big headings in the current preset.
    static func sqDisplay(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        let f = SQDesign.tokens.fonts
        if let name = f.display { return .custom(name, size: size * f.displayScale).weight(weight) }
        return sq(size, weight)
    }

    /// Fixed page titles ("History", "Catalog"). Gothic draws them in blackletter.
    static func sqTitle(_ size: CGFloat) -> Font {
        let f = SQDesign.tokens.fonts
        if let name = f.title { return .custom(name, size: size * (name == "UnifrakturMaguntia" ? 1.25 : name == "Marck Script" ? 1.3 : f.displayScale)) }
        return sqDisplay(size, .bold)
    }

    /// Small spaced-out captions ("ТВОЙ ЗВУКОВОЙ ОТПЕЧАТОК").
    static func sqLabel(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        let f = SQDesign.tokens.fonts
        if let name = f.label { return .custom(name, size: size).weight(weight) }
        return sq(size, weight)
    }
}

extension Font {
    /// Numbers in columns (times, counts): Menlo, except in "На рёбрах", which sets them in its own face with even digits.
    static func sqMono(_ size: CGFloat) -> Font {
        SQDesign.preset == .ribs ? .custom("Fira Sans Condensed", size: size * 1.18).monospacedDigit() : .custom("Menlo", size: size)
    }
}

// MARK: - Contrast (used by the self-test)

enum Contrast {
    /// WCAG relative luminance of an sRGB colour.
    static func luminance(_ hex: UInt32) -> Double {
        func ch(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * ch((hex >> 16) & 255) + 0.7152 * ch((hex >> 8) & 255) + 0.0722 * ch(hex & 255)
    }

    /// WCAG contrast ratio, 1...21.
    static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
