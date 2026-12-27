import AVFoundation
import MediaToolbox
import os

/// What the equalizer does to the sound now. The app writes it, the audio threads read it: they never wait for the app.
final class EqualizerSound: @unchecked Sendable {
    static let size = Equalizer.bands.count + 1
    private let lock: os_unfair_lock_t
    private let values: UnsafeMutablePointer<Double>          // the strengths of the bands, then the factor of the loudness
    private var version = 0
    /// For the self-test: the loudest sample before and after the filters, and how many frames went through.
    final class Meter: @unchecked Sendable {
        let v = UnsafeMutablePointer<Float>.allocate(capacity: 3)
        init() { reset() }
        deinit { v.deallocate() }
        func reset() { v.initialize(repeating: 0, count: 3) }
        var before: Float { v[0] }
        var after: Float { v[1] }
        var frames: Float { v[2] }
    }
    var meter: Meter?

    init() {
        lock = .allocate(capacity: 1); lock.initialize(to: os_unfair_lock())
        values = .allocate(capacity: Self.size); values.initialize(repeating: 0, count: Self.size)
        values[Self.size - 1] = 1
    }
    deinit { lock.deallocate(); values.deallocate() }

    /// `gains`: the sliders, nil while the equalizer is off. Returns how much quieter it gets (dB).
    @discardableResult func set(_ gains: [Double]?) -> Double {
        let x = Equalizer.solve(gains ?? Equalizer.ready[0].gains), down = Equalizer.quieter(x)
        os_unfair_lock_lock(lock)
        for i in x.indices { values[i] = x[i] }
        values[Self.size - 1] = pow(10, -down / 20)
        version += 1
        os_unfair_lock_unlock(lock)
        return down
    }

    /// The audio thread: copies what is new since `seen`. False: nothing new, or the app is just writing (next time then).
    func read(_ seen: inout Int, into out: UnsafeMutablePointer<Double>) -> Bool {
        guard os_unfair_lock_trylock(lock) else { return false }
        defer { os_unfair_lock_unlock(lock) }
        guard version != seen else { return false }
        seen = version
        out.update(from: values, count: Self.size)
        return true
    }
}

/// The filters of one playing track. A change of the sliders is not a jump: for a moment the old and the new filters run side by
/// side and one fades into the other, so nothing clicks. Works on the audio thread: no memory is asked for after `init`.
final class EqualizerFilter {
    private struct Chain { var sections: UnsafeMutablePointer<Equalizer.Section>; var memory: UnsafeMutablePointer<Double>; var factor = 1.0; var flat = true }
    private static let count = Equalizer.bands.count
    /// How many frames one setting takes to become the next.
    static let change = 1024

    private let sound: EqualizerSound
    private let rate: Double
    private let channels: Int
    private var seen = 0
    private var now: Chain, next: Chain
    private var left = 0                       // frames of the change still to go
    private let fresh: UnsafeMutablePointer<Double>

    init(_ sound: EqualizerSound, rate: Double, channels: Int) {
        self.sound = sound; self.rate = rate; self.channels = channels
        func chain() -> Chain {
            let s = UnsafeMutablePointer<Equalizer.Section>.allocate(capacity: Self.count), m = UnsafeMutablePointer<Double>.allocate(capacity: Self.count * 2 * channels)
            s.initialize(repeating: Equalizer.Section(), count: Self.count); m.initialize(repeating: 0, count: Self.count * 2 * channels)
            return Chain(sections: s, memory: m)
        }
        now = chain(); next = chain()
        fresh = .allocate(capacity: EqualizerSound.size); fresh.initialize(repeating: 0, count: EqualizerSound.size)
        if load(&now) { left = 0 }              // a track starts with the setting there is
    }
    deinit { for c in [now, next] { c.sections.deallocate(); c.memory.deallocate() }; fresh.deallocate() }

    private func load(_ c: inout Chain) -> Bool {
        guard sound.read(&seen, into: fresh) else { return false }
        c.flat = true
        for i in 0..<Self.count {
            if fresh[i] != 0 { c.flat = false }
            c.sections[i] = Equalizer.section(i, fresh[i], rate: rate)
        }
        c.factor = fresh[Self.count]
        return true
    }

    /// The track jumped to another place: what the filters remember belongs to the old one.
    func forget() {
        now.memory.update(repeating: 0, count: Self.count * 2 * channels)
        next.memory.update(repeating: 0, count: Self.count * 2 * channels)
    }

    private static func run(_ x: Double, _ c: Chain, _ channel: Int) -> Double {
        if c.flat { return x }
        var v = x
        var m = c.memory + channel * count * 2
        for i in 0..<count {
            let s = c.sections[i], y = s.b0 * v + m[0]
            m[0] = s.b1 * v - s.a1 * y + m[1]
            m[1] = s.b2 * v - s.a2 * y
            v = y
            m += 2
        }
        v *= c.factor
        // the loudness leaves room for the curve; a short peak that still reaches the limit is rounded, not cut
        let size = abs(v)
        return size <= 0.95 ? v : (v < 0 ? -1 : 1) * (0.95 + 0.05 * tanh((size - 0.95) / 0.05))
    }

    /// `data(channel)`: its first sample; samples of a channel are `stride` apart.
    func process(frames: Int, stride: Int, data: (Int) -> UnsafeMutablePointer<Float>?) {
        if left == 0, load(&next) {
            next.memory.update(from: now.memory, count: Self.count * 2 * channels)
            left = Self.change
        }
        if left == 0, now.flat { return }
        let changing = min(frames, left)
        for ch in 0..<channels {
            guard let p = data(ch) else { continue }
            var at = 0
            for i in 0..<changing {
                let x = Double(p[at]), t = Double(Self.change - left + i + 1) / Double(Self.change), part = t * t * (3 - 2 * t)
                let old = Self.run(x, now, ch), new = Self.run(x, next, ch)
                p[at] = Float(old + (new - old) * part)
                at += stride
            }
            let rest = left <= frames && left > 0 ? next : now
            if frames > changing, !rest.flat { for _ in changing..<frames { p[at] = Float(Self.run(Double(p[at]), rest, ch)); at += stride } }
        }
        if left > 0 { left -= changing; if left == 0 { swap(&now, &next) } }
    }
}

/// Puts the equalizer between AVPlayer and the loudspeaker. It works for a file, not for an HLS stream (`OneFile` makes a file of it).
enum EqualizerTap {
    private final class Box {
        let sound: EqualizerSound
        var filter: EqualizerFilter?
        var stride = 1, apart = true, channels = 0
        init(_ s: EqualizerSound) { sound = s }
    }
    private static func box(_ tap: MTAudioProcessingTap) -> Box { Unmanaged<Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue() }

    /// nil: the system gave no tap (the track then plays as it is).
    static func mix(_ track: AVAssetTrack, _ sound: EqualizerSound) -> AVAudioMix? {
        var calls = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: Unmanaged.passRetained(Box(sound)).toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in Unmanaged<Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in
                let b = EqualizerTap.box(tap), f = format.pointee
                b.filter = nil
                guard f.mFormatID == kAudioFormatLinearPCM, f.mFormatFlags & kAudioFormatFlagIsFloat != 0, f.mBitsPerChannel == 32, (1...8).contains(f.mChannelsPerFrame) else { return }
                b.channels = Int(f.mChannelsPerFrame)
                b.apart = f.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
                b.stride = b.apart ? 1 : b.channels
                b.filter = EqualizerFilter(b.sound, rate: f.mSampleRate, channels: b.channels)
            },
            unprepare: { tap in EqualizerTap.box(tap).filter = nil },
            process: { tap, frames, _, list, got, flags in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, list, flags, nil, got) == noErr else { return }
                let b = EqualizerTap.box(tap)
                guard let filter = b.filter else { return }
                if flags.pointee & kMTAudioProcessingTapFlag_StartOfStream != 0 { filter.forget() }
                let buffers = UnsafeMutableAudioBufferListPointer(list), apart = b.apart
                func first(_ ch: Int) -> UnsafeMutablePointer<Float>? {
                    let i = apart ? ch : 0
                    guard i < buffers.count, let p = buffers[i].mData?.assumingMemoryBound(to: Float.self) else { return nil }
                    return apart ? p : p + ch
                }
                func top() -> Float { first(0).map { p in (0..<got.pointee).reduce(Float(0)) { max($0, abs(p[$1 * b.stride])) } } ?? 0 }
                if let m = b.sound.meter { m.v[0] = max(m.v[0], top()) }
                filter.process(frames: got.pointee, stride: b.stride, data: first)
                if let m = b.sound.meter { m.v[1] = max(m.v[1], top()); m.v[2] += Float(got.pointee) }
            })
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &calls, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) == noErr, let tap else {
            calls.clientInfo.map { Unmanaged<Box>.fromOpaque($0).release() }
            return nil
        }
        let p = AVMutableAudioMixInputParameters(track: track)
        p.audioTapProcessor = tap
        let m = AVMutableAudioMix()
        m.inputParameters = [p]
        return m
    }
}
