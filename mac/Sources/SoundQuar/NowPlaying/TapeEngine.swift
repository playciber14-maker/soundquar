import AppKit
import Metal

/// The graphics part of the tape: bars of sound (the played ones cut out of the turned-over cover), the needle and the lines of words.
/// Made in the background when a track plays in a plain theme, so that the first opening of the big screen does not wait for it.
final class TapeEngine: @unchecked Sendable {
    /// One tape (there are two while a track changes); the same layout as `Uni` in the shader.
    struct Uni {
        var view = SIMD4<Float>()       // width, height, pixels a point, the needle
        var bar = SIMD4<Float>()        // colour of the sound to come
        var cover = SIMD4<Float>()      // side of the cover, offset of this tape, soft edges at the top and the bottom
        var clip = SIMD4<Float>()       // opacity, from, to
    }
    struct Quad { var rect: SIMD4<Float>, color: SIMD4<Float> }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let bars, flat, text: MTLRenderPipelineState
    static let format = MTLPixelFormat.bgra8Unorm

    @MainActor private(set) static var shared: TapeEngine?
    @MainActor private static var loading: Task<Void, Never>?
    /// No Metal here: the tape is drawn the slow way.
    @MainActor private(set) static var unavailable = ProcessInfo.processInfo.environment["SQ_NO_METAL"] != nil
    static let ready = Notification.Name("SoundQuarTapeReady")

    @MainActor static func prepare() {
        guard shared == nil, !unavailable, loading == nil else { return }
        loading = Task {
            let e = await Task.detached(priority: .userInitiated) { TapeEngine() }.value
            shared = e; unavailable = e == nil; loading = nil
            NotificationCenter.default.post(name: ready, object: nil)
        }
    }

    init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(), let lib = try? d.makeLibrary(source: Self.shader, options: nil) else { return nil }
        func pipe(_ f: String) -> MTLRenderPipelineState? {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = lib.makeFunction(name: "tapeV"); p.fragmentFunction = lib.makeFunction(name: f)
            let c = p.colorAttachments[0]!
            c.pixelFormat = Self.format; c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? d.makeRenderPipelineState(descriptor: p)
        }
        guard let a = pipe("barF"), let b = pipe("flatF"), let c = pipe("textF") else { return nil }
        (device, queue, bars, flat, text) = (d, q, a, b, c)
    }

    /// The turned-over cover.
    func picture(_ i: CGImage) -> MTLTexture? {
        let w = i.width, h = i.height
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = c.data else { return nil }
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return withExtendedLifetime(c) { texture(.rgba8Unorm, w, h, data, w * 4) }
    }
    /// The letters of one line, only how much of each pixel they cover.
    func letters(_ words: TapeWords, _ i: Int, scale: CGFloat) -> MTLTexture? {
        let size = words.lines[i].size, w = Int(ceil(size.width * scale)), h = Int(ceil(size.height * scale))
        guard w > 0, h > 0, w <= 8192, h <= 8192,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = c.data else { return nil }
        c.scaleBy(x: scale, y: scale)
        c.setAllowsFontSmoothing(false); c.setShouldAntialias(true)
        c.setFillColor(gray: 1, alpha: 1)
        words.draw(i, in: c, height: CGFloat(h) / scale)
        return withExtendedLifetime(c) { texture(.r8Unorm, w, h, data, w) }
    }
    private func texture(_ f: MTLPixelFormat, _ w: Int, _ h: Int, _ data: UnsafeMutableRawPointer, _ row: Int) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: row)
        return t
    }

    static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uni { float4 view, bar, cover, clip; };
    struct Quad { float4 rect, color; };
    struct V { float4 pos [[position]]; float2 p; float4 rect [[flat]]; float4 color [[flat]]; };
    vertex V tapeV(uint v [[vertex_id]], uint i [[instance_id]], constant Quad *q [[buffer(0)]], constant Uni &u [[buffer(1)]]) {
        float4 r = q[i].rect;
        float2 pad = 1.0 / u.view.zz, p = r.xy - pad + float2(v & 1, v >> 1) * (r.zw + 2 * pad);
        V o;
        o.pos = float4(p.x / u.view.x * 2 - 1, 1 - p.y / u.view.y * 2, 0, 1);
        o.p = p; o.rect = r; o.color = q[i].color;
        return o;
    }
    // how much of a pixel the rectangle covers, inside the band of this tape
    static float inside(V in, constant Uni &u) {
        float s = u.view.z;
        float2 a = saturate((in.p - in.rect.xy) * s + 0.5) * saturate((in.rect.xy + in.rect.zw - in.p) * s + 0.5);
        return a.x * a.y * saturate((in.p.y - u.clip.y) * s + 0.5) * saturate((u.clip.z - in.p.y) * s + 0.5) * u.clip.x;
    }
    fragment float4 barF(V in [[stage_in]], constant Uni &u [[buffer(1)]], texture2d<float> cover [[texture(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float past = saturate((u.view.w - in.p.y) * u.view.z + 0.5);
        float3 c = cover.sample(s, float2(in.p.x, in.p.y - u.cover.y) / u.cover.x).rgb;
        return float4(mix(u.bar.rgb, c, past), 1) * inside(in, u);
    }
    fragment float4 flatF(V in [[stage_in]], constant Uni &u [[buffer(1)]]) {
        return float4(in.color.rgb, 1) * (in.color.a * inside(in, u));
    }
    fragment float4 textF(V in [[stage_in]], constant Uni &u [[buffer(1)]], texture2d<float> letters [[texture(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_zero);
        float a = letters.sample(s, (in.p - in.rect.xy) / in.rect.zw).r * in.color.a;
        a *= saturate(in.p.y / u.cover.z) * saturate((u.view.y - in.p.y) / u.cover.w);
        return float4(in.color.rgb, 1) * (a * inside(in, u));
    }
    """
}
