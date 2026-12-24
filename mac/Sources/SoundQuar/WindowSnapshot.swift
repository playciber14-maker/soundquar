import AppKit
import CoreImage
import WebKit

/// A blurred picture of the main window, shown behind the player card. The system's own blur (NSVisualEffectView) turns
/// into a flat grey when "Reduce transparency" is on in macOS, and it would blur live content on every frame; a picture
/// made once looks the same for everyone and costs nothing while it is shown.
struct WindowSnapshot {
    /// Slightly and strongly blurred: shown one after the other, the picture goes out of focus gradually.
    let soft: NSImage
    let strong: NSImage

    /// The picture is made this many times smaller than the window: blurred, nobody can tell, and it is quick.
    private static let shrink: CGFloat = 4
    private static let softRadius = 6.0, strongRadius = 34.0       // in window points
    nonisolated(unsafe) private static let ci = CIContext(options: [.cacheIntermediates: false])

    /// `site` is drawn by another process, so it is asked for its own picture and put in its place (when it is the page shown).
    @MainActor
    static func take(_ view: NSView, site: WKWebView?, done: @escaping @MainActor (WindowSnapshot?) -> Void) {
        guard let base = draw(view) else { done(nil); return }
        guard let site, site.window === view.window, site.bounds.width > 1 else { done(make(base, size: view.bounds.size)); return }
        var answered = false
        func finish(_ picture: NSImage?) {
            guard !answered else { return }
            answered = true
            if let picture, let g = NSGraphicsContext(bitmapImageRep: base) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = g
                var r = site.convert(site.bounds, to: view)
                if view.isFlipped { r.origin.y = view.bounds.height - r.maxY }
                picture.draw(in: r)
                NSGraphicsContext.restoreGraphicsState()
            }
            done(make(base, size: view.bounds.size))
        }
        let c = WKSnapshotConfiguration()
        c.afterScreenUpdates = false
        c.snapshotWidth = NSNumber(value: Double(site.bounds.width / shrink))
        site.takeSnapshot(with: c) { image, _ in MainActor.assumeIsolated { finish(image) } }
        Task { @MainActor in                                  // a busy page must not hold the card back
            try? await Task.sleep(for: .milliseconds(400))
            finish(nil)
        }
    }

    @MainActor
    private static func draw(_ view: NSView) -> NSBitmapImageRep? {
        let size = view.bounds.size
        guard size.width > 8, size.height > 8,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width / shrink), pixelsHigh: Int(size.height / shrink),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        XRayView.snapshot = true; defer { XRayView.snapshot = false }      // its Metal layers are not in the picture otherwise
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    private static func make(_ rep: NSBitmapImageRep, size: NSSize) -> WindowSnapshot? {
        guard let image = rep.cgImage else { return nil }
        let source = CIImage(cgImage: image)
        func blurred(_ radius: Double) -> NSImage? {
            let out = source.clampedToExtent()
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.2])
                .applyingGaussianBlur(sigma: radius / Double(shrink))
            return ci.createCGImage(out, from: source.extent).map { NSImage(cgImage: $0, size: size) }
        }
        guard let soft = blurred(softRadius), let strong = blurred(strongRadius) else { return nil }
        return WindowSnapshot(soft: soft, strong: strong)
    }
}
