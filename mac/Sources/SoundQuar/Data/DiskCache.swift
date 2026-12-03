import Foundation

/// Saved page data, so the Library and Catalog open instantly and refresh in the background.
/// Only what the pages display is stored (titles, links, covers, counts); never tokens or headers.
/// Files live in ~/Library/Application Support/SoundQuar/cache/. Anything unreadable is ignored.
enum DiskCache {
    /// Bump when a saved shape changes in a way old files cannot be read into.
    static let formatVersion = 1

    struct Envelope<T: Codable>: Codable {
        var version: Int
        var savedAt: Date
        var userId: Int?
        var value: T
    }

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SoundQuar/cache", isDirectory: true)
    }

    static func url(_ name: String, in dir: URL? = nil) -> URL {
        (dir ?? directory).appendingPathComponent(name + ".json")
    }

    static func save<T: Codable>(_ value: T, name: String, userId: Int?, now: Date = Date(), in dir: URL? = nil) {
        if AppMode.preview && dir == nil { return }    // preview renders never overwrite the user's saved pages
        let env = Envelope(version: formatVersion, savedAt: now, userId: userId, value: value)
        let target = url(name, in: dir)
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .secondsSince1970
            try enc.encode(env).write(to: target, options: .atomic)
        } catch {
            NSLog("[SoundQuar] cache save failed (%@)", name)
        }
    }

    /// The saved value, or nil if there is none, it is unreadable, or it has another format version.
    static func load<T: Codable>(_ type: T.Type, name: String, in dir: URL? = nil) -> Envelope<T>? {
        guard let data = try? Data(contentsOf: url(name, in: dir)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard let env = try? dec.decode(Envelope<T>.self, from: data), env.version == formatVersion else { return nil }
        return env
    }

    static func clear(in dir: URL? = nil) {
        try? FileManager.default.removeItem(at: dir ?? directory)
    }
}
