import Foundation

/// The home landing screen has no dedicated boot/home endpoint — RN's
/// `app/(app)/index.tsx` composes it from the same `animals/` feed and
/// `adoption-requests/` list every other surface uses. `HomeAPI` is a
/// thin facade over `AnimalsAPI` so the home view-model reads from one
/// place and stays decoupled from the Animals call signatures.
enum HomeAPI {
    /// The public landing feed: active listings, optionally scoped to a
    /// city. Page 1 only — the home shows a hero + a short "Новые"
    /// carousel; the full list lives in the catalog.
    static func fetchFeed(city: String? = nil) async throws -> Paginated<Animal> {
        try await AnimalsAPI.fetchAnimals(.init(
            city: city,
            status: "active",
            page: 1
        ))
    }

    /// All adoption requests visible to the current user, used to derive
    /// the actionable "Заявки на питомцев" banner badge.
    static func fetchAdoptionRequests() async throws -> [AdoptionRequest] {
        try await AnimalsAPI.listAdoptionRequests(role: "all")
    }
}
