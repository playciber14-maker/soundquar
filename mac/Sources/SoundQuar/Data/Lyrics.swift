import Foundation

// The words of a song for the big "Сейчас играет" screen (0.15.0). They come from LRCLIB (https://lrclib.net), an open base that
// needs no key. It gets the title, the artist and the length of the playing track, so nothing is asked before the user says yes.
// The words are only shown: they stay in memory until the app quits and are never written to the disk.

/// One line and the second it is sung at; `until`: the base says that nobody sings from there on.
struct LyricLine: Equatable {
    var t: Double
    var text: String
    var until: Double?
}

enum Lyrics: Equatable {
    /// Every line has its second.
    case timed([LyricLine])
    /// Only the words, in order ("" is an empty line).
    case loose([String])
}

/// What LRCLIB knows about one recording.
struct LyricRecord: Equatable {
    var title = "", artist = "", duration = 0.0, instrumental = false
    var plain: String?, synced: String?

    init(title: String, artist: String, duration: Double, instrumental: Bool = false, plain: String? = nil, synced: String? = nil) {
        (self.title, self.artist, self.duration, self.instrumental, self.plain, self.synced) = (title, artist, duration, instrumental, plain, synced)
    }
    init?(json: Any) {
        guard let d = json as? [String: Any], let t = d["trackName"] as? String ?? d["name"] as? String, let a = d["artistName"] as? String else { return nil }
        self.init(title: t, artist: a, duration: (d["duration"] as? NSNumber)?.doubleValue ?? 0, instrumental: (d["instrumental"] as? NSNumber)?.boolValue ?? false,
                  plain: d["plainLyrics"] as? String, synced: d["syncedLyrics"] as? String)
    }
}

/// How a SoundCloud title becomes a question to the base, and which answers are the same recording. No network here.
/// The Windows version has the same rules (app/src/lib/lyrics.ts); scripts/lyrics-cases.json checks both.
enum LyricRules {
    struct Ask: Equatable { var title: String, artist: String }

    /// Another recording of the song: these words must be on both sides or on none.
    static let versions: Set<String> = ["remix", "rmx", "slowed", "sped", "speed", "nightcore", "live", "acoustic", "instrumental", "edit", "mix", "version", "cover", "demo", "reverb", "vip",
                                        "bootleg", "mashup", "flip", "dub", "karaoke", "ремикс", "кавер", "акустика", "минус"]
    private static let noise = #"(?:feat|ft|featuring|prod|p|official|video|audio|out now|yt|youtube|premiere|free|clip|from|lyrics?|soundtrack|ost|bonus|explicit|original mix|remaster(?:ed)?|при уч|при участии|премьера|клип)"#
    /// How far the length of the recording may be from the track's, seconds.
    static let slack = 3.0
    /// The base takes tracks up to an hour long.
    static let longest = 3600.0

    // MARK: Words

    /// Small letters, digits and single spaces.
    static func norm(_ s: String) -> String {
        let low = s.precomposedStringWithCompatibilityMapping.lowercased().replacingOccurrences(of: "ё", with: "е")
        return String(String.UnicodeScalarView(low.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? $0 : " " })).split(separator: " ").joined(separator: " ")
    }
    private static let letters: [Character: String] = ["а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o",
                                                       "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sch", "ъ": "", "ы": "y", "ь": "", "э": "e",
                                                       "ю": "yu", "я": "ya", "і": "i", "ї": "yi", "є": "ye", "ґ": "g"]
    /// The same in Latin letters: "Молчат Дома" and "Molchat Doma" are one band.
    static func latin(_ normal: String) -> String { normal.map { letters[$0] ?? String($0) }.joined() }

    private static func words(_ s: String) -> Set<String> { Set(norm(s).split(separator: " ").map(String.init)) }
    private static func cut(_ s: String, _ pattern: String, _ with: String = "") -> String {
        s.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
    }
    private static func hasVersion(_ s: String) -> Bool { !words(cut(s, "original mix")).isDisjoint(with: versions) }

    /// The title without "(feat. …)", "[prod. …]", "(Official Video)" and signs. "(X Remix)" stays: that is another recording.
    static func clean(_ title: String) -> String {
        var s = String(String.UnicodeScalarView(title.unicodeScalars.filter { !$0.properties.isEmojiPresentation && $0.value != 0xFE0F && $0.value != 0x200D }))
        for (open, close) in [("(", ")"), ("[", "]"), ("{", "}")] {
            var from = s.startIndex
            while let a = s.range(of: open, range: from..<s.endIndex), let b = s.range(of: close, range: a.upperBound..<s.endIndex) {
                let inside = String(s[a.upperBound..<b.lowerBound])
                let empty = norm(inside).isEmpty, noisy = inside.range(of: #"(?<![\p{L}\p{N}])"# + noise + #"(?![\p{L}\p{N}])"#, options: [.regularExpression, .caseInsensitive]) != nil
                if empty || noisy && !hasVersion(inside) {
                    let at = s.distance(from: s.startIndex, to: a.lowerBound)
                    s.replaceSubrange(a.lowerBound..<b.upperBound, with: " ")
                    from = s.index(s.startIndex, offsetBy: at)
                } else { from = b.upperBound }
            }
        }
        s = cut(s, #"\s+(?:feat|ft|featuring|prod)(?:\.|\s+by\s|\s).*?(?=\s[-–—]\s|[(\[]|$)"#, " ")
        s = cut(s, #"\s*(?:\||//).*$"#)
        s = cut(s, #"\s+"#, " ")
        return s.trimmingCharacters(in: CharacterSet(charactersIn: " -–—_\"«»“”*~.,"))
    }

    /// The first name of "A, B & C", without "(@name)" and "Official".
    static func artist(_ name: String) -> String {
        var s = cut(name, #"\s*[(\[]@.*?[)\]]"#)
        s = cut(s, #"\s*(?:,|&|;|\sfeat\.?\s|\sft\.?\s|\s[xх×]\s).*$"#)
        s = cut(s, #"\s+(?:official|music|vevo|topic|официальный)\s*$"#)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " -–—_\"«»“”*~"))
        return s.isEmpty ? name.trimmingCharacters(in: .whitespaces) : s
    }

    private static func alike(_ a: String, _ b: String) -> Bool {
        let x = latin(norm(a)), y = latin(norm(b))
        return !x.isEmpty && !y.isEmpty && (" " + x + " ").contains(" " + y + " ") || !x.isEmpty && !y.isEmpty && (" " + y + " ").contains(" " + x + " ")
    }

    /// What to ask, the likeliest first. `credit`: the artist of the release (`publisher_metadata`), `user`: whose page it is on.
    static func asks(title raw: String, user: String, credit: String?) -> [Ask] {
        let title = clean(raw), who = artist((credit?.isEmpty ?? true) ? user : credit!)
        guard !norm(title).isEmpty else { return [] }
        let whole = Ask(title: title, artist: who)
        guard let dash = title.range(of: #"\s+[-–—]\s+"#, options: .regularExpression) else { return norm(who).isEmpty ? [] : [whole] }
        let left = String(title[..<dash.lowerBound]), right = String(title[dash.upperBound...])
        guard !norm(left).isEmpty, !norm(right).isEmpty else { return [whole] }
        if hasVersion(right), norm(right).split(separator: " ").count <= 3 { return [whole] }             // "Song - Slowed"
        let names = [credit, user].compactMap { $0 }.filter { !$0.isEmpty }
        if names.contains(where: { alike(left, $0) }) { return [Ask(title: right, artist: artist(left))] }
        if names.contains(where: { alike(right, $0) }) { return [Ask(title: left, artist: artist(right))] }
        return [Ask(title: right, artist: artist(left)), whole]
    }

    // MARK: The same recording?

    private static func core(_ s: String) -> String {
        let bare = cut(clean(s), #"\s*[(\[{].*?[)\]}]"#, " ")
        let n = latin(norm(bare))
        return n.isEmpty ? latin(norm(s)) : n
    }
    private static let small: Set<String> = ["the", "and", "dj", "mc", "feat", "ft", "music", "official", "records", "a", "i", "и"]

    static func same(_ r: LyricRecord, _ ask: Ask, title: String, user: String, credit: String?, duration: Double) -> Bool {
        guard duration > 0, r.duration > 0, abs(r.duration - duration) <= slack else { return false }
        guard words(cut(title, "original mix")).intersection(versions) == words(cut(r.title, "original mix")).intersection(versions) else { return false }
        let a = core(r.title), b = core(ask.title)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a != b {
            let (short, long) = a.count < b.count ? (a, b) : (b, a)
            guard (" " + long + " ").contains(" " + short + " "), short.count * 2 >= long.count else { return false }
        }
        // the artist: at least one real word of the name is somewhere at the track
        let near = latin(norm([ask.artist, title, user, credit ?? ""].joined(separator: " "))).split(separator: " ").map(String.init)
        let have = Set(near), name = latin(norm(r.artist)).split(separator: " ").map(String.init), real = name.filter { !small.contains($0) }
        if real.contains(where: have.contains) { return true }
        let joined = name.joined()                                   // "Face" and "F A C E"
        return joined.count > 2 && near.joined().contains(joined)
    }

    /// The best of the answers: words with seconds before plain ones, then the nearest length. nil: none is this recording;
    /// `.some(nil)`: it is, and it has no words.
    static func pick(_ list: [LyricRecord], _ ask: Ask, title: String, user: String, credit: String?, duration: Double) -> Lyrics?? {
        let mine = list.filter { same($0, ask, title: title, user: user, credit: credit, duration: duration) }.sorted { abs($0.duration - duration) < abs($1.duration - duration) }
        for r in mine { if let s = r.synced, case let l = lrc(s, duration: duration), l.count > 1 { return .timed(l) } }
        for r in mine { if let p = r.plain, let l = loose(p) { return .loose(l) } }
        return mine.contains(where: \.instrumental) ? .some(nil) : nil
    }

    // MARK: Reading

    private static let stamps = try! NSRegularExpression(pattern: #"^\s*((?:\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]\s*)+)(.*)$"#)
    private static let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)

    /// "[01:02.34] words", one line or several stamps before one line; an empty line is a silence.
    static func lrc(_ text: String, duration: Double = 0) -> [LyricLine] {
        var all: [(t: Double, order: Int, text: String)] = [], shift = 0.0
        for raw in text.replacingOccurrences(of: "\r", with: "\n").split(separator: "\n").prefix(3000) {
            let s = String(raw), n = s as NSString, whole = NSRange(location: 0, length: n.length)
            if let o = s.range(of: #"^\s*\[offset:\s*[+-]?\d+\s*\]"#, options: [.regularExpression, .caseInsensitive]) {
                shift = (Double(s[o].filter { $0.isNumber || $0 == "-" }) ?? 0) / 1000             // plus: the words come earlier
                continue
            }
            guard let m = stamps.firstMatch(in: s, range: whole) else { continue }
            let words = tidy(cut(n.substring(with: m.range(at: 2)), #"<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>"#))
            for q in stamp.matches(in: s, range: m.range(at: 1)) {
                func part(_ i: Int) -> String? { q.range(at: i).location == NSNotFound ? nil : n.substring(with: q.range(at: i)) }
                let f = part(3)
                let t = (Double(part(1)!) ?? 0) * 60 + (Double(part(2)!) ?? 0) + (f.flatMap(Double.init) ?? 0) / pow(10, Double(f?.count ?? 0))
                all.append((max(0, t - shift), all.count, words))
            }
        }
        all.sort { ($0.t, $0.order) < ($1.t, $1.order) }
        var out: [LyricLine] = []
        for l in all where duration <= 0 || l.t < duration {
            if l.text.isEmpty { if let last = out.indices.last, out[last].until == nil, l.t > out[last].t { out[last].until = l.t }; continue }
            if let last = out.indices.last, l.t - out[last].t < 0.05 { if out[last].text != l.text { out[last].text += "\n" + l.text }; continue }       // a line and its translation
            out.append(LyricLine(t: l.t, text: l.text))
        }
        return Array(out.prefix(600))
    }

    static func loose(_ text: String) -> [String]? {
        var out: [String] = []
        for l in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).prefix(1000) {
            let s = tidy(String(l))
            if !s.isEmpty || out.last?.isEmpty == false { out.append(s) }
        }
        while out.last?.isEmpty == true { out.removeLast() }
        return out.count > 1 ? out : nil
    }

    private static func tidy(_ s: String) -> String {
        let t = cut(s, #"\s+"#, " ").trimmingCharacters(in: .whitespaces)
        return norm(t).isEmpty ? "" : String(t.prefix(240))
    }
}

/// Asks LRCLIB about one track.
struct LyricsClient {
    enum Failure: Error, Equatable { case busy(Double), closed }

    /// The app's own connection: not the go-between (it lets nothing but SoundCloud through), no cookies, no files.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCache = nil
        c.timeoutIntervalForRequest = 10; c.timeoutIntervalForResource = 20
        return URLSession(configuration: c)
    }()
    /// LRCLIB wants every program to name itself with its version and a page (https://lrclib.net/docs).
    static let agent = "SoundQuar v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") (https://github.com/playciber14-maker/soundquar)"
    static let host = "lrclib.net"

    var fetch: (URLRequest) async throws -> (Data, URLResponse) = { try await LyricsClient.session.data(for: $0) }
    /// Between two questions about one track.
    var pause: (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }

    static func request(_ path: String, _ query: [(String, String)]) -> URLRequest {
        var c = URLComponents(); c.scheme = "https"; c.host = host; c.path = path
        c.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")          // a plus would be read as a space
        var r = URLRequest(url: c.url!)
        r.setValue(agent, forHTTPHeaderField: "User-Agent"); r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    /// nil: the base does not have it (404).
    private func ask(_ path: String, _ query: [(String, String)]) async throws -> Any? {
        let (data, response) = try await fetch(Self.request(path, query))
        guard let h = response as? HTTPURLResponse else { throw Failure.closed }
        switch h.statusCode {
        case 200:
            guard data.count < 8 << 20, let j = try? JSONSerialization.jsonObject(with: data) else { throw Failure.closed }
            return j
        case 400, 404: return nil
        case 429, 503: throw Failure.busy(min(600, max(1, (h.value(forHTTPHeaderField: "Retry-After")).flatMap(Double.init) ?? 5)))
        default: throw Failure.closed
        }
    }

    /// The words of the track, or nil when there are none. Throws when the base could not be asked.
    func lyrics(title: String, user: String, credit: String?, duration: Double) async throws -> Lyrics? {
        guard duration >= 20, duration <= LyricRules.longest else { return nil }
        let asks = LyricRules.asks(title: title, user: user, credit: credit)
        var plain: Lyrics?, first = true
        func step(_ ask: LyricRules.Ask, _ path: String, _ query: [(String, String)]) async throws -> Lyrics?? {
            if !first { await pause(0.25) }
            first = false
            try Task.checkCancellation()
            guard let j = try await self.ask(path, query) else { return nil }
            let list = (j as? [Any] ?? [j]).compactMap(LyricRecord.init(json:))
            return LyricRules.pick(list, ask, title: title, user: user, credit: credit, duration: duration)
        }
        func done(_ l: Lyrics??) -> Lyrics?? {
            guard let l else { return nil }
            if case .loose? = l { plain = plain ?? l; return nil }          // perhaps another record has the seconds too
            return l
        }
        for a in asks {
            if let l = done(try await step(a, "/api/get", [("track_name", a.title), ("artist_name", a.artist), ("duration", String(Int(duration.rounded())))])) { return l }
            if let l = done(try await step(a, "/api/search", [("track_name", a.title), ("artist_name", a.artist)])) { return l }
        }
        if plain == nil, let a = asks.first, let l = done(try await step(a, "/api/search", [("q", a.title + " " + a.artist)])) { return l }
        return plain
    }
}

/// The words of the playing track, asked for only while the big screen is open and only after a yes.
@MainActor
final class LyricsModel: ObservableObject {
    enum State: Equatable {
        /// Not asked yet whether to look for words.
        case undecided
        /// Turned off in Settings, or "Не надо".
        case off
        case looking
        case none
        case ready(Lyrics)
    }
    /// What the base is asked about.
    struct Song: Equatable {
        var id: Int, title: String, user: String, credit: String?, duration: Double
        /// A 30-second piece: nobody says where in the song it begins, so no line would be in its place.
        var piece = false
    }

    @Published private(set) var state = State.off
    private(set) var song: Song?
    private var found: [Int: Lyrics?] = [:]
    private var task: Task<Void, Never>?
    private var closedUntil = 0.0
    private let client: LyricsClient
    private let load: () -> Bool?, save: (Bool) -> Void, now: () -> Double

    init(client: LyricsClient = LyricsClient(), load: @escaping () -> Bool? = { Prefs.lyrics }, save: @escaping (Bool) -> Void = { Prefs.lyrics = $0 },
         now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        (self.client, self.load, self.save, self.now) = (client, load, save, now)
    }

    /// The big screen shows this track (nil: it is closed).
    func show(_ s: Song?) {
        guard s != song else { if s != nil, task == nil { look() }; return }
        song = s
        task?.cancel(); task = nil
        look()
    }

    /// The answer to the question on the screen, or the switch in Settings.
    func decide(_ yes: Bool) { save(yes); task?.cancel(); task = nil; look() }

    /// The switch in Settings was moved while the screen was closed or open.
    func chosen() { if load() == false || state == .off || state == .undecided { task?.cancel(); task = nil; look() } }
    /// "Текст" pressed while the search is off: the question comes once more.
    func ask() { if song?.piece == false { set(.undecided) } }

    private func set(_ s: State) { if state != s { state = s } }

    private func look() {
        guard let s = song else { return }
        switch load() {
        case nil: set(s.piece ? .none : .undecided)
        case false?: set(.off)
        case true?:
            if let l = found[s.id] { set(l.map { .ready($0) } ?? .none); return }
            if s.piece || s.duration < 20 || s.duration > LyricRules.longest { set(.none); return }
            set(.looking)
            task = Task { [weak self, client] in
                // the first half a second: "Next" pressed several times asks only about the last one
                await client.pause(0.5)
                for turn in 0..<3 {
                    guard let self, !Task.isCancelled else { return }
                    let wait = self.closedUntil - self.now()
                    if wait > 0 { await client.pause(wait); guard !Task.isCancelled else { return } }
                    do {
                        let l = try await client.lyrics(title: s.title, user: s.user, credit: s.credit, duration: s.duration)
                        guard !Task.isCancelled, self.song == s else { return }
                        self.found[s.id] = .some(l)
                        self.task = nil
                        self.set(l.map { .ready($0) } ?? .none)
                        return
                    } catch LyricsClient.Failure.busy(let after) {
                        // the base asks to wait; the random part keeps many programs from coming back at the same moment
                        self.closedUntil = max(self.closedUntil, self.now() + after * Double.random(in: 1...1.3))
                        if turn == 0, !Task.isCancelled { self.set(.none) }
                    } catch { break }
                }
                // not reached: the screen goes on without words, the next opening asks again
                guard let self, !Task.isCancelled, self.song == s else { return }
                self.task = nil
                self.set(.none)
            }
        }
    }

    /// Checks: the question on its way.
    func settled() async { await task?.value }
    /// Preview pictures.
    func showPreview(_ s: State) { state = s }
}
