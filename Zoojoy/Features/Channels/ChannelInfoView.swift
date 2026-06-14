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
        do {
            channel = try await ChannelsAPI.fetchChannel(slug: slug)
        } catch {
            self.error = zjErrorMessage(error)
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
                ProgressView("Загрузка…").frame(maxWidth: .infinity, maxHeight: .infinity)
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
}
