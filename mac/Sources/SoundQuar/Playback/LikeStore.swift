import Foundation

/// Which tracks the user likes, for the like button of the app's own player. The whole list of ids is read once
/// (`/me/track_likes/ids`, checked in step N0: one answer holds them all) and kept; it is read again when it is older than
/// `maxAge`, because likes can also be changed on the site. A like made here updates it at once.
@MainActor
final class LikeStore {
    private var ids: Set<Int>?
    private var loadedAt = Date.distantPast
    private var loading: Task<Set<Int>?, Never>?
    private let fetch: @MainActor () async throws -> Set<Int>
    private let now: () -> Date
    private let maxAge: TimeInterval

    init(maxAge: TimeInterval = 120, now: @escaping () -> Date = Date.init, fetch: @escaping @MainActor () async throws -> Set<Int>) {
        self.fetch = fetch
        self.now = now
        self.maxAge = maxAge
    }

    /// True/false when it is known, nil when the list could not be read and nothing was saved.
    func isLiked(_ id: Int) async -> Bool? {
        if ids == nil || now().timeIntervalSince(loadedAt) > maxAge {
            if loading == nil {
                loading = Task { @MainActor [weak self] in
                    guard let self else { return nil }
                    defer { self.loading = nil }
                    guard let fresh = try? await self.fetch() else { return nil }
                    self.ids = fresh
                    self.loadedAt = self.now()
                    return fresh
                }
            }
            _ = await loading?.value
        }
        return ids.map { $0.contains(id) }       // a failed re-read keeps the older list
    }

    /// A like or unlike that went through.
    func set(_ id: Int, on: Bool) {
        if on { ids?.insert(id) } else { ids?.remove(id) }
    }
}
