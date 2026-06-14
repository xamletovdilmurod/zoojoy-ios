import Foundation

/// Marketplace domain models — pet products + sellers + role
/// applications + seller team. Mirror the shapes returned by the Django
/// API (`lib/api/marketplace.ts` on the RN side). Decoded with the
/// global `.convertFromSnakeCase` strategy, so properties stay camelCase
/// with NO snake_case CodingKeys; enums get a tolerant `init(from:)`.

// MARK: - Sellers

struct SellerCard: Codable, Identifiable, Equatable {
    let id: Int
    let storeName: String
    let slug: String
    let city: String
    let isVerified: Bool
    let logoUrl: String
    let productsCount: Int

    var logoURL: URL? { logoUrl.isEmpty ? nil : URL(string: logoUrl) }
    var initial: String { storeName.first.map(String.init)?.uppercased() ?? "?" }
}

struct SellerDetail: Codable, Identifiable, Equatable {
    let id: Int
    let storeName: String
    let slug: String
    let city: String
    let isVerified: Bool
    let logoUrl: String
    let productsCount: Int
    let bio: String
    let address: String
    let phone: String
    let telegram: String
    let instagram: String
    let website: String
    let coverUrl: String
    let createdAt: Date
    /// Present only on the dashboard payload (`seller.is_active`).
    let isActive: Bool?

    var logoURL: URL? { logoUrl.isEmpty ? nil : URL(string: logoUrl) }
    var coverURL: URL? { coverUrl.isEmpty ? nil : URL(string: coverUrl) }
    var initial: String { storeName.first.map(String.init)?.uppercased() ?? "?" }

    /// Telegram deep link, accepting either a full URL or a @handle.
    var telegramURL: URL? {
        guard !telegram.isEmpty else { return nil }
        if telegram.hasPrefix("http") { return URL(string: telegram) }
        let handle = telegram.replacingOccurrences(of: "@", with: "")
        return URL(string: "https://t.me/\(handle)")
    }
    var instagramURL: URL? { instagram.isEmpty ? nil : URL(string: instagram) }
    var phoneURL: URL? { phone.isEmpty ? nil : URL(string: "tel:\(phone)") }
}

// MARK: - Products

struct ProductImage: Codable, Identifiable, Equatable {
    let id: Int
    let imageUrl: String
    let order: Int
    var url: URL? { imageUrl.isEmpty ? nil : URL(string: imageUrl) }
}

struct ProductCard: Codable, Identifiable, Equatable {
    let id: Int
    let title: String
    let slug: String
    let priceUzs: Int
    let animalType: String
    let category: String
    let inStock: Bool
    let primaryImageUrl: String
    let seller: SellerCard
    let createdAt: Date

    var imageURL: URL? { primaryImageUrl.isEmpty ? nil : URL(string: primaryImageUrl) }
}

struct ProductDetail: Codable, Identifiable, Equatable {
    let id: Int
    let title: String
    let slug: String
    let priceUzs: Int
    let animalType: String
    let category: String
    let inStock: Bool
    let primaryImageUrl: String
    let createdAt: Date
    let description: String
    let status: String
    let viewsCount: Int
    let images: [ProductImage]
    let seller: SellerDetail

    /// Photo URLs in display order, falling back to the primary image.
    var gallery: [ProductImage] {
        if !images.isEmpty { return images.sorted { $0.order < $1.order } }
        if !primaryImageUrl.isEmpty {
            return [ProductImage(id: 0, imageUrl: primaryImageUrl, order: 0)]
        }
        return []
    }
}

/// Seller-owned product as returned by the `seller/me/products/`
/// endpoints — richer than the public card.
struct MyProduct: Codable, Identifiable, Equatable {
    let id: Int
    let title: String
    let slug: String
    let description: String
    let priceUzs: Int
    let animalType: String
    let category: String
    let status: String
    let inStock: Bool
    let viewsCount: Int
    let createdAt: Date
    let updatedAt: Date?
    let images: [ProductImage]
}

// MARK: - Role applications

enum MktRequestedRole: String, Codable, CaseIterable {
    case seller, shelterAdmin = "shelter_admin", volunteer

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MktRequestedRole(rawValue: raw) ?? .seller
    }
}

enum MktApplicationStatus: String, Codable {
    case pending, approved, rejected

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MktApplicationStatus(rawValue: raw) ?? .pending
    }
}

struct RoleApplication: Codable, Identifiable, Equatable {
    let id: Int
    let requestedRole: MktRequestedRole
    let businessName: String
    let contactPhone: String
    let city: String
    let reason: String
    let acceptedRules: Bool
    let status: MktApplicationStatus
    let decisionNote: String
    let createdAt: Date
    let reviewedAt: Date?
}

// MARK: - Dashboard + analytics

struct SellerStats: Codable, Equatable {
    let activeProducts: Int
    let hiddenProducts: Int
    let totalViews: Int
    let unreadChats: Int
}

struct SellerDashboard: Codable, Equatable {
    let seller: SellerDetail
    let stats: SellerStats
    let recentProducts: [ProductCard]
}

struct MktChartItem: Codable, Identifiable, Equatable {
    let label: String
    let value: Int
    var id: String { label }
}

struct SellerAnalytics: Codable, Equatable {
    let topProducts: [MktChartItem]
    let totals: Totals

    struct Totals: Codable, Equatable {
        let productsActive: Int
        let productsHidden: Int
        let totalViews: Int
        let chats30d: Int
    }
}

// MARK: - Team

struct TeamMember: Codable, Identifiable, Equatable {
    let id: Int
    let userId: Int
    let email: String
    let displayName: String
    let avatarUrl: String
    let isOwner: Bool
    let createdAt: Date

    var avatarURL: URL? { avatarUrl.isEmpty ? nil : URL(string: avatarUrl) }
    var initial: String { displayName.first.map(String.init)?.uppercased() ?? "?" }
}

// MARK: - List response

/// `listProducts` returns a custom page shape (NOT the DRF `Paginated`):
/// `{ results, page, per_page, total, has_more }`.
struct ProductPage: Codable, Equatable {
    let results: [ProductCard]
    let page: Int
    let perPage: Int
    let total: Int
    let hasMore: Bool
}

// MARK: - Display option tables (mirror the RN constant arrays)

enum MktOptions {
    /// Animal-type chips on the shop list (leading "Все" with empty value).
    static let animalFilters: [(value: String, label: String)] = [
        ("",          "Все"),
        ("cat",       "Кошки"),
        ("dog",       "Собаки"),
        ("bird",      "Птицы"),
        ("fish",      "Рыбы"),
        ("rodent",    "Грызуны"),
        ("reptile",   "Рептилии"),
        ("universal", "Универсальное"),
    ]

    /// Animal-type options in the product editor (no "Все").
    static let animalOptions: [(value: String, label: String)] = [
        ("cat", "Кошки"), ("dog", "Собаки"), ("bird", "Птицы"),
        ("fish", "Рыбы"), ("rodent", "Грызуны"), ("reptile", "Рептилии"),
        ("universal", "Универсальное"),
    ]

    static let categoryOptions: [(value: String, label: String)] = [
        ("food", "Корм"), ("toy", "Игрушки"), ("accessory", "Аксессуары"),
        ("hygiene", "Гигиена"), ("medication", "Лекарства"),
        ("housing", "Клетки / лежаки"), ("other", "Другое"),
    ]

    static let statusOptions: [(value: String, label: String)] = [
        ("active", "Активно"), ("out", "Нет в наличии"), ("hidden", "Скрыто"),
    ]

    /// Localized display label for an animal-type code.
    static func animalLabel(_ code: String) -> String {
        if code == "universal" { return "Универсальное" }
        return code.uppercased()
    }

    static func statusLabel(_ code: String) -> String {
        switch code {
        case "active":    return "Активно"
        case "out":       return "Нет в наличии"
        case "hidden":    return "Скрыто"
        case "moderated": return "На модерации"
        default:          return code
        }
    }
}
