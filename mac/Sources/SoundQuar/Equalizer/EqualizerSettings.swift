import Foundation

/// What the equalizer is set to, and the user's own presets. Kept as JSON; the Windows version keeps the same.
struct EqualizerSettings: Equatable {
    struct Own: Equatable, Identifiable { var id: String; var name: String; var gains: [Double] }

    var on = false
    var gains = Equalizer.ready[0].gains
    /// The key of a ready preset or the id of an own one; nil: sliders moved by hand and not saved.
    var chosen: String? = "flat"
    var own: [Own] = []

    var chosenOwn: Own? { own.first { $0.id == chosen } }
    /// An own preset is chosen, but the sliders were moved since.
    var changed: Bool { chosenOwn.map { $0.gains != gains } ?? false }
    /// There is something to save: not a ready preset and not an own one as it was saved.
    var unsaved: Bool { chosen == nil || changed }
    var full: Bool { own.count >= Equalizer.ownMost }

    // MARK: What the user does. Touching the presets or the sliders turns the equalizer on: it would be strange not to hear them.

    mutating func choose(_ key: String) {
        guard let g = Equalizer.ready.first(where: { $0.key == key })?.gains ?? own.first(where: { $0.id == key })?.gains else { return }
        gains = g; chosen = key; on = true
    }
    mutating func move(_ band: Int, to g: Double) {
        guard gains.indices.contains(band) else { return }
        let v = Equalizer.tidy(g)
        on = true
        guard gains[band] != v else { return }
        gains[band] = v
        if chosenOwn == nil { chosen = nil }              // a ready preset stays what it is
    }
    /// Saves the sliders under a new name.
    @discardableResult mutating func save(as raw: String, id: String = UUID().uuidString) -> Bool {
        guard !full, !own.contains(where: { $0.id == id }), !Equalizer.ready.contains(where: { $0.key == id }) else { return false }
        own.append(Own(id: id, name: Equalizer.name(raw, taken: own.map(\.name)), gains: gains))
        chosen = id
        return true
    }
    /// Saves the sliders into the chosen own preset.
    mutating func overwrite() {
        guard let i = own.firstIndex(where: { $0.id == chosen }) else { return }
        own[i].gains = gains
    }
    mutating func rename(_ id: String, to raw: String) {
        guard let i = own.firstIndex(where: { $0.id == id }) else { return }
        own[i].name = Equalizer.name(raw, taken: own.filter { $0.id != id }.map(\.name))
    }
    /// The sliders stay where they are.
    mutating func delete(_ id: String) {
        own.removeAll { $0.id == id }
        if chosen == id { chosen = nil }
    }

    // MARK: Kept on disk

    var json: String {
        let all: [String: Any] = ["on": on, "gains": gains, "chosen": chosen as Any? ?? NSNull(),
                                  "own": own.map { ["id": $0.id, "name": $0.name, "gains": $0.gains] as [String: Any] }]
        let d = try? JSONSerialization.data(withJSONObject: all, options: [.sortedKeys])
        return d.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Whatever cannot be read is left out; the rest stays.
    init(json: String?) {
        guard let d = json?.data(using: .utf8), let all = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        func numbers(_ v: Any?) -> [Double]? { (v as? [Any]).flatMap { a in Equalizer.tidy(a.map { ($0 as? NSNumber)?.doubleValue ?? .nan }) } }
        for case let o as [String: Any] in all["own"] as? [Any] ?? [] where own.count < Equalizer.ownMost {
            guard let id = o["id"] as? String, !id.isEmpty, let n = o["name"] as? String, let g = numbers(o["gains"]),
                  !own.contains(where: { $0.id == id }), !Equalizer.ready.contains(where: { $0.key == id }) else { continue }
            own.append(Own(id: id, name: Equalizer.name(n, taken: own.map(\.name)), gains: g))
        }
        on = all["on"] as? Bool ?? false
        if let g = numbers(all["gains"]) { gains = g } else { on = false; return }
        let c = all["chosen"] as? String
        if let r = Equalizer.ready.first(where: { $0.key == c }) { chosen = r.gains == gains ? c : nil }
        else { chosen = own.contains { $0.id == c } ? c : nil }
    }
    init() {}
}
