import Foundation

/// A track's waveform from SoundCloud (wave.sndcdn.com JSON: width, height, samples), reduced to a
/// number of bars between 0 and 1 for drawing.
enum Waveform {
    /// As it came: the player bar and Home show it in a different number of bars.
    private static var cache: [URL: (samples: [Double], height: Double)] = [:]

    /// `bars` values in 0...1. Each bar is the loudest sample of its slice, divided by the file's height.
    static func reduce(samples: [Double], height: Double, bars: Int) -> [Double] {
        guard bars > 0, !samples.isEmpty else { return [] }
        let h = height > 0 ? height : (samples.max() ?? 1)
        return (0..<bars).map { i in
            let a = i * samples.count / bars, b = max(a + 1, (i + 1) * samples.count / bars)
            let peak = samples[a..<min(b, samples.count)].max() ?? 0
            return min(1, max(0, peak / max(1, h)))
        }
    }

    /// Loads and reduces a waveform; remembered for the session. Only wave.sndcdn.com is fetched.
    @MainActor
    static func load(_ url: URL?, bars: Int = 180) async -> [Double] {
        if AppMode.preview, let url, url.host == PreviewFixtures.host { return PreviewFixtures.waveform(seed: url.path, bars: bars) }
        guard let w = await fetch(url) else { return [] }
        return reduce(samples: w.samples, height: w.height, bars: bars)
    }

    /// Every value SoundCloud has (usually 1800), 0...1: the tape of the big screen.
    @MainActor
    static func all(_ url: URL?) async -> [Float] {
        if AppMode.preview, let url, url.host == PreviewFixtures.host { return PreviewFixtures.waveform(seed: url.path, bars: 1800).map(Float.init) }
        guard let w = await fetch(url), !w.samples.isEmpty else { return [] }
        let h = w.height > 0 ? w.height : w.samples.max() ?? 1
        return w.samples.map { Float(min(1, max(0, $0 / max(1, h)))) }
    }

    @MainActor
    private static func fetch(_ url: URL?) async -> (samples: [Double], height: Double)? {
        guard let url, url.host?.hasSuffix("sndcdn.com") == true else { return nil }
        if let c = cache[url] { return c }
        guard let (data, _) = try? await Net.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let samples = (json["samples"] as? [NSNumber])?.map(\.doubleValue) else { return nil }
        let w = (samples, (json["height"] as? NSNumber)?.doubleValue ?? 0)
        cache[url] = w
        return w
    }
}
