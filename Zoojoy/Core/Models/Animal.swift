import Foundation

/// One card in the `GET /animals/` feed. Field names match the
/// React Native `AnimalListItem` (decoded via convertFromSnakeCase).
struct Animal: Codable, Identifiable, Equatable {
    let id: Int
    let slug: String
    let title: String
    let species: Species
    let breed: String
    let ageMonths: Int?
    let gender: String
    let listingType: ListingType
    let price: Double?
    let status: String
    let city: String
    let isVaccinated: Bool
    let isSterilized: Bool
    let viewsCount: Int
    let primaryImage: String?
    let isSaved: Bool
    let owner: Owner
    let createdAt: Date
    let description: String
    let specialNeeds: String

    struct Owner: Codable, Equatable {
        let id: Int
        let displayName: String
        let avatarUrl: String?
    }

    var imageURL: URL? { primaryImage.flatMap(URL.init(string:)) }

    /// "2 года · Ташкент" style subtitle line.
    var subtitle: String {
        var parts: [String] = []
        if !breed.isEmpty { parts.append(breed) }
        if let age = ageMonths { parts.append(Self.ageString(months: age)) }
        if !city.isEmpty { parts.append(city) }
        return parts.joined(separator: " · ")
    }

    private static func ageString(months: Int) -> String {
        if months < 12 { return "\(months) мес." }
        let years = months / 12
        return "\(years) " + (years == 1 ? "год" : (years < 5 ? "года" : "лет"))
    }
}

extension Animal {
    /// Build a feed card from a freshly-created/updated detail so the home
    /// feed can show it instantly (optimistic insert) without a reload.
    init(detail d: AnimalDetail) {
        self.init(
            id: d.id, slug: d.slug, title: d.title, species: d.species,
            breed: d.breed, ageMonths: d.ageMonths, gender: d.gender,
            listingType: d.listingType, price: d.price, status: d.status,
            city: d.city, isVaccinated: d.isVaccinated, isSterilized: d.isSterilized,
            viewsCount: d.viewsCount, primaryImage: d.primaryImage, isSaved: d.isSaved,
            owner: d.owner, createdAt: d.createdAt ?? Date(), description: d.description,
            specialNeeds: d.specialNeeds)
    }
}

enum Species: String, Codable {
    case cat, dog, other
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Species(rawValue: raw) ?? .other
    }
    var label: String {
        switch self {
        case .cat: return "Кошка"
        case .dog: return "Собака"
        case .other: return "Питомец"
        }
    }
}

enum ListingType: String, Codable {
    case adoption, sale, free
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ListingType(rawValue: raw) ?? .adoption
    }
}

/// DRF page wrapper used across the API.
struct Paginated<T: Decodable>: Decodable {
    let count: Int
    let next: String?
    let previous: String?
    let results: [T]
}
