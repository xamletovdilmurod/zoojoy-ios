import Foundation

/// The home landing screen has no dedicated boot/home endpoint — RN's
/// `app/(app)/index.tsx` composes it from the same `animals/` feed and
/// `adoption-requests/` list every other surface uses. `HomeAPI` is a
/// thin facade over `AnimalsAPI` so the home view-model reads from one
/// place and stays decoupled from the Animals call signatures.
enum HomeAPI {
    /// Stable cache keys for the home surface. Read these synchronously on
    /// appear (`ResponseCache.shared.list(for:)`) for an instant first paint.
    static let feedCacheKey = "home.feed"
    static let adoptionRequestsCacheKey = "home.adoptionRequests"
    static let unreadCacheKey = "home.unread"
    static let openMissionsCacheKey = "home.openMissions"

    /// Page 1 of the feed plus the TOTAL number of active listings from the
    /// DRF envelope. The home screen states that total out loud ("347 ищут
    /// дом"), so it has to be the real count, not the size of one page.
    struct FeedPage {
        let animals: [Animal]
        let total: Int
    }

    /// The public landing feed: active listings, optionally scoped to a
    /// city. Page 1 only — the home shows a hero + a short "Новые"
    /// carousel; the full list lives in the catalog. Persisted to the
    /// cache so the hero + rail repaint instantly on the next launch.
    static func fetchFeedPage(city: String? = nil) async throws -> FeedPage {
        let data = try await APIClient.shared.requestData(
            "animals/",
            query: [
                "city": city,
                "status": "active",
                "page": "1",
            ]
        )
        ResponseCache.shared.store(data, for: feedCacheKey)
        let animals: [Animal] = APIClient.decodeList(data)
        let envelope = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return FeedPage(animals: animals, total: envelope?["count"] as? Int ?? animals.count)
    }

    /// Volunteer missions still looking for someone. Drives the live count on
    /// the home invitation card; a soft extra, so callers swallow failures.
    static func fetchOpenMissions() async throws -> [Mission] {
        try await VolunteerAPI.listMissions(.init(status: "open"),
                                            cacheKey: openMissionsCacheKey)
    }

    /// All adoption requests visible to the current user, used to derive
    /// the actionable "Заявки на питомцев" banner badge.
    static func fetchAdoptionRequests() async throws -> [AdoptionRequest] {
        try await APIClient.shared.requestListCached(
            "adoption-requests/",
            query: ["role": "all"],
            cacheKey: adoptionRequestsCacheKey
        )
    }

    /// Unread-notification counter that feeds the header bell badge,
    /// mirroring RN's `getUnreadCount` poll.
    static func fetchUnreadCount() async throws -> Int {
        try await NotificationsAPI.unreadCount().count
    }

    /// How full the signed-in profile is, straight from `/users/me/` — the
    /// server owns the arithmetic (`accounts/profile_completion.py`), the nudge
    /// only draws it. Nil on a server that predates the field, which reads as
    /// "nothing to nudge about".
    ///
    /// The body is written back to the profile AuthStore instant-boots from, so
    /// the next launch seeds the ring with the percentage the user actually
    /// finished on rather than the one they started the last session with.
    static func fetchProfileCompletion() async throws -> ProfileCompletion? {
        let data = try await APIClient.shared.requestData("users/me/")
        guard let me: User = APIClient.decodeObject(data) else { return nil }
        ResponseCache.shared.store(data, for: AuthStore.meCacheKey)
        return me.profileCompletion
    }
}
