import SwiftUI

/// Home-only presentation constants. The home screen composes its data
/// from the shared `Animal` feed (via `AnimalsAPI`) and the adoption-
/// requests list, so there is no dedicated home payload to decode — only
/// these UI descriptors live here.

/// Coral accent used throughout the home surface, matching the RN
/// `#FF6B6B` brand color.
let homeCoral = Color(hex: 0xFF6B6B)

/// One tile in the home mosaic: where it goes, the glyph and tint it wears,
/// and the line that says what you would go there for. Titles and subtitles
/// resolve at read time so a language switch reflows the mosaic.
struct HomeDestination: Identifiable {
    let id = UUID()
    let symbol: String
    let tint: Color
    let titleKey: String
    let titleFallback: String
    let subtitleKey: String
    let subtitleFallback: String
    let destination: HomeShortcutDestination

    @MainActor var title: String { t(titleKey, titleFallback) }
    @MainActor var subtitle: String { t(subtitleKey, subtitleFallback) }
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
        // These three are tab roots that lost their own NavigationStack for the
        // UIKit shell; as a Home modal they need a stack of their own.
        case .profile:      NavigationStack { ProfileView() }
        case .adoption:     NavigationStack { AdoptionListView() }
        case .catalog:      NavigationStack { CatalogView() }
        }
    }
}

extension HomeDestination {
    /// The wide plate at the top of the mosaic: the only destination on the
    /// home screen where minutes matter.
    static let lead = HomeDestination(
        symbol: "exclamationmark.triangle.fill", tint: Color(hex: 0xF59E0B),
        titleKey: "home.shortLostPets", titleFallback: "Потеряшки",
        subtitleKey: "home.tileLostSub", subtitleFallback: "Помогите вернуться домой",
        destination: .lostPets)

    /// The four calmer destinations under it.
    static let grid: [HomeDestination] = [
        .init(symbol: "house.fill", tint: Color(hex: 0xFF6B6B),
              titleKey: "profile.shelters", titleFallback: "Приюты",
              subtitleKey: "home.tileSheltersSub", subtitleFallback: "Приюты рядом с вами",
              destination: .shelters),
        .init(symbol: "heart.fill", tint: Color(hex: 0x10B981),
              titleKey: "home.shortVolunteer", titleFallback: "Волонтёр",
              subtitleKey: "home.tileVolunteerSub", subtitleFallback: "Задачи, которые ждут",
              destination: .volunteer),
        .init(symbol: "book.fill", tint: Color(hex: 0x7C5CFC),
              titleKey: "home.directoryTitle", titleFallback: "Справочник",
              subtitleKey: "home.directorySub", subtitleFallback: "Ветеринары, передержки",
              destination: .directory),
        .init(symbol: "waveform.path.ecg", tint: Color(hex: 0xDC2626),
              titleKey: "home.short247Clinics", titleFallback: "24/7 клиники",
              subtitleKey: "home.tileClinicsSub", subtitleFallback: "Помощь круглосуточно",
              destination: .clinics247),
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

    /// The uppercase label shown on hero / chip badges, mirroring the RN
    /// `animalCard.*` strings. `@MainActor` because `t(...)` is; the only
    /// caller is a SwiftUI view body, which is already main-isolated.
    @MainActor var heroPillLabel: String {
        switch self {
        case .free:     return t("animalCard.free", "БЕСПЛАТНО")
        case .adoption: return t("animalCard.adoption", "В ДОБРЫЕ РУКИ")
        case .sale:     return t("animalCard.sale", "ПРОДАЁТСЯ")
        }
    }
}
