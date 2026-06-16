import SwiftUI

/// Russian relative-time string used across the shelter screens
/// ("только что" / "5 мин назад" / "3 ч назад" / "2 дн назад" /
/// "4 нед назад" / "14.06"). Mirrors the RN `relativeTime` helper.
@MainActor
func shelterRelativeTime(_ date: Date?) -> String {
    guard let date else { return "" }
    let s = max(0, Int(Date().timeIntervalSince(date)))
    if s < 60 { return t("notifications.justNow", "только что") }
    let m = s / 60
    if m < 60 {
        return t("notifications.minutesAgo", "\(m) мин назад").replacingOccurrences(of: "{{n}}", with: "\(m)")
    }
    let h = m / 60
    if h < 24 {
        return t("notifications.hoursAgo", "\(h) ч назад").replacingOccurrences(of: "{{n}}", with: "\(h)")
    }
    let d = h / 24
    if d < 7 {
        return t("lostPets.daysAgo", "\(d) дн назад").replacingOccurrences(of: "{{d}}", with: "\(d)")
    }
    let w = d / 7
    if w < 5 {
        return t("shelters.weeksAgo", "\(w) нед назад").replacingOccurrences(of: "{{n}}", with: "\(w)")
    }
    let f = DateFormatter()
    f.locale = Locale(identifier: "ru_RU")
    f.dateFormat = "dd.MM"
    return f.string(from: date)
}

/// Inline avatar — async image with a coloured initials fallback. The
/// shelter screens use this for donors, requesters, and members.
struct ShelterAvatar: View {
    let url: URL?
    var name: String = ""
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: { fallback }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var fallback: some View {
        ZStack {
            Color.accentColor.opacity(0.15)
            Text(initial)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(.tint)
        }
    }

    private var initial: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "?" : String(trimmed.prefix(1)).uppercased()
    }
}

/// Status pill matching the shelter request / animal status pattern.
struct ShelterStatusPill: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// Small labelled stat used in the detail header and donation hero.
struct ShelterStat: View {
    let icon: String
    let value: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption2).foregroundStyle(.tint)
            Text(value).font(.caption.weight(.bold))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Section header used by the staff dashboard screens.
struct ShelterSectionHeader: View {
    let title: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.bold))
            Spacer()
            trailing
        }
        .padding(.top, 4)
    }
}

/// Empty-state block matching the dashboard kit.
struct ShelterEmptyState: View {
    let icon: String
    let title: String
    var message: String = ""

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(.tint.opacity(0.6))
            Text(title).font(.subheadline.weight(.semibold))
            if !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

/// Russian number formatting helper for the donation totals (mirrors
/// `n.toLocaleString("ru-RU")`).
func shelterFmt(_ n: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.groupingSeparator = "\u{00A0}"
    f.locale = Locale(identifier: "ru_RU")
    return f.string(from: NSNumber(value: n)) ?? "\(n)"
}
