import Foundation

/// Marketplace domain models — pet products + sellers + role
/// applications + seller team. Mirror the shapes returned by the Django
/// API (`lib/api/marketplace.ts` on the RN side). Decoded with the
/// global `.convertFromSnakeCase` strategy, so properties stay camelCase
/// with NO snake_case CodingKeys; enums get a tolerant `init(from:)`.

// MARK: - Sellers

struct SellerCard: Codable, Identifiable, Equatable {
    let id: Int
    var storeName: String = ""
    var slug: String = ""
    var city: String = ""
    var isVerified: Bool = false
    var logoUrl: String = ""
    var productsCount: Int = 0

    var logoURL: URL? { logoUrl.isEmpty ? nil : URL(string: logoUrl) }
    var initial: String { storeName.first.map(String.init)?.uppercased() ?? "?" }
}

struct SellerDetail: Codable, Identifiable, Equatable {
    let id: Int
    var storeName: String = ""
    var slug: String = ""
    var city: String = ""
    var isVerified: Bool = false
    var logoUrl: String = ""
    var productsCount: Int = 0
    var bio: String = ""
    var address: String = ""
    var phone: String = ""
    var telegram: String = ""
    var instagram: String = ""
    var website: String = ""
    var coverUrl: String = ""
    var createdAt: Date? = nil
    /// Present only on the dashboard payload (`seller.is_active`).
    var isActive: Bool? = nil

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
    var imageUrl: String = ""
    var order: Int = 0
    var url: URL? { imageUrl.isEmpty ? nil : URL(string: imageUrl) }
}

struct ProductCard: Codable, Identifiable, Equatable {
    let id: Int
    var title: String = ""
    var slug: String = ""
    var priceUzs: Int = 0
    var animalType: String = ""
    var category: String = ""
    var inStock: Bool = false
    var primaryImageUrl: String = ""
    var seller: SellerCard = .init(id: 0)
    var createdAt: Date? = nil

    var imageURL: URL? { primaryImageUrl.isEmpty ? nil : URL(string: primaryImageUrl) }
}

struct ProductDetail: Codable, Identifiable, Equatable {
    let id: Int
    var title: String = ""
    var slug: String = ""
    var priceUzs: Int = 0
    var animalType: String = ""
    var category: String = ""
    var inStock: Bool = false
    var primaryImageUrl: String = ""
    var createdAt: Date? = nil
    var description: String = ""
    var status: String = ""
    var viewsCount: Int = 0
    @MktLossyArray var images: [ProductImage]
    var seller: SellerDetail = .init(id: 0)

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
    var title: String = ""
    var slug: String = ""
    var description: String = ""
    var priceUzs: Int = 0
    var animalType: String = ""
    var category: String = ""
    var status: String = ""
    var inStock: Bool = false
    var viewsCount: Int = 0
    var createdAt: Date? = nil
    var updatedAt: Date? = nil
    @MktLossyArray var images: [ProductImage]
}

// MARK: - Role applications

enum MktRequestedRole: String, Codable, CaseIterable {
    case seller, shelterAdmin = "shelter_admin", volunteer

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = MktRequestedRole(rawValue: raw) ?? .seller
    }
}

enum MktApplicationStatus: String, Codable {
    case pending, approved, rejected

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = MktApplicationStatus(rawValue: raw) ?? .pending
    }
}

struct RoleApplication: Codable, Identifiable, Equatable {
    let id: Int
    var requestedRole: MktRequestedRole = .seller
    var businessName: String = ""
    var contactPhone: String = ""
    var city: String = ""
    var reason: String = ""
    var acceptedRules: Bool = false
    var status: MktApplicationStatus = .pending
    var decisionNote: String = ""
    var createdAt: Date? = nil
    var reviewedAt: Date? = nil
}

// MARK: - Dashboard + analytics

struct SellerStats: Codable, Equatable {
    var activeProducts: Int = 0
    var hiddenProducts: Int = 0
    var totalViews: Int = 0
    var unreadChats: Int = 0
}

struct SellerDashboard: Codable, Equatable {
    var seller: SellerDetail = .init(id: 0)
    var stats: SellerStats = .init()
    @MktLossyArray var recentProducts: [ProductCard]
}

struct MktChartItem: Codable, Identifiable, Equatable {
    var label: String = ""
    var value: Int = 0
    var id: String { label }
}

struct SellerAnalytics: Codable, Equatable {
    @MktLossyArray var topProducts: [MktChartItem]
    var totals: Totals = .init()

    struct Totals: Codable, Equatable {
        var productsActive: Int = 0
        var productsHidden: Int = 0
        var totalViews: Int = 0
        var chats30d: Int = 0
    }
}

// MARK: - Team

struct TeamMember: Codable, Identifiable, Equatable {
    let id: Int
    var userId: Int = 0
    var email: String = ""
    var displayName: String = ""
    var avatarUrl: String = ""
    var isOwner: Bool = false
    var createdAt: Date? = nil

    var avatarURL: URL? { avatarUrl.isEmpty ? nil : URL(string: avatarUrl) }
    var initial: String { displayName.first.map(String.init)?.uppercased() ?? "?" }
}

// MARK: - Lenient array decoding

/// Decodes an array element-by-element, skipping rows that fail to decode
/// instead of throwing the whole container away. Used for product/seller
/// lists that arrive embedded inside an object envelope (`{results:[…]}`,
/// `{products:[…]}`, dashboard `recent_products`, etc.) where the
/// `requestListCached` row-tolerance doesn't reach — so a single malformed
/// row can never blank an entire screen. Mirrors the top-level list
/// tolerance in `APIClient.decodeList`.
@propertyWrapper
struct MktLossyArray<Element: Codable & Equatable>: Codable, Equatable {
    var wrappedValue: [Element]

    init(wrappedValue: [Element] = []) { self.wrappedValue = wrappedValue }

    init(from decoder: Decoder) throws {
        guard var container = try? decoder.unkeyedContainer() else {
            wrappedValue = []
            return
        }
        var rows: [Element] = []
        rows.reserveCapacity(container.count ?? 0)
        while !container.isAtEnd {
            if let row = try? container.decode(Element.self) {
                rows.append(row)
            } else {
                // Step over the un-decodable row so the loop can advance.
                _ = try? container.decode(MktAnyDecodable.self)
            }
        }
        wrappedValue = rows
    }

    func encode(to encoder: Encoder) throws {
        try wrappedValue.encode(to: encoder)
    }
}

/// Throwaway value that consumes any single JSON element so a lossy
/// unkeyed container can advance past a row it couldn't decode.
private struct MktAnyDecodable: Decodable {
    init(from decoder: Decoder) throws {
        _ = try? decoder.singleValueContainer()
    }
}

// MARK: - List response

/// `listProducts` returns a custom page shape (NOT the DRF `Paginated`):
/// `{ results, page, per_page, total, has_more }`. `results` decodes
/// leniently so one bad product row can't sink the whole page envelope.
struct ProductPage: Codable, Equatable {
    @MktLossyArray var results: [ProductCard]
    var page: Int = 1
    var perPage: Int = 0
    var total: Int = 0
    var hasMore: Bool = false
}

// MARK: - Display option tables (mirror the RN constant arrays)

@MainActor
enum MktOptions {
    /// Animal-type chips on the shop list (leading "Все" with empty value).
    static var animalFilters: [(value: String, label: String)] {
        [
            ("",          t("catalog.all", "Все")),
            ("cat",       t("catalog.cats", "Кошки")),
            ("dog",       t("catalog.dogs", "Собаки")),
            ("bird",      t("marketplace.animal.birds", "Птицы")),
            ("fish",      t("marketplace.animal.fish", "Рыбы")),
            ("rodent",    t("marketplace.animal.rodents", "Грызуны")),
            ("reptile",   t("marketplace.animal.reptiles", "Рептилии")),
            ("universal", t("marketplace.animal.universal", "Универсальное")),
        ]
    }

    /// Animal-type options in the product editor (no "Все").
    static var animalOptions: [(value: String, label: String)] {
        [
            ("cat", t("catalog.cats", "Кошки")), ("dog", t("catalog.dogs", "Собаки")),
            ("bird", t("marketplace.animal.birds", "Птицы")),
            ("fish", t("marketplace.animal.fish", "Рыбы")),
            ("rodent", t("marketplace.animal.rodents", "Грызуны")),
            ("reptile", t("marketplace.animal.reptiles", "Рептилии")),
            ("universal", t("marketplace.animal.universal", "Универсальное")),
        ]
    }

    static var categoryOptions: [(value: String, label: String)] {
        [
            ("food", t("marketplace.category.food", "Корм")),
            ("toy", t("marketplace.category.toy", "Игрушки")),
            ("accessory", t("marketplace.category.accessory", "Аксессуары")),
            ("hygiene", t("marketplace.category.hygiene", "Гигиена")),
            ("medication", t("marketplace.category.medication", "Лекарства")),
            ("housing", t("marketplace.category.housing", "Клетки / лежаки")),
            ("other", t("create.otherSpecies", "Другое")),
        ]
    }

    static var statusOptions: [(value: String, label: String)] {
        [
            ("active", t("marketplace.status.active", "Активно")),
            ("out", t("marketplace.status.out", "Нет в наличии")),
            ("hidden", t("marketplace.status.hidden", "Скрыто")),
        ]
    }

    /// Localized display label for an animal-type code.
    static func animalLabel(_ code: String) -> String {
        if code == "universal" { return t("marketplace.animal.universal", "Универсальное") }
        return code.uppercased()
    }

    static func statusLabel(_ code: String) -> String {
        switch code {
        case "active":    return t("marketplace.status.active", "Активно")
        case "out":       return t("marketplace.status.out", "Нет в наличии")
        case "hidden":    return t("marketplace.status.hidden", "Скрыто")
        case "moderated": return t("marketplace.status.moderated", "На модерации")
        default:          return code
        }
    }
}
