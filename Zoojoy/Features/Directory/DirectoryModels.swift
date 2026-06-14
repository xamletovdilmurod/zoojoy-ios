import Foundation

/// Models for the Directory (vet clinics / services catalog) + Articles
/// (blog) domains. Mirrors the RN `lib/api/directory.ts` and
/// `lib/api/articles.ts` types. Global `.convertFromSnakeCase` decoding
/// is in effect, so properties are camelCase with no CodingKeys.

// MARK: - Directory

/// One emoji tile on the directory landing screen.
struct DirectoryCategory: Decodable, Identifiable {
    let value: String
    let label: String
    let emoji: String
    let sub: String
    let count: Int

    var id: String { value }
}

/// Compact directory entry shown in category / 24-7 lists.
struct DirectoryCard: Decodable, Identifiable {
    let id: Int
    let slug: String
    let category: String
    let name: String
    let city: String
    let isVerified: Bool
    let isEmergency: Bool
    let logoUrl: String
    let description: String
}

/// A phone number with an optional moderator-supplied eyebrow
/// ("регистратура", "WhatsApp", "экстренная"). Empty string when untagged.
struct DirectoryPhone: Decodable, Hashable {
    let number: String
    let label: String
}

/// Full directory entry shown on the detail screen.
struct DirectoryDetail: Decodable, Identifiable {
    let id: Int
    let slug: String
    let category: String
    let name: String
    let city: String
    let isVerified: Bool
    let isEmergency: Bool
    let logoUrl: String
    let description: String

    let address: String
    let hoursText: String
    /// New shape — one chip per row on the detail screen.
    let phones: [DirectoryPhone]
    /// Back-compat single number kept for older deploys.
    let phone: String
    let telegram: String
    let instagram: String
    let facebook: String
    let website: String
    let channelUrl: String
    let coverUrl: String

    /// Prefer the new `phones[]` array; fall back to the legacy single
    /// `phone` string so we don't break on older deploys.
    var resolvedPhones: [DirectoryPhone] {
        if !phones.isEmpty { return phones }
        if !phone.isEmpty { return [DirectoryPhone(number: phone, label: "")] }
        return []
    }

    /// Normalized Telegram link — handles "@nick", "nick" or a full URL.
    var telegramURL: String {
        guard !telegram.isEmpty else { return "" }
        if telegram.hasPrefix("http") { return telegram }
        let handle = telegram.hasPrefix("@") ? String(telegram.dropFirst()) : telegram
        return "https://t.me/\(handle)"
    }

    /// Public web URL used by the Share sheet.
    var shareURL: String {
        "https://www.zoojoy.uz/directory/\(category)/\(slug)/"
    }
}

/// Heuristic: a phone tagged "экстренная" / "emergency" / "24" reads as
/// the emergency line and gets a red glyph + red eyebrow.
func dirIsEmergencyLabel(_ label: String) -> Bool {
    let l = label.lowercased()
    return l.contains("экстр") || l.contains("emerg") || l.contains("24")
}

/// Russian category label for the detail-screen eyebrow.
func dirCategoryDetailLabel(_ value: String) -> String {
    switch value {
    case "vet":          return "Ветеринария"
    case "ngo":          return "ННО / сообщество"
    case "boarding":     return "Передержка / отель"
    case "grooming":     return "Грумминг"
    case "vet_store":    return "Вет-магазин"
    case "vet_pharmacy": return "Вет-аптека"
    case "channel":      return "Канал / группа"
    case "pet_friendly": return "Pet-friendly заведения"
    default:             return "Справочник"
    }
}

/// Russian category title for the category-list screen header.
func dirCategoryListTitle(_ value: String) -> String {
    switch value {
    case "vet":          return "Ветеринары"
    case "ngo":          return "Сообщества защиты"
    case "boarding":     return "Передержки и отели"
    case "grooming":     return "Грумминг"
    case "vet_store":    return "Вет-магазины"
    case "vet_pharmacy": return "Вет-аптеки"
    case "channel":      return "Каналы и группы"
    case "pet_friendly": return "Pet-friendly заведения"
    default:             return "Справочник"
    }
}

/// Options for the submit-an-entry category picker. Mirrors the RN
/// `CATEGORIES` tuple list (value, Russian label).
let dirSubmitCategories: [(value: String, label: String)] = [
    ("vet", "Ветеринария"),
    ("ngo", "ННО / сообщество"),
    ("boarding", "Передержка / отель"),
    ("grooming", "Грумминг"),
    ("vet_store", "Вет-магазин"),
    ("vet_pharmacy", "Вет-аптека"),
    ("channel", "Канал / группа"),
    ("pet_friendly", "Pet-friendly заведения"),
]

/// Result of submitting a new directory entry.
struct DirectorySubmitResult: Decodable {
    let id: Int
    let slug: String
    let status: String
}

// MARK: - Articles

/// Blog card shown in the list.
struct ArticleCard: Decodable, Identifiable {
    let id: Int
    let slug: String
    let category: String
    let categoryLabel: String
    let title: String
    let summary: String
    let coverUrl: String?
    let readMinutes: Int
    let viewCount: Int
    let isFeatured: Bool
    let publishedAt: Date?
    let authorName: String?
}

/// Full article — card fields plus the HTML body.
struct ArticleDetail: Decodable, Identifiable {
    let id: Int
    let slug: String
    let category: String
    let categoryLabel: String
    let title: String
    let summary: String
    let coverUrl: String?
    let readMinutes: Int
    let viewCount: Int
    let isFeatured: Bool
    let publishedAt: Date?
    let authorName: String?

    let bodyHtml: String
    let sourceUrl: String?
    let lang: String

    var shareURL: String { "https://www.zoojoy.uz/articles/\(slug)/" }
}

/// A blog category filter chip.
struct ArticleCategory: Decodable, Identifiable {
    let key: String
    let label: String

    var id: String { key }
}

/// Top-level shape of `GET /articles/`.
struct ArticleListResponse: Decodable {
    let items: [ArticleCard]
    let categories: [ArticleCategory]
    let lang: String
}
