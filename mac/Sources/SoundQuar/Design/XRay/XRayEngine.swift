import AppKit
import Metal

/// What every X-ray view shares: the graphics device, the compiled shaders, the atlas of bones and the tone curves.
/// Loading takes about a third of a second (the shaders are compiled then), so it happens in the background.
final class XRayEngine: @unchecked Sendable {
    struct Part { let rect: SIMD4<Float>, off: SIMD2<Float>, piv: SIMD2<Float> }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let atlas: MTLTexture
    let ramps: MTLTexture
    let parts: [String: Part]
    let atlasSize: SIMD2<Float>
    let depth: SIMD2<Float>                 // density the atlas' full red and full green stand for
    let partPipe, filmPipe, spinePipe, linePipe, bulbPipe: MTLRenderPipelineState

    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    static let densityFormat = MTLPixelFormat.rgba16Float

    /// Ready to draw; nil while loading and on a Mac without Metal (then the pages show their plain versions).
    @MainActor private(set) static var shared: XRayEngine?
    @MainActor private static var loading: Task<Void, Never>?
    /// Set when loading failed: the views fall back to plain drawings.
    @MainActor private(set) static var unavailable = MTLCreateSystemDefaultDevice() == nil
        || ProcessInfo.processInfo.environment["SQ_NO_METAL"] != nil                    // to look at the plain versions
    static let ready = Notification.Name("SoundQuarXRayReady")

    @MainActor static func prepare() {
        guard shared == nil, !unavailable, loading == nil else { return }
        if AppMode.preview { finish(XRayEngine()); return }
        loading = Task { let e = await Task.detached(priority: .userInitiated) { XRayEngine() }.value; finish(e) }
    }
    @MainActor private static func finish(_ e: XRayEngine?) {
        shared = e; unavailable = e == nil; loading = nil
        NotificationCenter.default.post(name: ready, object: nil)
    }

    init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(),
              let lib = try? d.makeLibrary(source: XRayShaders.source, options: nil),
              let meta = AppResources.url("xray/parts.json").flatMap({ try? Data(contentsOf: $0) })
                .flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }),
              let list = meta["parts"] as? [String: [NSNumber]],
              let w = meta["W"] as? NSNumber, let h = meta["H"] as? NSNumber, let dD = meta["D"] as? NSNumber, let dS = meta["S"] as? NSNumber,
              let atlas = Self.atlasTexture(d, width: w.intValue, height: h.intValue) else { return nil }
        device = d; queue = q; self.atlas = atlas
        atlasSize = [w.floatValue, h.floatValue]; depth = [dD.floatValue, dS.floatValue]
        parts = list.mapValues { n in
            let f = n.map(\.floatValue)
            return Part(rect: [f[0], f[1], f[2], f[3]], off: [f[4], f[5]], piv: [f[6], f[7]])
        }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 256, height: 4, mipmapped: false)
        guard let ramps = d.makeTexture(descriptor: td) else { return nil }
        ramps.replace(region: MTLRegionMake2D(0, 0, 256, 4), mipmapLevel: 0,
                      withBytes: FilmRamp.table([FilmRamp.film, FilmRamp.red, FilmRamp.amber, FilmRamp.green]), bytesPerRow: 1024)
        self.ramps = ramps

        func pipe(_ v: String, _ f: String, _ format: MTLPixelFormat, _ set: (MTLRenderPipelineColorAttachmentDescriptor) -> Void) -> MTLRenderPipelineState? {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = lib.makeFunction(name: v); p.fragmentFunction = lib.makeFunction(name: f)
            p.colorAttachments[0].pixelFormat = format; p.colorAttachments[0].isBlendingEnabled = true
            set(p.colorAttachments[0])
            return try? d.makeRenderPipelineState(descriptor: p)
        }
        let multiply: (MTLRenderPipelineColorAttachmentDescriptor) -> Void = {        // film on a light table
            $0.sourceRGBBlendFactor = .destinationColor; $0.destinationRGBBlendFactor = .zero
            $0.sourceAlphaBlendFactor = .one; $0.destinationAlphaBlendFactor = .zero
        }
        let over: (MTLRenderPipelineColorAttachmentDescriptor) -> Void = {
            $0.sourceRGBBlendFactor = .one; $0.destinationRGBBlendFactor = .oneMinusSourceAlpha
            $0.sourceAlphaBlendFactor = .one; $0.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        guard let a = pipe("partV", "partF", Self.densityFormat, {
                $0.sourceRGBBlendFactor = .one; $0.destinationRGBBlendFactor = .one; $0.rgbBlendOperation = .add
                $0.sourceAlphaBlendFactor = .one; $0.destinationAlphaBlendFactor = .one; $0.alphaBlendOperation = .max }),
              let b = pipe("quadV", "filmF", Self.pixelFormat, multiply), let c = pipe("quadV", "spineF", Self.pixelFormat, multiply),
              let l = pipe("lineV", "lineF", Self.pixelFormat, over), let u = pipe("bulbV", "bulbF", Self.pixelFormat, over) else { return nil }
        partPipe = a; filmPipe = b; spinePipe = c; linePipe = l; bulbPipe = u
    }

    /// The atlas holds numbers, not colours: its bytes are read as they are, without colour conversion.
    private static func atlasTexture(_ d: MTLDevice, width: Int, height: Int) -> MTLTexture? {
        guard let url = AppResources.url("xray/atlas.png"), let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width == width, img.height == height,
              img.bitsPerComponent == 8, let data = img.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return nil }
        let step = img.bitsPerPixel / 8, row = img.bytesPerRow
        guard step >= 3, CFDataGetLength(data) >= row * (height - 1) + width * step else { return nil }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: width, height: height, mipmapped: false)
        guard let t = d.makeTexture(descriptor: td) else { return nil }
        var rg = [UInt8](repeating: 0, count: width * height * 2)
        rg.withUnsafeMutableBufferPointer { o in
            for y in 0..<height { for x in 0..<width {
                o[(y * width + x) * 2] = p[y * row + x * step]
                o[(y * width + x) * 2 + 1] = p[y * row + x * step + 1]
            } }
        }
        t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: rg, bytesPerRow: width * 2)
        return t
    }

    /// A picture that densities are added up in (16-bit floats: a ray through several bones goes far above 1).
    func density(width: Int, height: Int, mips: Bool = false) -> MTLTexture? {
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.densityFormat, width: width, height: height, mipmapped: mips)
        if mips { td.mipmapLevelCount = 4 }
        td.usage = [.renderTarget, .shaderRead]; td.storageMode = .private
        return device.makeTexture(descriptor: td)
    }
}
