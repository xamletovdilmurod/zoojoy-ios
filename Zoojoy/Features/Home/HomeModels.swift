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
/// OTHER feature folders, so navigation is left as a placeholder here and
/// connected during the main integration step.
enum HomeShortcutDestination {
    case shelters
    case directory
    case volunteer
    case clinics247
    case lostPets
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
