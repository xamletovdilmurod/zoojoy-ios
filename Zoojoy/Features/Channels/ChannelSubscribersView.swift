import SwiftUI

@MainActor
final class ChannelSubscribersViewModel: ObservableObject {
    let slug: String
    @Published var subscribers: [ChannelSubscriber] = []
    @Published var loading = false
    @Published var error: String?

    init(slug: String) { self.slug = slug }

    func load() async {
        loading = true
        error = nil
        if subscribers.isEmpty,
           let cached: [ChannelSubscriber] = ResponseCache.shared.list(for: ChannelsAPI.subscribersCacheKey(slug)) {
            subscribers = cached
        }
        do {
            subscribers = try await ChannelsAPI.fetchChannelSubscribers(slug: slug)
        } catch {
            if subscribers.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Channel subscribers list. The owner is shown first with a "ВЛАДЕЛЕЦ"
/// badge, followed by the rest of the subscribers.
struct ChannelSubscribersView: View {
    let slug: String
    @StateObject private var model: ChannelSubscribersViewModel
    @Namespace private var heroNS

    init(slug: String) {
        self.slug = slug
        _model = StateObject(wrappedValue: ChannelSubscribersViewModel(slug: slug))
    }

    var body: some View {
        Group {
            if model.loading && model.subscribers.isEmpty {
                ScrollView { SkeletonList(count: 8, style: .row).padding(.top, 4) }
            } else if let error = model.error, model.subscribers.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if model.subscribers.isEmpty {
                ContentUnavailableView(t("channels.subscribers.empty", "Пока никто не подписан"),
                                       systemImage: "person.2",
                                       description: nil)
            } else {
                List(model.subscribers) { sub in
                    NavigationLink {
                        // Plain push — the .zoom navigation transition glitches on
                        // this full-screen profile (it bleeds under the nav bar and
                        // has its own avatar zoom source), leaving it scaled/offset.
                        UserProfileView(username: sub.username)
                    } label: {
                        SubscriberRow(subscriber: sub, heroNS: heroNS)
                    }
                    .zjRow()
                }
                .listStyle(.plain)
                .refreshable { await model.load() }
            }
        }
        .zjScreen()
        .navigationTitle(t("channels.subscribers.title", "Подписчики"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.subscribers.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Text("\(model.subscribers.count)").foregroundStyle(.secondary)
                }
            }
        }
        .task { if model.subscribers.isEmpty { await model.load() } }
    }
}

struct SubscriberRow: View {
    let subscriber: ChannelSubscriber
    var heroNS: Namespace.ID

    var body: some View {
        HStack(spacing: 12) {
            SocRingedAvatar(url: subscriber.avatarURL,
                            initials: String(subscriber.name.prefix(1)).uppercased(),
                            size: 46,
                            ring: subscriber.profileRing ?? "none")
                .zoomSource(id: subscriber.id, in: heroNS)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(subscriber.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let iconURL = subscriber.emojiStatusIcon?.iconURL {
                        AsyncImage(url: iconURL) { image in
                            image.resizable().scaledToFit()
                        } placeholder: { Color.clear }
                        .frame(width: 15, height: 15)
                    } else if let emoji = subscriber.emojiStatus, !emoji.isEmpty {
                        Text(emoji).font(.subheadline)
                    }
                    if subscriber.hasVerifiedTick {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                            .foregroundStyle(.tint)
                    }
                    if subscriber.isOwner {
                        Text(t("channels.subscribers.ownerBadge", "ВЛАДЕЛЕЦ"))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.42))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(red: 1.0, green: 0.42, blue: 0.42).opacity(0.18), in: Capsule())
                    }
                }
                Text("@\(subscriber.username)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()
        }
        .padding(.vertical, 4)
    }
}
