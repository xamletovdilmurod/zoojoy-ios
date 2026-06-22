import SwiftUI

@MainActor
final class ChannelSettingsViewModel: ObservableObject {
    let slug: String
    @Published var channel: Channel?
    @Published var loading = false
    @Published var error: String?
    @Published var info: String?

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

    func createDiscussionGroup() async {
        guard let c = channel, c.discussionGroup == nil else { return }
        let snapshot = c
        error = nil
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            channel?.discussionGroup = -1
        }
        do {
            let result = try await ChannelsAPI.linkDiscussGroup(slug: slug)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                channel?.discussionGroup = result.discussionGroupId
            }
            if let refreshed = try? await ChannelsAPI.fetchChannel(slug: slug) {
                channel = refreshed
            }
            info = t("channelSettings.groupCreated", "Группа обсуждения создана.")
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { channel = snapshot }
            self.error = zjErrorMessage(error)
        }
    }
}

/// Channel settings — owner / staff. Edit channel, view subscribers, and
/// create / open the discussion group.
struct ChannelSettingsView: View {
    let slug: String
    @StateObject private var model: ChannelSettingsViewModel
    @State private var confirmCreateGroup = false

    init(slug: String) {
        self.slug = slug
        _model = StateObject(wrappedValue: ChannelSettingsViewModel(slug: slug))
    }

    var body: some View {
        Group {
            if let channel = model.channel, !channel.canPost {
                ContentUnavailableView(t("channelSettings.noAccess", "Нет доступа"),
                                       systemImage: "lock.fill",
                                       description: Text(t("channelSettings.noAccessDesc", "Доступно только владельцу канала или модератору.")))
            } else if let channel = model.channel {
                content(channel: channel)
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                // Always render content in the initial/loading state — an empty
                // body never "appears", so `.task` wouldn't fire and the screen
                // would stay blank without ever loading.
                List {
                    Section {
                        ForEach(0..<3, id: \.self) { _ in SkeletonRow(avatar: false, lines: 1) }
                    }
                }
                .listStyle(.insetGrouped)
                .shimmering()
            }
        }
        .zjScreen()
        .navigationTitle(t("channelSettings.title", "Настройки канала"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.channel == nil { await model.load() } }
        .confirmationDialog(t("channelSettings.createDiscussionTitle", "Создать обсуждение?"),
                            isPresented: $confirmCreateGroup, titleVisibility: .visible) {
            Button(t("channelSettings.create", "Создать")) { Task { await model.createDiscussionGroup() } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(t("channelSettings.createDiscussionMessage", "Будет создан групповой чат, в котором подписчики смогут обсуждать посты канала."))
        }
        .alert(t("publicProfile.done", "Готово"), isPresented: Binding(
            get: { model.info != nil }, set: { if !$0 { model.info = nil } }
        )) {
            Button(t("common.ok", "ОК"), role: .cancel) { model.info = nil }
        } message: { Text(model.info ?? "") }
        .alert(t("publicProfile.failedTitle", "Не удалось"), isPresented: Binding(
            get: { model.error != nil && model.channel != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(t("common.ok", "ОК"), role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    @ViewBuilder
    private func content(channel: Channel) -> some View {
        List {
            Section {
                NavigationLink {
                    EditChannelView(slug: slug)
                } label: {
                    Label(t("channelSettings.editChannel", "Редактировать канал"), systemImage: "pencil")
                }

                NavigationLink {
                    ChannelSubscribersView(slug: slug)
                } label: {
                    Label {
                        HStack {
                            Text(t("channelSettings.subscribers", "Подписчики"))
                            Spacer()
                            Text("\(channel.subscribersCount)").foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "person.2.fill").foregroundStyle(.green)
                    }
                }

                if let groupId = channel.discussionGroup, groupId > 0 {
                    NavigationLink {
                        ConversationView(conversationId: groupId)
                    } label: {
                        Label(t("channelSettings.openDiscussion", "Открыть обсуждение"), systemImage: "bubble.left.and.bubble.right.fill")
                    }
                } else if channel.discussionGroup != nil {
                    HStack {
                        ProgressView()
                        Text(t("channelSettings.creating", "Создание…")).foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        confirmCreateGroup = true
                    } label: {
                        Label(t("channelSettings.createDiscussionGroup", "Создать группу обсуждения"), systemImage: "bubble.left.and.bubble.right")
                    }
                }
            }

            Section {
                Text(t("channelSettings.fullSettingsHint", "Полные настройки (модераторы, удаление, расширенные права) доступны на сайте Zoojoy в админ-панели."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
    }
}
