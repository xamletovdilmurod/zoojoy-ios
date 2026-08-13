import SwiftUI

/// One thing the app wants to tell you on entry: an update, an announcement
/// from the team, the guided tour offer, or the lost-pet guide.
struct HomeNotice: Identifiable {
    let id: String
    let symbol: String
    let colors: [Color]
    let title: String
    let subtitle: String
    var actionLabel: String? = nil
    var action: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil
}

/// Four stacked banners used to push the actual content off the first
/// screen. They ride in one swipeable rail instead: same information, one
/// block of height, and the peek of the next card says there is more.
struct HomeNoticeRail: View {
    let notices: [HomeNotice]

    private var cardWidth: CGFloat {
        let full = UIScreen.main.bounds.width - 40
        return notices.count > 1 ? full - 26 : full
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                ForEach(notices) { notice in
                    card(notice)
                        .frame(width: cardWidth)
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 2)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .frame(height: 78)
    }

    private func card(_ notice: HomeNotice) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: notice.colors,
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 42, height: 42)
                Image(systemName: notice.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(HomePalette.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(notice.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(HomePalette.muted)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            if let label = notice.actionLabel, let action = notice.action {
                Button(action: action) {
                    Text(label)
                        .font(.system(size: 11.5, weight: .black))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(notice.colors.first ?? HomePalette.coral, in: Capsule())
                }
                .buttonStyle(.plain)
                .pressable(scale: 0.94)
            }

            if let dismiss = notice.onDismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("common.close", "Закрыть"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 70)
        .background(Color.zjGroupedElevated,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke((notice.colors.first ?? HomePalette.coral).opacity(0.28), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { if notice.actionLabel == nil { notice.action?() } }
    }
}

/// Adoption paperwork waiting on this user. Personal and time-sensitive, so
/// it sits high on the page with the count set large.
struct HomeAdoptionCard: View {
    let badge: Int
    let subtitle: String
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 13) {
                Text("\(badge)")
                    .font(.system(size: 20, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(
                        LinearGradient(colors: [HomePalette.ember, HomePalette.coral],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(t("home.requestsTitle", "Заявки на питомцев").uppercased())
                        .font(.system(size: 10.5, weight: .black))
                        .tracking(1.4)
                        .foregroundStyle(HomePalette.coral)
                    Text(subtitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HomePalette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .black))
                    .foregroundStyle(HomePalette.coral)
            }
            .padding(14)
            .background(HomePalette.coral.opacity(0.1),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(HomePalette.coral.opacity(0.3), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .pressable(scale: 0.98)
        .padding(.horizontal, 20)
    }
}
