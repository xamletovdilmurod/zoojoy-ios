import SwiftUI

@MainActor
final class ChannelsListViewModel: ObservableObject {
    @Published var channels: [Channel] = []
    @Published var loading = false
    @Published var error: String?

    func load() async {
        loading = true
        error = nil
        if channels.isEmpty,
           let cached: [Channel] = ResponseCache.shared.list(for: ChannelsAPI.listCacheKey) {
            channels = cached
        }
        do {
            channels = try await ChannelsAPI.listChannels()
        } catch {
            if channels.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Channels home — list of broadcast channels. Staff see a "Создать канал"
/// banner. Tapping a row opens its feed.
struct ChannelsListView: View {
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var model = ChannelsListViewModel()

    private var isStaff: Bool {
        if case let .signedIn(user) = auth.phase { return user.isStaff ?? false }
        return false
    }

    /// Standalone "Создать канал" banner used in the cold-load skeleton
    /// (the loaded state renders the same affordance as a List section).
    private var createBanner: some View {
        NavigationLink {
            NewChannelView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("channels.create", "Создать канал"))
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(t("channels.modsOnly", "Только для модераторов"))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
            }
            .padding(12)
            .background(Color(red: 0.13, green: 0.62, blue: 0.85),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    var body: some View {
        Group {
                if model.loading && model.channels.isEmpty {
                    ScrollView {
                        if isStaff { createBanner }
                        SkeletonList(count: 7, style: .row)
                            .padding(.top, 4)
                    }
                } else if let error = model.error, model.channels.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else {
                    List {
                        if isStaff {
                            Section {
                                NavigationLink {
                                    NewChannelView()
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.title2)
                                            .foregroundStyle(.white)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(t("channels.create", "Создать канал"))
                                                .font(.headline)
                                                .foregroundStyle(.white)
                                            Text(t("channels.modsOnly", "Только для модераторов"))
                                                .font(.caption)
                                                .foregroundStyle(.white.opacity(0.8))
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                                .listRowBackground(Color(red: 0.13, green: 0.62, blue: 0.85))
                            }
                        }

                        if model.channels.isEmpty {
                            ContentUnavailableView(t("channels.empty.title", "Пока нет каналов"),
                                                   systemImage: "antenna.radiowaves.left.and.right",
                                                   description: Text(t("channels.empty.desc", "Скоро появятся первые публикации")))
                        } else {
                            Section {
                                ForEach(model.channels) { channel in
                                    NavigationLink {
                                        // No zoom transition here: the channel
                                        // feed hides the tab bar, and a zoom
                                        // transition + `.toolbar(.hidden, for:
                                        // .tabBar)` together render a blank
                                        // destination on iOS 26. A plain push
                                        // renders the feed AND hides the bar.
                                        ChannelView(slug: channel.slug)
                                    } label: {
                                        ChannelRow(channel: channel)
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .refreshable { await model.load() }
                }
            }
            .navigationTitle(t("home.channelsTitle", "Каналы"))
            .task { if model.channels.isEmpty { await model.load() } }
            .sectionNavStack()
    }
}

/// One row in the channels list: avatar, title (+ tick), subscriber/post
/// counts, and a green "Подписан" badge when subscribed.
struct ChannelRow: View {
    let channel: Channel

    var body: some View {
        HStack(spacing: 12) {
            ChannelAvatar(channel: channel, size: 48)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(channel.title)
                        .font(.headline)
                        .lineLimit(1)
                    if channel.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.tint)
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if channel.isSubscribed {
                Text(t("channels.subscribed", "Подписан"))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.green, in: Capsule())
            }
        }
        .padding(.vertical, 4)
    }

    @MainActor private var subtitle: String {
        let subs = "\(channel.subscribersCount) " + pluralRu(channel.subscribersCount, "подписчик", "подписчика", "подписчиков")
        let posts = "\(channel.postsCount) " + pluralRu(channel.postsCount, "пост", "поста", "постов")
        return "\(subs) · \(posts)"
    }
}

/// Round channel avatar with a coral fallback bearing the channel initial.
struct ChannelAvatar: View {
    let channel: Channel
    var size: CGFloat = 48

    var body: some View {
        Group {
            if let url = channel.avatarURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    fallback
                }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var fallback: some View {
        ZStack {
            Color(red: 1.0, green: 0.55, blue: 0.38)
            Text(channel.initial)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(.white)
        }
    }
}
