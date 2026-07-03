import Foundation

/// Models for the Directory (vet clinics / services catalog) + Articles
/// (blog) domains. Mirrors the RN `lib/api/directory.ts` and
/// `lib/api/articles.ts` types. Global `.convertFromSnakeCase` decoding
/// is in effect, so properties are camelCase with no CodingKeys.

// MARK: - Directory

/// One emoji tile on the directory landing screen.
struct DirectoryCategory: Decodable, Identifiable {
    let value: String
    var label: String = ""
    var emoji: String = ""
    var sub: String = ""
    var count: Int = 0

    var id: String { value }
}

/// Compact directory entry shown in category / 24-7 lists.
struct DirectoryCard: Decodable, Identifiable {
    let id: Int
    var slug: String = ""
    var category: String = ""
    var name: String = ""
    var city: String = ""
    var isVerified: Bool = false
    var isEmergency: Bool = false
    var logoUrl: String = ""
    var description: String = ""
    var address: String = ""
    var latitude: Double? = nil
    var longitude: Double? = nil
}

/// A phone number with an optional moderator-supplied eyebrow
/// ("регистратура", "WhatsApp", "экстренная"). Empty string when untagged.
struct DirectoryPhone: Decodable, Hashable {
    let number: String
    var label: String = ""
}

/// Full directory entry shown on the detail screen.
struct DirectoryDetail: Decodable, Identifiable {
    let id: Int
    var slug: String = ""
    var category: String = ""
    var name: String = ""
    var city: String = ""
    var isVerified: Bool = false
    var isEmergency: Bool = false
    var logoUrl: String = ""
    var description: String = ""

    var address: String = ""
    var hoursText: String = ""
    /// New shape — one chip per row on the detail screen.
    var phones: [DirectoryPhone] = []
    /// Back-compat single number kept for older deploys.
    var phone: String = ""
    var telegram: String = ""
    var instagram: String = ""
    var facebook: String = ""
    var website: String = ""
    var channelUrl: String = ""
    var coverUrl: String = ""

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
@MainActor
func dirCategoryDetailLabel(_ value: String) -> String {
    switch value {
    case "vet":          return t("directory.cat.vet", "Ветеринария")
    case "ngo":          return t("directory.cat.ngo", "ННО / сообщество")
    case "boarding":     return t("directory.cat.boarding", "Передержка / отель")
    case "grooming":     return t("directory.cat.grooming", "Грумминг")
    case "vet_store":    return t("directory.cat.vetStore", "Вет-магазин")
    case "vet_pharmacy": return t("directory.cat.vetPharmacy", "Вет-аптека")
    case "channel":      return t("directory.cat.channel", "Канал / группа")
    case "pet_friendly": return t("directory.cat.petFriendly", "Pet-friendly заведения")
    default:             return t("home.directoryTitle", "Справочник")
    }
}

/// Russian category title for the category-list screen header.
@MainActor
func dirCategoryListTitle(_ value: String) -> String {
    switch value {
    case "vet":          return t("directory.catList.vet", "Ветеринары")
    case "ngo":          return t("directory.catList.ngo", "Сообщества защиты")
    case "boarding":     return t("directory.catList.boarding", "Передержки и отели")
    case "grooming":     return t("directory.cat.grooming", "Грумминг")
    case "vet_store":    return t("directory.catList.vetStore", "Вет-магазины")
    case "vet_pharmacy": return t("directory.catList.vetPharmacy", "Вет-аптеки")
    case "channel":      return t("directory.catList.channel", "Каналы и группы")
    case "pet_friendly": return t("directory.cat.petFriendly", "Pet-friendly заведения")
    default:             return t("home.directoryTitle", "Справочник")
    }
}

/// Options for the submit-an-entry category picker. Mirrors the RN
/// `CATEGORIES` tuple list (value, localized label).
@MainActor
var dirSubmitCategories: [(value: String, label: String)] {
    [
        ("vet", t("directory.cat.vet", "Ветеринария")),
        ("ngo", t("directory.cat.ngo", "ННО / сообщество")),
        ("boarding", t("directory.cat.boarding", "Передержка / отель")),
        ("grooming", t("directory.cat.grooming", "Грумминг")),
        ("vet_store", t("directory.cat.vetStore", "Вет-магазин")),
        ("vet_pharmacy", t("directory.cat.vetPharmacy", "Вет-аптека")),
        ("channel", t("directory.cat.channel", "Канал / группа")),
        ("pet_friendly", t("directory.cat.petFriendly", "Pet-friendly заведения")),
    ]
}

/// Result of submitting a new directory entry.
struct DirectorySubmitResult: Decodable {
    let id: Int
    var slug: String = ""
    var status: String = ""
}

// MARK: - Articles

/// Blog card shown in the list.
struct ArticleCard: Decodable, Identifiable {
    let id: Int
    var slug: String = ""
    var category: String = ""
    var categoryLabel: String = ""
    var title: String = ""
    var summary: String = ""
    var coverUrl: String? = nil
    var readMinutes: Int = 0
    var viewCount: Int = 0
    var isFeatured: Bool = false
    var publishedAt: Date? = nil
    var authorName: String? = nil
}

/// Full article — card fields plus the HTML body.
struct ArticleDetail: Decodable, Identifiable {
    let id: Int
    var slug: String = ""
    var category: String = ""
    var categoryLabel: String = ""
    var title: String = ""
    var summary: String = ""
    var coverUrl: String? = nil
    var readMinutes: Int = 0
    var viewCount: Int = 0
    var isFeatured: Bool = false
    var publishedAt: Date? = nil
    var authorName: String? = nil

    var bodyHtml: String = ""
    var sourceUrl: String? = nil
    var lang: String = ""

    var shareURL: String { "https://www.zoojoy.uz/articles/\(slug)/" }
}

/// A blog category filter chip.
struct ArticleCategory: Decodable, Identifiable {
    let key: String
    var label: String = ""

    var id: String { key }
}

/// Top-level shape of `GET /articles/`.
struct ArticleListResponse: Decodable {
    var items: [ArticleCard] = []
    var categories: [ArticleCategory] = []
    var lang: String = ""
}
