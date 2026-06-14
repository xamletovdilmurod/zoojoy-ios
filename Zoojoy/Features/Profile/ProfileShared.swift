import SwiftUI
import PhotosUI

/// Shared bits for the Profile domain. New helpers are prefixed `Profile`
/// so they never collide with the Animals-domain shared helpers
/// (`PetAsyncImage`, `LoadFailureView`, `pluralRu`, `rubFormat`,
/// `zjErrorMessage`) which this domain reuses as-is.

// MARK: - Colours

extension Color {
    /// Parse a `#RGB` / `#RRGGBB` hex string. Returns nil on garbage so
    /// callers can fall back to a default.
    init?(profileHex hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let v = UInt64(s, radix: 16) else { return nil }
        self.init(.sRGB,
                  red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255,
                  opacity: 1)
    }
}

/// Neutral skeleton fill for the Profile domain's cold-load placeholders.
/// (SkeletonKit's own `Color.skeletonBase` is file-private, so the domain
/// keeps a matching local copy for its bespoke skeleton shapes.)
let profileSkeletonFill = Color(.systemGray5)

/// Brand coral used across the app's accents.
let profileCoral = Color(red: 1.0, green: 0.42, blue: 0.42)         // #FF6B6B
let profileCoralLight = Color(red: 1.0, green: 0.55, blue: 0.38)    // #FF8C61
let profileViolet = Color(red: 0.49, green: 0.36, blue: 0.99)       // #7C5CFC
let profileGold = Color(red: 1.0, green: 0.84, blue: 0.04)          // #FFD60A

// MARK: - Profile hero background

/// The public-profile hero background. Solid picked colour (or the
/// default blue gradient when none) plus an optional repeating SF-symbol
/// watermark — mirrors the RN `<ProfileBackground>` component.
struct ProfileHeroBackground: View {
    var colorHex: String?
    var iconSlug: String?

    private var base: LinearGradient {
        if let hex = colorHex, !hex.isEmpty, let c = Color(profileHex: hex) {
            return LinearGradient(colors: [c.opacity(0.92), c],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(colors: [Color(red: 0.36, green: 0.64, blue: 0.82),
                                       Color(red: 0.08, green: 0.62, blue: 0.85)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        base.overlay { watermark }
    }

    @ViewBuilder private var watermark: some View {
        if let slug = iconSlug, !slug.isEmpty {
            GeometryReader { geo in
                let symbol = ProfileBackgroundIcon.symbol(for: slug)
                let cols = max(1, Int(geo.size.width / 56))
                let rows = max(1, Int(geo.size.height / 56)) + 1
                VStack(spacing: 18) {
                    ForEach(0..<rows, id: \.self) { _ in
                        HStack(spacing: 22) {
                            ForEach(0..<cols, id: \.self) { _ in
                                Image(systemName: symbol)
                                    .font(.system(size: 20))
                                    .foregroundStyle(.white.opacity(0.16))
                            }
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            }
            .clipped()
        }
    }
}

/// Maps the RN Feather watermark slugs to SF Symbols, with the same
/// curated choice set used in the editor.
enum ProfileBackgroundIcon {
    /// Watermark slugs the editor offers (RN `BG_ICON_CHOICES`).
    static let choices = ["heart", "star", "award", "compass", "feather", "sun", "moon", "zap"]

    static func symbol(for slug: String) -> String {
        switch slug {
        case "heart":   return "heart.fill"
        case "star":    return "star.fill"
        case "award":   return "rosette"
        case "compass": return "safari.fill"
        case "feather": return "leaf.fill"
        case "sun":     return "sun.max.fill"
        case "moon":    return "moon.fill"
        case "zap":     return "bolt.fill"
        default:        return "pawprint.fill"
        }
    }
}

/// Curated palette for the profile background colour swatches
/// (RN `BG_SWATCHES`).
let profileBgSwatches = [
    "#1480E2", "#22C55E", "#F59E0B", "#EF4444", "#A855F7",
    "#06B6D4", "#EC4899", "#0F172A", "#5BA3D0",
]

// MARK: - Avatar

/// Rounded avatar with an initials fallback. Reuses the shared
/// AsyncImage placeholder behaviour but with an initials chip instead of
/// a pet glyph.
struct ProfileAvatar: View {
    let url: URL?
    let initials: String
    var size: CGFloat = 96
    var corner: CGFloat = 28
    var background: Color = profileCoralLight

    var body: some View {
        ZStack {
            background
            Text(initials)
                .font(.system(size: size * 0.36, weight: .black))
                .foregroundStyle(.white)
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.clear
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

// MARK: - Settings primitives

/// Tinted leading icon chip used in grouped settings rows.
struct ProfileIconChip: View {
    let systemName: String
    var tint: Color = profileCoral
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
            .fill(tint.opacity(0.16))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: systemName)
                    .font(.system(size: size * 0.47, weight: .semibold))
                    .foregroundStyle(tint)
            }
    }
}

/// A navigable settings row: icon chip + title + optional subtitle +
/// chevron, suitable inside a `List`/`Form` section.
struct ProfileNavRow: View {
    let icon: String
    var tint: Color = profileCoral
    let title: String
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            ProfileIconChip(systemName: icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Photo loading

@MainActor
enum ProfilePhotoLoader {
    /// Loads a single picked image's `Data` for multipart upload.
    static func load(_ item: PhotosPickerItem?) async -> Data? {
        guard let item else { return nil }
        return try? await item.loadTransferable(type: Data.self)
    }
}

// MARK: - Date helpers

extension Date {
    /// "5 мин назад" / "2 ч назад" / "вчера" / "12 мая" — the paws-row
    /// relative format from the RN screen.
    var pawsRelative: String {
        let sec = max(0, Int(Date().timeIntervalSince(self)))
        if sec < 60 { return "только что" }
        if sec < 3600 { return "\(sec / 60) мин назад" }
        if sec < 86_400 { return "\(sec / 3600) ч назад" }
        if sec < 86_400 * 2 { return "вчера" }
        if sec < 86_400 * 7 { return "\(sec / 86_400) дн назад" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM"
        return f.string(from: self)
    }
}
