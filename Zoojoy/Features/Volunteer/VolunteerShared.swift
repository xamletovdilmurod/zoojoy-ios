import SwiftUI

// MARK: - Palette

/// Coral accent used across the Volunteer + Curators domain (matches the
/// RN `#FF6B6B`).
let volCoral = Color(red: 1.0, green: 0.42, blue: 0.42)

// MARK: - Avatars

/// Round avatar for a `MissionUserMini`, with a coral fallback bearing
/// the user's initial.
struct VolUserAvatar: View {
    let user: MissionUserMini
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let url = user.avatarURL {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { fallback }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var fallback: some View {
        ZStack {
            volCoral.opacity(0.18)
            Text(user.initial)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(volCoral)
        }
    }
}

/// Round avatar for a `CuratorParty`, with a violet fallback (matches RN).
struct VolPartyAvatar: View {
    let party: CuratorParty
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let url = party.avatarURL {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { fallback }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var fallback: some View {
        ZStack {
            Color(red: 0.93, green: 0.91, blue: 0.99)
            Text(party.initial)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(Color(red: 0.49, green: 0.36, blue: 0.99))
        }
    }
}

// MARK: - Badges

/// Pill badge with a tint. `solid` fills with the tint and uses white
/// text; otherwise it's a tinted-translucent chip.
struct VolBadge: View {
    let text: String
    let tint: Color
    var systemImage: String? = nil
    var solid: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 9, weight: .bold)) }
            Text(text)
                .font(.system(size: 10, weight: .black))
        }
        .foregroundStyle(solid ? .white : tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(solid ? tint : tint.opacity(0.15), in: Capsule())
    }
}

/// Square mission thumbnail: cover image, or a tinted kind-icon tile.
struct VolMissionThumb: View {
    let mission: Mission
    var size: CGFloat = 64

    var body: some View {
        Group {
            if let url = mission.coverURL {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { fallback }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var fallback: some View {
        ZStack {
            mission.kind.tint.opacity(0.12)
            Image(systemName: mission.kind.icon)
                .font(.system(size: size * 0.4))
                .foregroundStyle(mission.kind.tint)
        }
    }
}

// MARK: - Section labels

/// Uppercased coral section heading used on detail / form screens.
struct VolSectionLabel: View {
    let text: String
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 12, weight: .bold)).foregroundStyle(volCoral)
            }
            Text(text.uppercased())
                .font(.system(size: 12, weight: .black))
                .kerning(0.4)
                .foregroundStyle(.primary)
        }
    }
}

// MARK: - Form controls

/// Standard rounded text field used across the volunteer/curator forms.
struct VolField: View {
    let title: String
    @Binding var text: String
    var placeholder: String = ""
    var multiline: Bool = false
    var keyboard: UIKeyboardType = .default
    var autocapitalization: TextInputAutocapitalization = .sentences
    var disableAutocorrection: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VolSectionLabel(text: title)
            Group {
                if multiline {
                    TextField(placeholder, text: $text, axis: .vertical)
                        .lineLimit(4...8)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .keyboardType(keyboard)
            .textInputAutocapitalization(autocapitalization)
            .autocorrectionDisabled(disableAutocorrection)
            .padding(13)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
    }
}

/// Selectable rounded chip (kind / urgency / reason pickers).
struct VolChip: View {
    let label: String
    var systemImage: String? = nil
    let tint: Color
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 13, weight: .semibold))
                }
                Text(label).font(.system(size: 12.5, weight: .bold))
            }
            .foregroundStyle(active ? .white : tint)
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background(active ? tint : Color(.secondarySystemGroupedBackground), in: Capsule())
            .overlay(Capsule().stroke(active ? tint : Color.primary.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Date helpers

extension Date {
    /// "14 июня" — matches the RN deadline / detail formatting.
    var volDayMonth: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM"
        return f.string(from: self)
    }
}

/// Parses an ISO date/datetime string into a `Date` for display. The
/// mission `deadline` arrives as a plain "YYYY-MM-DD" string.
func volParseDate(_ s: String?) -> Date? {
    guard let s, !s.isEmpty else { return nil }
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = iso.date(from: s) { return d }
    iso.formatOptions = [.withInternetDateTime]
    if let d = iso.date(from: s) { return d }
    let plain = DateFormatter()
    plain.locale = Locale(identifier: "en_US_POSIX")
    plain.dateFormat = "yyyy-MM-dd"
    return plain.date(from: s)
}
