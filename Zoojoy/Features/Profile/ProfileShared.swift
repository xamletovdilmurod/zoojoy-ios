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
/// default coral→violet gradient when none) plus an optional Telegram-
/// style tiled icon "wallpaper": the chosen icon is stamped edge-to-
/// edge across every corner at varied sizes, rotations and low opacity,
/// with every other row offset half a tile so the eye reads texture
/// rather than a grid of identical stamps.
///
/// `iconSlug` is the value stored in `profile_background_text`. New saves
/// store an SF-Symbol name (a crisp monochrome vector glyph); older saves
/// may carry a legacy slug or a raw emoji — all render as a tiled pattern.
struct ProfileHeroBackground: View {
    var colorHex: String?
    var iconSlug: String?

    private var base: LinearGradient {
        if let hex = colorHex, !hex.isEmpty, let c = Color(profileHex: hex) {
            return LinearGradient(colors: [c.opacity(0.92), c],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(colors: [profileCoralLight, profileCoral, profileViolet],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Target tile cell — a fixed pitch (not a fixed row/col count) so the
    /// pattern keeps the SAME even density whatever the band's height, from
    /// the short editor preview to the full-bleed profile header.
    private let cell: CGFloat = 64

    var body: some View {
        ZStack {
            base
            // Soft brand glows give depth without washing out a picked colour.
            RadialGradient(colors: [profileCoral.opacity(0.34), .clear],
                           center: UnitPoint(x: 0.22, y: 0.04), startRadius: 0, endRadius: 320)
            RadialGradient(colors: [profileViolet.opacity(0.26), .clear],
                           center: UnitPoint(x: 0.92, y: 0.30), startRadius: 0, endRadius: 300)
            pattern   // a faint woven texture, not a busy grid
            // Fade toward the bottom so the header melts into the page + keeps
            // any text crisp.
            LinearGradient(colors: [.white.opacity(0.05), .clear, .black.opacity(0.32)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var pattern: some View {
        if let slug = iconSlug, !slug.isEmpty {
            let kind = ProfileBackgroundIcon.kind(for: slug)
            GeometryReader { geo in
                let cols = max(2, Int((geo.size.width / cell).rounded(.up)) + 1)
                let rows = max(2, Int((geo.size.height / cell).rounded(.up)) + 1)
                let cw = geo.size.width / CGFloat(cols)
                let ch = geo.size.height / CGFloat(rows)
                ZStack {
                    ForEach(0..<rows, id: \.self) { row in
                        ForEach(0..<cols, id: \.self) { col in
                            // Brick-offset every other row so it reads as a
                            // woven texture, not a rigid grid — but every glyph
                            // sits upright and at one size (clean, not scattered).
                            let offset = row % 2 == 0 ? 0 : cw / 2
                            tile(kind: kind)
                                .position(x: cw * (CGFloat(col) + 0.5) + offset,
                                          y: ch * (CGFloat(row) + 0.5))
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .allowsHitTesting(false)
            .clipped()
        }
    }

    @ViewBuilder
    private func tile(kind: ProfileBackgroundIcon.Kind) -> some View {
        Group {
            switch kind {
            case .emoji(let char):
                Text(char).font(.system(size: 26))
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .opacity(0.10)
    }
}

/// The curated SF-Symbol set the editor offers, plus resolution for legacy
/// slugs and older raw-emoji saves. New saves store an SF-Symbol name in
/// `profile_background_text`; every value tiles as the wallpaper pattern.
enum ProfileBackgroundIcon {
    enum Kind {
        case emoji(String)
        case symbol(String)
    }

    /// Professional vector glyphs (SF Symbols) the editor offers as
    /// background patterns — the value saved is the symbol name itself.
    /// A warm pet/nature spread that reads cleanly as a monochrome
    /// watermark, like Telegram's pattern fills.
    static let symbolChoices: [String] = [
        "pawprint.fill", "cat.fill", "dog.fill", "hare.fill",
        "tortoise.fill", "bird.fill", "fish.fill", "ladybug.fill",
        "ant.fill", "lizard.fill", "teddybear.fill", "cup.and.saucer.fill",
        "heart.fill", "leaf.fill", "sparkles", "star.fill", "moon.stars.fill",
    ]

    /// Legacy slugs older saves may still carry.
    private static let legacySymbols: [String: String] = [
        "heart":   "heart.fill",
        "star":    "star.fill",
        "award":   "rosette",
        "compass": "safari.fill",
        "feather": "leaf.fill",
        "sun":     "sun.max.fill",
        "moon":    "moon.fill",
        "zap":     "bolt.fill",
    ]

    /// Resolve a stored `profile_background_text` value into something
    /// renderable: a legacy slug maps to its SF symbol, an SF-Symbol name
    /// (current saves — all ASCII, dotted) renders as a symbol, and any
    /// value carrying a non-ASCII scalar is treated as a legacy raw emoji.
    static func kind(for slug: String) -> Kind {
        if let symbol = legacySymbols[slug] { return .symbol(symbol) }
        if symbolChoices.contains(slug) { return .symbol(slug) }
        if slug.allSatisfy({ $0.isASCII }) { return .symbol(slug) }
        return .emoji(slug)
    }

    /// Stable pseudo-random in 0..<1 from a tile index — keeps the
    /// wallpaper deterministic so it doesn't shimmer across re-renders.
    /// Mulberry-style hash mirroring the RN `frac()` helper.
    static func frac(_ i: Int) -> Double {
        var h = UInt32(truncatingIfNeeded: (i + 1) &* 2_654_435_761)
        h ^= h >> 16; h = h &* 2_246_822_507
        h ^= h >> 13; h = h &* 3_266_489_909
        h ^= h >> 16
        return Double(h % 10_000) / 10_000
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
                AnimatedImage(url: url, contentMode: .fill)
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
    var size: CGFloat = 38

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
            .fill(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.72)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: systemName)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .shadow(color: tint.opacity(0.3), radius: 5, y: 2)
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
        HStack(spacing: 13) {
            ProfileIconChip(systemName: icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 7)
        // Make the WHOLE row tappable (incl. the empty spacer area), not just
        // the text/icon — otherwise the row only responds when you hit a word.
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .pressable(scale: 0.98)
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
    @MainActor
    var pawsRelative: String {
        let sec = max(0, Int(Date().timeIntervalSince(self)))
        if sec < 60 { return t("notifications.justNow", "только что") }
        if sec < 3600 {
            return t("notifications.minutesAgo", "{{n}} мин назад")
                .replacingOccurrences(of: "{{n}}", with: "\(sec / 60)")
        }
        if sec < 86_400 {
            return t("notifications.hoursAgo", "{{n}} ч назад")
                .replacingOccurrences(of: "{{n}}", with: "\(sec / 3600)")
        }
        if sec < 86_400 * 2 { return t("profile.pawsRelative.yesterday", "вчера") }
        if sec < 86_400 * 7 {
            return t("profile.pawsRelative.daysAgo", "{{n}} дн назад")
                .replacingOccurrences(of: "{{n}}", with: "\(sec / 86_400)")
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM"
        return f.string(from: self)
    }
}
