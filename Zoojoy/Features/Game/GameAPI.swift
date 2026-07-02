import Foundation

/// ZooQuest network client — the location catch game. Snake_case JSON is
/// converted to camelCase by `APIClient.decoder`, so plain camelCase
/// properties map straight through (same as the chat models).
enum GameAPI {
    private static var api: APIClient { .shared }

    struct Creature: Decodable, Identifiable, Equatable {
        let id: Int
        let title: String
        let photoUrl: String?
        let lat: Double
        let lon: Double
        let catchRadiusM: Int
        let rarity: String
        let points: Int
        let placedByName: String?
        let distanceM: Int?
    }

    struct CaptureResult: Decodable {
        let caught: Bool?
        let new: Bool?
        let points: Int?
        let detail: String?
        let distanceM: Int?
        let catchRadiusM: Int?
        let creature: Creature?
    }

    struct CollectionItem: Decodable, Identifiable, Equatable {
        let id: Int
        let title: String
        let photoUrl: String?
        let rarity: String
        let points: Int
    }
    struct Collection: Decodable { let totalPoints: Int; let count: Int; let items: [CollectionItem] }

    struct LeaderRow: Decodable, Identifiable {
        var id: Int { rank }
        let rank: Int
        let name: String
        let catches: Int
        let points: Int
        let isMe: Bool
    }
    struct Leaderboard: Decodable { let leaderboard: [LeaderRow] }

    /// A real lost-pet report surfaced on the game map at the spot the pet
    /// was last seen (Decimal coords arrive as strings from the API).
    struct LostAnimalRef: Decodable, Equatable {
        let id: Int
        let title: String
        let species: String?
        let primaryImageUrl: String?
    }
    struct LostPet: Decodable, Identifiable, Equatable {
        let id: Int
        let animal: LostAnimalRef
        let lastSeenLabel: String?
        let lastSeenLat: String?
        let lastSeenLon: String?
        let notes: String?
        let contact: String?
        let rewardSum: Int?
        let photoUrl: String?
    }

    /// One row of the social feed: who found which creature, where and when.
    struct Find: Decodable, Identifiable, Equatable {
        let id: Int
        let hunterName: String
        let hunterAvatar: String?
        let creatureTitle: String
        let creaturePhoto: String?
        let rarity: String
        let points: Int
        let lat: Double
        let lon: Double
        let agoSeconds: Int
        let isMe: Bool
    }
    struct Finds: Decodable { let finds: [Find] }

    static func nearby(lat: Double, lon: Double, radiusKm: Double = 5) async throws -> [Creature] {
        try await api.request("game/creatures/nearby/?lat=\(lat)&lon=\(lon)&radius_km=\(radiusKm)")
    }

    private struct PlaceUnused: Encodable {}
    static func place(title: String, photo: Data, lat: Double, lon: Double, rarity: String) async throws -> Creature {
        let file = APIClient.MultipartFile(field: "photo", filename: "creature.jpg", mime: "image/jpeg", data: photo)
        return try await api.upload("game/creatures/",
                                    fields: ["title": title, "lat": String(lat), "lon": String(lon), "rarity": rarity],
                                    files: [file])
    }

    private struct CapBody: Encodable { let lat: Double; let lon: Double }
    static func capture(_ id: Int, lat: Double, lon: Double) async throws -> CaptureResult {
        try await api.request("game/creatures/\(id)/capture/", method: .post, body: CapBody(lat: lat, lon: lon))
    }

    static func collection() async throws -> Collection { try await api.request("game/collection/") }
    static func leaderboard() async throws -> Leaderboard { try await api.request("game/leaderboard/") }
    static func finds() async throws -> Finds { try await api.request("game/finds/") }
    static func lostPets() async throws -> [LostPet] { try await api.request("lost-pets/?all=1") }

    struct FoundResult: Decodable {
        let ok: Bool?
        let conversationId: Int?
        let pawsAwarded: Int?
        let detail: String?
    }
    private struct FoundBody: Encodable { let lat: Double?; let lon: Double? }
    /// "Я нашёл его": messages the owner (server opens the chat) + awards paws.
    static func reportFound(_ reportId: Int, lat: Double?, lon: Double?) async throws -> FoundResult {
        try await api.request("lost-pets/\(reportId)/found/", method: .post,
                              body: FoundBody(lat: lat, lon: lon))
    }
}
