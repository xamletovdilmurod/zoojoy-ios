import SwiftUI

/// Home-only presentation constants. The home screen composes its data
/// from the shared `Animal` feed (via `AnimalsAPI`) and the adoption-
/// requests list, so there is no dedicated home payload to decode — only
/// these UI descriptors live here.

/// Coral accent used throughout the home surface, matching the RN
/// `#FF6B6B` brand color.
let homeCoral = Color(hex: 0xFF6B6B)

/// One quick-action shortcut shown in the row beneath the hero. Each
/// chip is a square tinted tile + a one-line label, mirroring the RN
/// `ShortcutChip`. `destination` names where the chip navigates once the
/// cross-domain screens are wired in the integration step.
struct HomeShortcut: Identifiable {
    let id = UUID()
    let symbol: String
    let tint: Color
    let label: String
    /// Whether the tile's ring should pulse (the "sparkle" treatment).
    let sparkle: Bool
    /// Human-readable navigation target for the integration TODOs.
    let destination: HomeShortcutDestination

    init(symbol: String, tint: Color, label: String,
         sparkle: Bool = false, destination: HomeShortcutDestination) {
        self.symbol = symbol
        self.tint = tint
        self.label = label
        self.sparkle = sparkle
        self.destination = destination
    }
}

/// Cross-domain targets the home shortcuts open. All of these live in
/// OTHER feature folders. Each owns its own `NavigationStack`, so the home
/// surface presents them as a sheet (the same pattern `MoreMenuView` uses)
/// rather than pushing into Home's stack — that avoids nested navigation
/// containers fighting over the title bar.
enum HomeShortcutDestination {
    case shelters
    case directory
    case volunteer
    case clinics247
    case lostPets
}

/// Identifiable wrapper so a tapped destination can drive a single
/// `.sheet(item:)` on the home screen. Covers the shortcut row plus the
/// header bell, the profile avatar, the adoption banner, the "Все" CTA,
/// and the search bar.
enum HomeRoute: Identifiable, Hashable {
    case shelters
    case directory
    case volunteer
    case clinics247
    case lostPets
    case notifications
    case profile
    case adoption
    case catalog

    var id: String {
        switch self {
        case .shelters:     return "shelters"
        case .directory:    return "directory"
        case .volunteer:    return "volunteer"
        case .clinics247:   return "clinics247"
        case .lostPets:     return "lostPets"
        case .notifications: return "notifications"
        case .profile:      return "profile"
        case .adoption:     return "adoption"
        case .catalog:      return "catalog"
        }
    }

    init(_ destination: HomeShortcutDestination) {
        switch destination {
        case .shelters:   self = .shelters
        case .directory:  self = .directory
        case .volunteer:  self = .volunteer
        case .clinics247: self = .clinics247
        case .lostPets:   self = .lostPets
        }
    }

    /// The cross-domain screen this route presents. Every case targets a
    /// view that already exists in another Features/ folder; Home only
    /// references them, never edits them.
    @ViewBuilder var destination: some View {
        switch self {
        case .shelters:     SheltersListView()
        case .directory:    DirectoryView()
        case .volunteer:    VolunteerView()
        case .clinics247:   ClinicsView()
        case .lostPets:     LostAnimalsView()
        case .notifications: NotificationsView()
        case .profile:      ProfileView()
        case .adoption:     AdoptionListView()
        case .catalog:      CatalogView()
        }
    }
}

extension HomeShortcut {
    /// The five shortcut chips in RN order: Приюты · Справочник ·
    /// Волонтёр (sparkle) · 24/7 клиники · Потеряшки.
    static let all: [HomeShortcut] = [
        .init(symbol: "house.fill", tint: Color(hex: 0xFF6B6B),
              label: "Приюты", destination: .shelters),
        .init(symbol: "book.fill", tint: Color(hex: 0x7C5CFC),
              label: "Справочник", destination: .directory),
        .init(symbol: "heart.fill", tint: Color(hex: 0x10B981),
              label: "Волонтёр", sparkle: true, destination: .volunteer),
        .init(symbol: "waveform.path.ecg", tint: Color(hex: 0xDC2626),
              label: "24/7 клиники", destination: .clinics247),
        .init(symbol: "exclamationmark.triangle.fill", tint: Color(hex: 0xF59E0B),
              label: "Потеряшки", destination: .lostPets),
    ]
}

/// The amber/coral colors the hero status pill uses per listing type,
/// matching the RN `HeroCard` top-chip logic.
extension ListingType {
    var heroPillColor: Color {
        switch self {
        case .free:     return Color(hex: 0x10B981)
        case .adoption: return Color(hex: 0xFF6B6B)
        case .sale:     return Color(hex: 0x7C5CFC)
        }
    }

    /// The uppercase Russian label shown on hero / chip badges,
    /// mirroring the RN `animalCard.*` strings.
    var heroPillLabel: String {
        switch self {
        case .free:     return "БЕСПЛАТНО"
        case .adoption: return "В ДОБРЫЕ РУКИ"
        case .sale:     return "ПРОДАЁТСЯ"
        }
    }
}
