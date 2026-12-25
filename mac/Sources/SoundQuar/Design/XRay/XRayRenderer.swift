import AppKit
import Metal
import simd

/// Where things are in one X-ray view. Everything is in mockup units; `unit` turns them into points.
struct XRayStage {
    var size: CGSize                       // the view, points
    var unit: CGFloat = 1
    var origin = CGPoint.zero              // points: where unit (0, 0) is
    var record: (x: Double, y: Double, scale: Double)?
    var films = false
    var spine: (rect: CGRect, gain: Float, grain: Float, radius: Float)?
    var ground = RibsColor.lamp            // what the light comes through: the table or a rail
}

/// Draws one view's model with the shared engine. Keeps its own density pictures, made when first needed.
@MainActor
final class XRayRenderer {
    let engine: XRayEngine
    private var disc: MTLTexture?
    private var sheets: [Int: MTLTexture] = [:]
    private var groove = [Float](repeating: 0.08, count: 96)

    init(_ e: XRayEngine) { engine = e }

    // Swift twins of the shader structs
    private struct PartG { var fb, atlas, ds, shift: SIMD2<Float>; var zoom, pad: Float }
    private struct Quad { var size, pos, pivot, stage: SIMD2<Float>; var rot, scale: Float }
    private struct Film { var gain, grain, seed, hot, heart, mode, aa, spin: Float }
    private struct SpineU { var n, gain, grain, aa, rad: Float }
    private struct Bulb { var c: SIMD4<Float>; var pos, pad: SIMD2<Float> }
    private struct BulbG { var stage: SIMD2<Float>; var size, aa: Float }

    static let lampColors: [SIMD3<Float>] = [[0.89, 0.2, 0.13], [0.95, 0.64, 0.11], [0.15, 0.68, 0.4]]

    /// The cut of the record: louder places of the song leave brighter grooves.
    func cut(_ bars: [Double]) {
        groove = Self.grooves(bars)
    }
    /// Between two songs: the new cut goes from the rim inwards.
    func cut(_ bars: [Double], over old: [Double], _ p: Double) {
        let a = Self.grooves(old), b = Self.grooves(bars), k = Int(p * 96)
        groove = (0..<96).map { $0 < k ? b[$0] : a[$0] }
    }
    private static func grooves(_ bars: [Double]) -> [Float] { XRayModel.heights(bars, 96).map { [0.04, 0.07, 0.11, 0.17][min(3, Int($0 * 3.999))] } }

    private func densities(_ cmd: MTLCommandBuffer, _ pose: XRayPose, into tex: MTLTexture, size: SIMD2<Float>) {
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .store
        p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard !pose.parts.isEmpty, let e = cmd.makeRenderCommandEncoder(descriptor: p) else { return }
        var g = PartG(fb: size, atlas: engine.atlasSize, ds: engine.depth, shift: SIMD2<Float>(pose.shift), zoom: Float(pose.zoom), pad: 0)
        e.setRenderPipelineState(engine.partPipe)
        e.setVertexBytes(pose.parts, length: MemoryLayout<XRayPart>.stride * pose.parts.count, index: 0)
        e.setVertexBytes(&g, length: MemoryLayout<PartG>.stride, index: 1)
        e.setFragmentTexture(engine.atlas, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: pose.parts.count)
        e.endEncoding()
    }

    /// Encodes a whole frame into `target`; `scale` is pixels per point.
    func encode(_ m: XRayModel, _ s: XRayStage, scale: CGFloat, into target: MTLTexture, _ cmd: MTLCommandBuffer) {
        if s.record != nil {
            if disc == nil { disc = engine.density(width: 960, height: 960, mips: true) }
            if let disc {
                densities(cmd, XRayRecord.pose(engine.parts, ribs: m.ribs, toys: m.toys, beat: m.beat, newYear: m.newYear), into: disc, size: [480, 480])
                if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: disc); b.endEncoding() }
            }
        }
        if s.films {
            for i in Set(m.films.map(\.scene.rawValue)) where m.scenes[i].dirty || sheets[i] == nil {
                let f = XRayFilm(rawValue: i)!
                if sheets[i] == nil { sheets[i] = engine.density(width: Int(f.size.width) * 2, height: Int(f.size.height) * 2) }
                guard let t = sheets[i] else { continue }
                densities(cmd, f.pose(engine.parts, max(0, m.scenes[i].g), pend: m.scenes[i].pend, newYear: m.newYear), into: t,
                          size: [Float(f.size.width), Float(f.size.height)])
                m.scenes[i].dirty = false
            }
        }

        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = target; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .store
        let g = s.ground
        p.colorAttachments[0].clearColor = MTLClearColor(red: Double(g >> 16 & 255) / 255, green: Double(g >> 8 & 255) / 255, blue: Double(g & 255) / 255, alpha: 1)
        guard let e = cmd.makeRenderCommandEncoder(descriptor: p) else { return }
        let stage = SIMD2<Float>(Float(s.size.width / s.unit), Float(s.size.height / s.unit))
        let ox = Double(s.origin.x / s.unit), oy = Double(s.origin.y / s.unit), px = Float(s.unit * scale)      // pixels per unit
        let still = m.motion == .still
        e.setFragmentTexture(engine.ramps, index: 1)

        func quad(_ size: SIMD2<Float>, _ x: Double, _ y: Double, pivot: SIMD2<Float> = [0, 0], rot: Double = 0, scale k: Double = 1) {
            var q = Quad(size: size, pos: [Float(x + ox), Float(y + oy)], pivot: pivot, stage: stage, rot: Float(rot), scale: Float(k))
            e.setVertexBytes(&q, length: MemoryLayout<Quad>.stride, index: 0); e.setFragmentBytes(&q, length: MemoryLayout<Quad>.stride, index: 0)
        }
        func film(_ t: MTLTexture, _ f: Film) {
            var f = f
            e.setRenderPipelineState(engine.filmPipe); e.setFragmentTexture(t, index: 0)
            e.setFragmentBytes(&f, length: MemoryLayout<Film>.stride, index: 1)
            e.setFragmentBytes(groove, length: MemoryLayout<Float>.stride * groove.count, index: 2)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        if let r = s.record, let disc {
            let small = r.scale * Double(px) < 0.75            // the mini player's record: no grooves, a smooth edge
            quad([480, 480], r.x, r.y, scale: r.scale)
            film(disc, Film(gain: small ? 0.17 : 0.15, grain: small ? 4 : 7, seed: 0, hot: 0, heart: Float(m.heart * (1 + m.beat * 0.95)),
                            mode: small ? 2 : 1, aa: 0.75 / (px * Float(r.scale)), spin: still ? 0 : Float(sin(m.spin) * 0.05)))
        }
        if s.films {
            for o in m.films {
                let i = o.scene.rawValue, z = o.scene.size
                guard let t = sheets[i] else { continue }
                quad([Float(z.width), Float(z.height)], o.x + z.width / 2, o.y - 12, pivot: [Float(z.width / 2), 0], rot: XMath.rad(o.scene.tilt) + o.a * 0.06)
                film(t, Film(gain: Float(o.scene.gain(newYear: m.newYear)), grain: 7, seed: m.scenes[i].g >= 0 ? Float(Int(m.now * 14) % 97) : 0,
                             hot: Float(o.hot), heart: 0, mode: 0, aa: 0.75 / px, spin: 0))
            }
        }
        if let b = s.spine, m.spine.n > 0 {
            let data = m.spineData()
            quad([Float(b.rect.width), Float(b.rect.height)], b.rect.minX, b.rect.minY)
            var u = SpineU(n: Float(m.spine.n), gain: b.gain, grain: b.grain, aa: 0.75 / px, rad: b.radius)
            e.setRenderPipelineState(engine.spinePipe)
            e.setFragmentBytes(&u, length: MemoryLayout<SpineU>.stride, index: 1)
            e.setFragmentBytes(data, length: MemoryLayout<SIMD4<Float>>.stride * data.count, index: 2)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        if let r = s.record, m.newYear {
            var st = stage
            let small = r.scale * Double(px) < 0.75, wire = small ? 0.25 : 0.8
            e.setRenderPipelineState(engine.linePipe)
            for c in m.cord {
                var v: [SIMD2<Float>] = []
                for i in c.indices {
                    let a = c[max(0, i - 1)], b = c[min(c.count - 1, i + 1)], d = b - a, l = max(0.001, simd_length(d))
                    let q = SIMD2(r.x + ox, r.y + oy) + c[i] * r.scale, n = SIMD2(-d.y / l, d.x / l) * wire
                    v.append(SIMD2<Float>(q + n)); v.append(SIMD2<Float>(q - n))
                }
                e.setVertexBytes(v, length: MemoryLayout<SIMD2<Float>>.stride * v.count, index: 0)
                e.setVertexBytes(&st, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: v.count)
            }
            let size: Float = small ? 0.3 * Float(r.scale / 0.2167) : Float(r.scale)
            let bulbs = m.lamps.map { l in Bulb(c: SIMD4(Self.lampColors[l.color], Float(l.b)),
                                               pos: SIMD2<Float>(SIMD2(r.x + ox, r.y + oy) + l.pos * r.scale), pad: [0, 0]) }
            var bg = BulbG(stage: stage, size: size, aa: 0.6 / (px * size))
            e.setRenderPipelineState(engine.bulbPipe)
            e.setVertexBytes(bulbs, length: MemoryLayout<Bulb>.stride * bulbs.count, index: 0)
            e.setVertexBytes(&bg, length: MemoryLayout<BulbG>.stride, index: 1)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: bulbs.count)
        }
        e.endEncoding()
    }

    /// One frame as a picture (window snapshots and test pictures cannot see Metal layers).
    func picture(_ m: XRayModel, _ s: XRayStage, scale: CGFloat) -> CGImage? {
        let w = Int((s.size.width * scale).rounded()), h = Int((s.size.height * scale).rounded())
        guard w > 0, h > 0, w <= 16384, h <= 16384 else { return nil }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: XRayEngine.pixelFormat, width: w, height: h, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]; td.storageMode = engine.device.hasUnifiedMemory ? .shared : .managed
        guard let t = engine.device.makeTexture(descriptor: td), let cmd = engine.queue.makeCommandBuffer() else { return nil }
        encode(m, s, scale: scale, into: t, cmd)
        if td.storageMode == .managed, let b = cmd.makeBlitCommandEncoder() { b.synchronize(resource: t); b.endEncoding() }
        cmd.commit(); cmd.waitUntilCompleted()
        var px = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let p = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
