import SwiftUI

/// Shared bits for the Social domain. New helpers are prefixed `Soc` so
/// they never collide with the Animals-domain shared helpers
/// (`PetAsyncImage`, `LoadFailureView`, `pluralRu`, `rubFormat`,
/// `zjErrorMessage`) which this domain reuses as-is.

// MARK: - Palette (matches the RN public-profile dark page)

enum SocPalette {
    static let pageBG  = Color(red: 0x0E / 255, green: 0x14 / 255, blue: 0x19 / 255)  // #0E1419
    static let cardBG  = Color(red: 0x1C / 255, green: 0x23 / 255, blue: 0x2B / 255)  // #1C232B
    static let divider = Color(red: 0x2A / 255, green: 0x32 / 255, blue: 0x3C / 255)  // #2A323C
    static let label   = Color(red: 0x7E / 255, green: 0x8B / 255, blue: 0x96 / 255)  // #7E8B96
    static let value   = Color.white
    static let link    = Color(red: 0x4D / 255, green: 0xA8 / 255, blue: 0xE5 / 255)  // #4DA8E5
    static let coral   = Color(red: 1.0, green: 0x6B / 255, blue: 0x6B / 255)         // #FF6B6B
}

// MARK: - Skeleton fill

extension Color {
    /// Neutral skeleton fill for the Social-domain placeholders, matching
    /// the shared `SkeletonKit` tone. Named `…Soc` to avoid colliding with
    /// the file-private `skeletonBase` inside SkeletonKit.
    static var skeletonBaseSoc: Color { Color(.systemGray5) }
}

// MARK: - Verified tick

/// Blue/gold verification check next to a name — the SwiftUI stand-in
/// for the RN `<VerifiedTick>`. Tier tints the seal; the catch-all is
/// the standard blue.
struct SocVerifiedTick: View {
    let tier: VerifiedTier
    var size: CGFloat = 16

    private var tint: Color {
        switch tier {
        case .ceo:       return Color(red: 1.0, green: 0.84, blue: 0.0)      // gold
        case .developer: return Color(red: 0.06, green: 0.72, blue: 0.51)    // green
        case .premium:   return Color(red: 1.0, green: 0.84, blue: 0.0)      // gold
        default:         return Color(red: 0x37 / 255, green: 0x9B / 255, blue: 0xFF / 255)
        }
    }

    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .font(.system(size: size))
            .foregroundStyle(tint)
    }
}

// MARK: - Ringed avatar

/// Round avatar with an optional coloured ring (RN `<RingedAvatar>`).
/// Falls back to initials on a coral chip when no image is set.
struct SocRingedAvatar: View {
    let url: URL?
    let initials: String
    var size: CGFloat = 50
    var ring: String = "none"

    private var ringGradient: LinearGradient? {
        let stops: [Color]
        switch ring {
        case "gold":   stops = [Color(red: 1, green: 0.84, blue: 0.2), Color(red: 0.85, green: 0.55, blue: 0.05)]
        case "blue":   stops = [Color(red: 0.13, green: 0.62, blue: 0.85), Color(red: 0.12, green: 0.45, blue: 0.9)]
        case "green":  stops = [Color(red: 0.06, green: 0.72, blue: 0.51), Color(red: 0.02, green: 0.59, blue: 0.41)]
        case "purple": stops = [Color(red: 0.66, green: 0.33, blue: 0.97), Color(red: 0.49, green: 0.36, blue: 0.99)]
        case "fire":   stops = [Color(red: 1, green: 0.42, blue: 0.42), Color(red: 0.96, green: 0.62, blue: 0.04)]
        case "sunset": stops = [Color(red: 1, green: 0.55, blue: 0.38), Color(red: 0.93, green: 0.28, blue: 0.6)]
        case "mint":   stops = [Color(red: 0.2, green: 0.83, blue: 0.6), Color(red: 0.36, green: 0.64, blue: 0.82)]
        case "ocean":  stops = [Color(red: 0.36, green: 0.64, blue: 0.82), Color(red: 0.49, green: 0.36, blue: 0.99)]
        default:       return nil
        }
        return LinearGradient(colors: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        let inner = size - (ringGradient != nil ? 8 : 0)
        ZStack {
            if let ringGradient {
                Circle().fill(ringGradient).frame(width: size, height: size)
            }
            ZStack {
                SocPalette.coral.opacity(0.9)
                Text(initials)
                    .font(.system(size: inner * 0.38, weight: .black))
                    .foregroundStyle(.white)
                if let url {
                    AnimatedImage(url: url, contentMode: .fill)
                }
            }
            .frame(width: inner, height: inner)
            .clipShape(Circle())
            .overlay(Circle().stroke(SocPalette.pageBG, lineWidth: ringGradient != nil ? 2 : 0))
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Story kind ring colour

extension StoryKind {
    /// Ring tint for the profile story / archive thumbs (RN palette).
    var socRingColor: Color {
        switch self {
        case .adoption: return Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255)
        case .memory:   return Color(red: 0x5B / 255, green: 0xA3 / 255, blue: 0xD0 / 255)
        case .help:     return Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255)
        case .update:   return SocPalette.coral
        }
    }
}

// MARK: - Date helpers

extension Date {
    /// "только что" / "5 мин назад" / "3 ч назад" / "2 дн назад" / date
    /// — the notifications-inbox `timeAgo` format.
    @MainActor var socTimeAgo: String {
        let sec = max(0, Int(Date().timeIntervalSince(self)))
        if sec < 60 { return t("notifications.justNow", "только что") }
        if sec < 3600 {
            return t("notifications.minutesAgo", "\(sec / 60) мин назад")
                .replacingOccurrences(of: "{{n}}", with: "\(sec / 60)")
        }
        if sec < 86_400 {
            return t("notifications.hoursAgo", "\(sec / 3600) ч назад")
                .replacingOccurrences(of: "{{n}}", with: "\(sec / 3600)")
        }
        if sec < 86_400 * 30 {
            return t("lostPets.daysAgo", "\(sec / 86_400) дн назад")
                .replacingOccurrences(of: "{{d}}", with: "\(sec / 86_400)")
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateStyle = .medium
        return f.string(from: self)
    }

    /// "только что" / "5 мин" / "3 ч" / "2 дн" / "4 нед" — compact badge
    /// on archived story thumbs (RN `agoShort`).
    @MainActor var socAgoShort: String {
        let m = max(0, Int(Date().timeIntervalSince(self) / 60))
        if m < 60 {
            return t("publicProfile.timeMin", "\(m) мин").replacingOccurrences(of: "{{n}}", with: "\(m)")
        }
        let h = m / 60
        if h < 24 {
            return t("publicProfile.timeH", "\(h) ч").replacingOccurrences(of: "{{n}}", with: "\(h)")
        }
        let d = h / 24
        if d < 14 {
            return t("publicProfile.timeDn", "\(d) дн").replacingOccurrences(of: "{{n}}", with: "\(d)")
        }
        return t("publicProfile.timeWk", "\(d / 7) нед").replacingOccurrences(of: "{{n}}", with: "\(d / 7)")
    }

    /// "май 2026" — the profile "В сети с" / joined line.
    var socJoined: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "LLLL yyyy"
        return f.string(from: self)
    }
}

// MARK: - Generic result row (search screens)

/// One tappable row: logo/icon chip + title + subtitle + chevron, used
/// across the global-search result sections.
struct SocResultRow: View {
    var logoURL: URL?
    var symbol: String
    var title: String
    var subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                SocPalette.coral.opacity(0.12)
                if let logoURL {
                    AsyncImage(url: logoURL) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: symbol).foregroundStyle(SocPalette.coral)
                    }
                } else {
                    Image(systemName: symbol).foregroundStyle(SocPalette.coral)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.bold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
