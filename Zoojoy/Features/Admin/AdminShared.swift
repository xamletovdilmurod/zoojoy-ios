import SwiftUI

/// Shared helpers for the Admin domain. New helpers are `Adm`-prefixed
/// so they never clash with the Animals-domain shared helpers
/// (`LoadFailureView`, `PetAsyncImage`, `pluralRu`, `rubFormat`,
/// `zjErrorMessage`) which this domain reuses as-is.

// MARK: - Avatar

/// A square rounded avatar with an initial fallback. Used in every
/// admin row (users, reports, support, premium, chat participants).
struct AdmAvatar: View {
    let url: URL?
    var initial: String = "?"
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            Color(.secondarySystemBackground)
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Text(initial).font(.headline.bold()).foregroundStyle(.secondary)
                }
            } else {
                Text(initial).font(.headline.bold()).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
    }
}

// MARK: - Status pill

/// A small coloured capsule badge used for statuses (report status,
/// premium status, role, BAN/SPAM markers).
struct AdmStatusPill: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }
}

// MARK: - Filter chips

/// A horizontally-scrolling row of single-select chips.
struct AdmChips<Value: Hashable>: View {
    let values: [Value]
    let label: (Value) -> String
    @Binding var selection: Value
    var color: (Value) -> Color = { _ in .accentColor }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(values, id: \.self) { value in
                    let active = value == selection
                    Button {
                        selection = value
                    } label: {
                        Text(label(value))
                            .font(.caption.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                active ? color(value) : Color(.secondarySystemBackground),
                                in: Capsule()
                            )
                            .foregroundStyle(active ? .white : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }
}

// MARK: - Empty state

/// Standard empty-state for the admin lists.
struct AdmEmpty: View {
    let title: String
    var systemImage: String = "tray"
    var subtitle: String? = nil

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let subtitle { Text(subtitle) }
        }
    }
}

// MARK: - Ban duration buttons

/// The shared ban-duration grid used in the reports and users screens.
/// `(hours, label)` pairs matching the RN buttons.
enum AdmBan {
    @MainActor static var options: [(hours: Int, label: String)] {
        [
            (1, t("admin.ban.duration.1h", "1ч")),
            (6, t("admin.ban.duration.6h", "6ч")),
            (24, t("admin.ban.duration.day", "сутки")),
            (72, t("admin.ban.duration.3days", "3 дня")),
            (168, t("admin.ban.duration.week", "неделя")),
            (720, t("admin.ban.duration.month", "месяц")),
        ]
    }
}
