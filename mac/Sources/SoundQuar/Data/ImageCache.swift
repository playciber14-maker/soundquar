import AppKit
import CoreImage
import ImageIO

/// Covers and avatars for the native pages. Each picture is downloaded once (the system URL cache keeps the
/// file), decoded off the main thread at its real size, and kept in memory, together with the versions the
/// presets show: black and white for gothic (made once instead of filtering every cover in every frame) and
/// a tiny 18 × 18 one for creepy cute's big pixels. A page opened again shows its covers at once.
@MainActor
final class ImageCache {
    static let shared = ImageCache()

    enum Variant: String { case color, large, mono, tiny, hot, split, film
        // "На рёбрах": records cut out of film, in three sizes, as a negative and (lit) in their own colours
        case disc, discLit, discSmall, discSmallLit, discBig, discBigLit
    }

    final class Box { let image: CGImage; init(_ i: CGImage) { image = i } }
    private let memory: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.totalCostLimit = 150 * 1024 * 1024        // decoded bytes; the system may drop more when memory is short
        return c
    }()
    private var inflight: [String: Task<CGImage?, Never>] = [:]
    /// Pictures still being made (preview pictures wait for them).
    var busy: Bool { !inflight.isEmpty }

    private func key(_ url: URL, _ v: Variant) -> NSString { "\(v.rawValue) \(url.absoluteString)" as NSString }

    /// Already made: shown immediately (no placeholder) when a page comes back.
    func cached(_ url: URL?, _ v: Variant) -> CGImage? {
        guard let url else { return nil }
        return memory.object(forKey: key(url, v))?.image
    }

    /// Fetches and prepares pictures in the background, one after another at low priority, in the colour
    /// version and the current preset's own version, so a page opened later shows them at once.
    func prefetch(_ urls: [URL?]) {
        var seen = Set<URL>()
        let list = urls.compactMap { $0 }.filter { seen.insert($0).inserted }
        let alt = ArtworkView.presetVariant
        Task(priority: .utility) {
            for u in list {
                _ = await load(u, .color)
                if let alt { _ = await load(u, alt) }
                if alt == .hot { _ = await load(u, .split) }          // the playing cover of Glitchcore
            }
        }
    }

    func load(_ url: URL?, _ v: Variant) async -> CGImage? {
        guard let url else { return nil }
        let k = key(url, v)
        if let c = memory.object(forKey: k) { return c.image }
        if let t = inflight[k as String] { return await t.value }
        let task = Task<CGImage?, Never> {
            if AppMode.preview, url.host == PreviewFixtures.host {      // made-up covers: no file to decode
                guard let cg = PreviewFixtures.cover(url).cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
                return await Task.detached(priority: .userInitiated) { Self.variant(cg, v, seed: stableHash(url.path)) }.value
            }
            guard let data = await Self.data(url) else { return nil }
            return await Task.detached(priority: .userInitiated) { Self.make(data, v, seed: stableHash(url.path)) }.value
        }
        inflight[k as String] = task
        let img = await task.value
        inflight[k as String] = nil
        if let img { memory.setObject(Box(img), forKey: k, cost: img.bytesPerRow * img.height) }
        return img
    }

    private static func data(_ url: URL) async -> Data? {
        guard url.scheme == "https", let host = url.host, host.hasSuffix("sndcdn.com") else { return nil }
        guard let (data, response) = try? await Net.data(from: url),
              (response as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { return nil }
        return data
    }

    nonisolated(unsafe) private static let ci = CIContext(options: [.cacheIntermediates: false])

    /// Decodes the picture (at most 600 px, it is shown at most 300 pt) and makes the variant.
    nonisolated static func make(_ data: Data, _ v: Variant, seed: UInt64 = 0) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,   // decoded here, not later while drawing
            kCGImageSourceThumbnailMaxPixelSize: v == .tiny ? 96 : v == .large ? 1200 : 600,     // large: the big screen's cover
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return variant(img, v, seed: seed)
    }

    /// `seed`: the same number for the same address, so a record always has the same cut and the same bone in it.
    nonisolated static func variant(_ img: CGImage, _ v: Variant, seed: UInt64 = 0) -> CGImage? {
        switch v {
        case .color, .large: return img
        case .tiny: return square(img, side: CoverPixels.cells)
        case .mono:
            let f = CIFilter(name: "CIColorControls")!
            f.setValue(CIImage(cgImage: img), forKey: kCIInputImageKey)
            f.setValue(0, forKey: kCIInputSaturationKey)
            f.setValue(1.3, forKey: kCIInputContrastKey)
            guard let out = f.outputImage else { return img }
            return ci.createCGImage(out, from: out.extent) ?? img
        case .film:                                  // "На рёбрах": the cover printed as a negative on blue X-ray film
            return FilmRamp.negative(img, context: ci) ?? img
        case .disc: return FilmRecord.cut(FilmRamp.negative(img, context: ci) ?? img, .card, seed: seed, lit: false)
        case .discSmall: return FilmRecord.cut(FilmRamp.negative(img, context: ci) ?? img, .small, seed: seed, lit: false)
        case .discBig: return FilmRecord.cut(FilmRamp.negative(img, context: ci) ?? img, .big, seed: seed, lit: false)
        case .discLit: return FilmRecord.cut(img, .card, seed: seed, lit: true)
        case .discSmallLit: return FilmRecord.cut(img, .small, seed: seed, lit: true)
        case .discBigLit: return FilmRecord.cut(img, .big, seed: seed, lit: true)
        case .hot:                                   // Glitchcore: blown-out, oversaturated
            guard let out = hot(CIImage(cgImage: img)) else { return img }
            return ci.createCGImage(out, from: out.extent) ?? img
        case .split:
            // Glitchcore on hover / playing: the blown-out cover with a violet copy slipped left and a green one
            // right, screen-blended. Made once here instead of two extra blended copies drawn every frame.
            let base = CIImage(cgImage: img)
            guard let h = hot(base) else { return img }
            let shift = CGFloat(img.width) * 5 / 190                  // 5 pt on a 190 pt card
            func tinted(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat, dx: CGFloat, dy: CGFloat) -> CIImage {
                h.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)])
                    .transformed(by: CGAffineTransform(translationX: dx, y: dy))
            }
            let violet = tinted(0.69 * 0.7, 0.15 * 0.7, 1.0 * 0.7, 0.7, dx: -shift, dy: 0)
            let green = tinted(0.22 * 0.45, 1.0 * 0.45, 0.42 * 0.45, 0.45, dx: shift * 0.8, dy: -shift * 0.2)
            let out = green.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey:
                        violet.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: h])])
                .cropped(to: base.extent)
            return ci.createCGImage(out, from: base.extent) ?? img
        }
    }

    nonisolated private static func hot(_ i: CIImage) -> CIImage? {
        let f = CIFilter(name: "CIColorControls")!
        f.setValue(i, forKey: kCIInputImageKey)
        f.setValue(1.75, forKey: kCIInputSaturationKey)
        f.setValue(1.28, forKey: kCIInputContrastKey)
        f.setValue(0.06, forKey: kCIInputBrightnessKey)
        return f.outputImage
    }

    /// The centre square of the picture drawn into side × side pixels.
    nonisolated static func square(_ img: CGImage, side: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        let w = CGFloat(img.width), h = CGFloat(img.height), m = min(w, h)
        let scale = CGFloat(side) / m
        ctx.draw(img, in: CGRect(x: -(w - m) / 2 * scale, y: -(h - m) / 2 * scale, width: w * scale, height: h * scale))
        return ctx.makeImage()
    }
}
