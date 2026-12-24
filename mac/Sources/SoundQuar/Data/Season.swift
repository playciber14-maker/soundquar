import Foundation

/// The New Year outfit of "На рёбрах": the fir tree of ribs, toys, the garland. On by itself from December 1 to January 14.
enum Season {
    static let key = "ribsNewYear"
    enum Mode: String, CaseIterable, Identifiable {
        case season, always, off
        var id: String { rawValue }
        var title: String { ["По сезону", "Всегда", "Выключен"][Self.allCases.firstIndex(of: self)!] }
    }

    static func inSeason(_ d: Date, _ cal: Calendar = .current) -> Bool {
        let c = cal.dateComponents([.month, .day], from: d)
        return c.month == 12 || (c.month == 1 && (c.day ?? 99) <= 14)
    }
    static func dressed(_ mode: String, _ d: Date = AppMode.now) -> Bool {
        switch Mode(rawValue: mode) ?? .season { case .always: return true; case .off: return false; case .season: return inSeason(d) }
    }
    /// Strokes on the table: one for every day until the New Year comes, one on December 31.
    /// nil in the first two weeks of January, when it has come.
    static func daysLeft(_ d: Date, _ cal: Calendar = .current) -> Int? {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        if c.month == 1, (c.day ?? 99) <= 14 { return nil }
        guard let y = c.year, let first = cal.date(from: DateComponents(year: y + 1, month: 1, day: 1)) else { return nil }
        return cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: first)).day
    }
}
