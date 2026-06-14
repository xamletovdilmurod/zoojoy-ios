import SwiftUI

@MainActor
final class ChannelInfoViewModel: ObservableObject {
    let slug: String
    @Published var channel: Channel?
    @Published var loading = false
    @Published var error: String?

    init(slug: String) { self.slug = slug }

    func load() async {
        loading = true
        error = nil
        if channel == nil,
           let cached: Channel = ResponseCache.shared.object(for: ChannelsAPI.channelCacheKey(slug)) {
            channel = cached
        }
        do {
            channel = try await ChannelsAPI.fetchChannel(slug: slug)
        } catch {
            if channel == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Channel info / about screen: hero avatar, name, subscriber count, share
/// link, description, and rows for subscribers + (owner) settings.
struct ChannelInfoView: View {
    let slug: String
    @StateObject private var model: ChannelInfoViewModel

    init(slug: String) {
        self.slug = slug
        _model = StateObject(wrappedValue: ChannelInfoViewModel(slug: slug))
    }

    var body: some View {
        Group {
            if model.loading && model.channel == nil {
                infoSkeleton
            } else if let error = model.error, model.channel == nil {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if let channel = model.channel {
                content(channel: channel)
            }
        }
        .navigationTitle("Информация")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let channel = model.channel, channel.canPost {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        EditChannelView(slug: slug)
                    } label: {
                        Label("Изменить", systemImage: "pencil")
                    }
                }
            }
        }
        .task { if model.channel == nil { await model.load() } }
    }

    @ViewBuilder
    private func content(channel: Channel) -> some View {
        List {
            Section {
                VStack(spacing: 10) {
                    ChannelAvatar(channel: channel, size: 120)
                    HStack(spacing: 8) {
                        Text(channel.title)
                            .font(.title.weight(.bold))
                            .multilineTextAlignment(.center)
                        if channel.isVerified {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(.tint)
                        }
                    }
                    Text("\(channel.subscribersCount) " + pluralRu(channel.subscribersCount, "подписчик", "подписчика", "подписчиков"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)

            Section("Поделиться") {
                ShareLink(item: URL(string: channel.shareURL) ?? URL(string: "https://www.zoojoy.uz")!,
                          message: Text("\(channel.title) — Zoojoy")) {
                    HStack {
                        Text(channel.shareURL)
                            .foregroundStyle(.tint)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "square.and.arrow.up").foregroundStyle(.secondary)
                    }
                }
            }

            if !channel.description.isEmpty {
                Section("Описание") {
                    Text(channel.description)
                        .font(.body)
                        .textSelection(.enabled)
                }
            }

            Section {
                NavigationLink {
                    ChannelSubscribersView(slug: slug)
                } label: {
                    Label {
                        HStack {
                            Text("Подписчики")
                            Spacer()
                            Text("\(channel.subscribersCount)").foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "person.2.fill").foregroundStyle(.tint)
                    }
                }

                if let groupId = channel.discussionGroup {
                    NavigationLink {
                        ConversationView(conversationId: groupId)
                    } label: {
                        Label("Открыть обсуждение", systemImage: "bubble.left.and.bubble.right.fill")
                    }
                }

                if channel.canPost {
                    NavigationLink {
                        ChannelSettingsView(slug: slug)
                    } label: {
                        Label("Настройки канала", systemImage: "gearshape.fill")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var infoSkeleton: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Circle().fill(Color(.systemGray5)).frame(width: 120, height: 120)
                    SkeletonBar(width: 180, height: 24)
                    SkeletonBar(width: 110, height: 14)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)

            Section { SkeletonBar(height: 18) }
            Section {
                SkeletonRow(avatar: false, lines: 1)
                SkeletonRow(avatar: false, lines: 1)
            }
        }
        .listStyle(.insetGrouped)
        .shimmering()
    }
}
