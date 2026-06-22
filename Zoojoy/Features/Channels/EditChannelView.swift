import SwiftUI
import PhotosUI

@MainActor
final class EditChannelViewModel: ObservableObject {
    let slug: String

    @Published var channel: Channel?
    @Published var title = ""
    @Published var description = ""
    @Published var avatar: ChannelUploadFile?
    @Published var cover: ChannelUploadFile?
    @Published var loading = false
    @Published var saving = false
    @Published var error: String?

    init(slug: String) { self.slug = slug }

    var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving
    }

    func load() async {
        loading = true
        error = nil
        if channel == nil,
           let cached: Channel = ResponseCache.shared.object(for: ChannelsAPI.channelCacheKey(slug)) {
            channel = cached
            title = cached.title
            description = cached.description
        }
        do {
            let ch = try await ChannelsAPI.fetchChannel(slug: slug)
            channel = ch
            title = ch.title
            description = ch.description
        } catch {
            if channel == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func save() async -> Bool {
        saving = true
        error = nil
        defer { saving = false }
        do {
            let updated = try await ChannelsAPI.updateChannel(
                slug: slug,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                avatar: avatar,
                cover: cover
            )
            channel = updated
            return true
        } catch {
            self.error = zjErrorMessage(error)
            return false
        }
    }
}

/// Edit a channel — title, description, avatar, cover. Owner / staff only.
struct EditChannelView: View {
    let slug: String
    @StateObject private var model: EditChannelViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var avatarItem: PhotosPickerItem?
    @State private var coverItem: PhotosPickerItem?

    init(slug: String) {
        self.slug = slug
        _model = StateObject(wrappedValue: EditChannelViewModel(slug: slug))
    }

    var body: some View {
        Group {
            if model.loading && model.channel == nil {
                Form {
                    Section {
                        SkeletonRow(avatar: true, lines: 1)
                        SkeletonRow(avatar: true, lines: 1)
                    }
                    Section { SkeletonBar(height: 20) }
                    Section { SkeletonBar(height: 80) }
                }
                .shimmering()
            } else if let error = model.error, model.channel == nil {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if let channel = model.channel, !channel.canPost {
                ContentUnavailableView(t("channels.edit.noAccess", "Нет доступа"),
                                       systemImage: "lock.fill",
                                       description: Text(t("channels.edit.noAccessDesc", "Только владелец канала или модератор может редактировать.")))
            } else {
                form
            }
        }
        .zjScreen()
        .navigationTitle(t("chat.editing", "Редактирование"))
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if model.saving {
                    ProgressView()
                } else if model.channel?.canPost == true {
                    Button(t("common.save", "Сохранить")) {
                        Task { if await model.save() { dismiss() } }
                    }
                    .disabled(!model.canSave)
                }
            }
        }
        .task { if model.channel == nil { await model.load() } }
        .onChange(of: avatarItem) { _, item in
            Task { model.avatar = await loadFile(item, field: "avatar", defaultName: "avatar.jpg") }
        }
        .onChange(of: coverItem) { _, item in
            Task { model.cover = await loadFile(item, field: "cover", defaultName: "cover.jpg") }
        }
    }

    private var form: some View {
        Form {
            Section {
                ChannelImagePickerRow(
                    title: t("channels.edit.cover", "Обложка (16:9)"),
                    systemImage: "photo",
                    item: $coverItem,
                    file: $model.cover,
                    existingURL: model.channel?.coverURL
                )
                ChannelImagePickerRow(
                    title: t("channels.edit.avatar", "Аватар"),
                    systemImage: "camera",
                    item: $avatarItem,
                    file: $model.avatar,
                    existingURL: model.channel?.avatarURL
                )
            }

            Section(t("channels.edit.titleLabel", "Название")) {
                TextField(t("channels.edit.titlePlaceholder", "Название канала"), text: $model.title)
            }

            Section(t("volunteer.descLabel", "Описание")) {
                TextField(t("channels.edit.descPlaceholder", "О чём этот канал?"), text: $model.description, axis: .vertical)
                    .lineLimit(4...10)
            }

            if let error = model.error {
                Section {
                    Text(error).foregroundStyle(.red).font(.callout)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
