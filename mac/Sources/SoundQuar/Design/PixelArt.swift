import AppKit
import SwiftUI

/// Small pixel-art drawings for the creepy cute preset, drawn cell by cell (original drawings in the
/// scene/emo pixel style; no existing character is copied). Each row is a string, one character per
/// pixel: `.` empty, `k` black outline, `w` white, `p` pink, `l` light pink, `r` blood red,
/// `g` grey, `s` light grey, `d` dark grey.
enum Sprite: String, CaseIterable {
    case heart, stitchedHeart, eyeHeart, bunny, bow, xFace, drop, bandage, skull

    var rows: [String] {
        switch self {
        case .heart: return [
            ".kk.kk.",
            "kplkppk",
            "kpppppk",
            ".kpppk.",
            "..kpk..",
            "...k...",
        ]
        case .stitchedHeart: return [
            ".kk.kk.",
            "kplkppk",
            "kpkkkpk",
            ".kpkpk.",
            "..kkk..",
            "...k...",
        ]
        case .eyeHeart: return [
            "k.................k......",
            "kgk.....kkk.kkk.......kgk",
            "kssgk..kpllkpppk....kgssk",
            ".kssggkkplpppppkkggkssgk.",
            "..kssgkkpwwkkkwwpkkgssk..",
            "...kkkkkpwkkwkkwpkkkkk...",
            ".......kppwwwwwppk.......",
            "........kpppppppk........",
            ".........kpppppk.........",
            "..........kpppk..........",
            "...........kpk...........",
            "............k............",
        ]
        case .bunny: return [
            ".kk......kk...",
            "kwwk....kwwk..",
            "kwlk....kwlk..",
            "kwlkkkkkkwlk..",
            "kwkwkwwwwwwwk.",
            "kwkwkwwwkkwwk.",
            "kwwkwwwwkkwwk.",
            "kwkwkwkwwwwlk.",
            "kwwlwwkwkwwwk.",
            ".kwwwwwwwwwk..",
            "..kkkkkkkkk...",
        ]
        case .bow: return [
            "kk.....kk",
            "kdkk.kkdk",
            "kddkkkddk",
            "kdkk.kkdk",
            "kk.....kk",
        ]
        case .xFace: return [
            ".kkkkkkkkk.",
            "kwwwwwwwwwk",
            "kwkwkwkwkwk",
            "kwwkwwwkwwk",
            "kwkwkwkwkwk",
            "kwlwwwwwlwk",
            "kwwwkkkwwwk",
            ".kkkkkkkkk.",
        ]
        case .drop: return [
            "..r..",
            "..r..",
            ".rrr.",
            ".rrr.",
            "rrrrr",
            "rrwrr",
            ".rrr.",
        ]
        case .bandage: return [
            "..kkk..",
            "..klk..",
            "kkklkkk",
            "klllllk",
            "kkklkkk",
            "..klk..",
            "..kkk..",
        ]
        case .skull: return [
            ".kkkkk.",
            "kwwwwwk",
            "kwkwkwk",
            "kwwwwwk",
            ".kwkwk.",
            ".kwwwk.",
            "..kkk..",
        ]
        }
    }

    var width: Int { rows.first?.count ?? 0 }
    var height: Int { rows.count }

    static let colors: [Character: UInt32] = [
        "k": 0x1c1418, "w": 0xffffff, "p": 0xff4f9a, "l": 0xffb3d1,
        "r": 0xc4002f, "g": 0x9a9a9a, "s": 0xd8d8d8, "d": 0x555555,
    ]
}

enum PixelArt {
    private static var cache: [String: CGImage] = [:]

    /// The sprite as an image, each pixel `scale` × `scale` real pixels, crisp edges.
    static func image(_ sprite: Sprite, scale: Int) -> CGImage? {
        let key = "\(sprite.rawValue)@\(scale)"
        if let c = cache[key] { return c }
        let w = sprite.width * scale, h = sprite.height * scale
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (y, row) in sprite.rows.enumerated() {
            for (x, ch) in row.enumerated() {
                guard let hex = Sprite.colors[ch] else { continue }
                ctx.setFillColor(NSColor(hex: hex).cgColor)
                // CGContext has its origin at the bottom: flip the row
                ctx.fill(CGRect(x: x * scale, y: (sprite.height - 1 - y) * scale, width: scale, height: scale))
            }
        }
        let img = ctx.makeImage()
        cache[key] = img
        return img
    }
}

/// A pixel sprite as a SwiftUI view: `pixel` points per sprite pixel.
struct PixelSprite: View {
    let sprite: Sprite
    var pixel: CGFloat = 3

    var body: some View {
        if let img = PixelArt.image(sprite, scale: 2) {
            Image(decorative: img, scale: 2)
                .resizable()
                .interpolation(.none)
                .frame(width: CGFloat(sprite.width) * pixel, height: CGFloat(sprite.height) * pixel)
        }
    }
}

/// A rectangle with stepped (pixel) corners, for creepy cute panels and buttons.
struct PixelRect: Shape {
    var step: CGFloat = 4
    func path(in r: CGRect) -> Path {
        let s = min(step, r.width / 4, r.height / 4)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + 2 * s, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - 2 * s, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - 2 * s, y: r.minY + s)); p.addLine(to: CGPoint(x: r.maxX - s, y: r.minY + s))
        p.addLine(to: CGPoint(x: r.maxX - s, y: r.minY + 2 * s)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + 2 * s))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 2 * s))
        p.addLine(to: CGPoint(x: r.maxX - s, y: r.maxY - 2 * s)); p.addLine(to: CGPoint(x: r.maxX - s, y: r.maxY - s))
        p.addLine(to: CGPoint(x: r.maxX - 2 * s, y: r.maxY - s)); p.addLine(to: CGPoint(x: r.maxX - 2 * s, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + 2 * s, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + 2 * s, y: r.maxY - s)); p.addLine(to: CGPoint(x: r.minX + s, y: r.maxY - s))
        p.addLine(to: CGPoint(x: r.minX + s, y: r.maxY - 2 * s)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - 2 * s))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + 2 * s))
        p.addLine(to: CGPoint(x: r.minX + s, y: r.minY + 2 * s)); p.addLine(to: CGPoint(x: r.minX + s, y: r.minY + s))
        p.addLine(to: CGPoint(x: r.minX + 2 * s, y: r.minY + s))
        p.closeSubpath()
        return p
    }
}

/// Stitches ("x" marks) along the top edge of a panel.
struct StitchRow: View {
    var color: Color = Palette.ink.opacity(0.55)
    var body: some View {
        GeometryReader { g in
            Path { p in
                var x: CGFloat = 18
                while x < g.size.width - 18 {
                    p.move(to: CGPoint(x: x - 3, y: -3)); p.addLine(to: CGPoint(x: x + 3, y: 3))
                    p.move(to: CGPoint(x: x + 3, y: -3)); p.addLine(to: CGPoint(x: x - 3, y: 3))
                    x += 22
                }
            }
            .stroke(color, lineWidth: 1.5)
        }
        .frame(height: 1)
        .allowsHitTesting(false)
    }
}
