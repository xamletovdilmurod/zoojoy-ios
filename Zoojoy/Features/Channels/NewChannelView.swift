import SwiftUI
import PhotosUI

@MainActor
final class NewChannelViewModel: ObservableObject {
    @Published var title = ""
    @Published var description = ""
    @Published var avatar: ChannelUploadFile?
    @Published var cover: ChannelUploadFile?
    @Published var saving = false
    @Published var error: String?

    var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving
    }

    func create() async -> Channel? {
        saving = true
        error = nil
        defer { saving = false }
        do {
            let input = ChannelsAPI.ChannelInput(
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                avatar: avatar,
                cover: cover
            )
            return try await ChannelsAPI.createChannel(input)
        } catch {
            self.error = zjErrorMessage(error)
            return nil
        }
    }
}

/// Create a new channel — staff only. Title + description + optional
/// avatar / cover. On success, replaces itself with the new channel feed.
struct NewChannelView: View {
    @StateObject private var model = NewChannelViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var createdSlug: String?
    @State private var avatarItem: PhotosPickerItem?
    @State private var coverItem: PhotosPickerItem?

    var body: some View {
        Form {
            Section {
                ChannelImagePickerRow(
                    title: t("channels.new.cover", "Обложка (16:9)"),
                    systemImage: "photo",
                    item: $coverItem,
                    file: $model.cover
                )
                ChannelImagePickerRow(
                    title: t("channels.new.avatar", "Аватар"),
                    systemImage: "camera",
                    item: $avatarItem,
                    file: $model.avatar
                )
            }

            Section(t("channels.new.titleLabel", "Название")) {
                TextField("Zoojoy", text: $model.title)
            }

            Section(t("channels.new.descLabel", "Описание")) {
                TextField(t("channels.new.descPlaceholder", "О чём этот канал?"), text: $model.description, axis: .vertical)
                    .lineLimit(4...10)
            }

            if let error = model.error {
                Section {
                    Text(error).foregroundStyle(.red).font(.callout)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(t("channels.new.title", "Новый канал"))
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if model.saving {
                    ProgressView()
                } else {
                    Button(t("channels.new.create", "Создать")) {
                        Task {
                            if let channel = await model.create() {
                                createdSlug = channel.slug
                            }
                        }
                    }
                    .disabled(!model.canSave)
                }
            }
        }
        .navigationDestination(item: $createdSlug) { slug in
            ChannelView(slug: slug)
        }
        .onChange(of: avatarItem) { _, item in
            Task { model.avatar = await loadFile(item, field: "avatar", defaultName: "avatar.jpg") }
        }
        .onChange(of: coverItem) { _, item in
            Task { model.cover = await loadFile(item, field: "cover", defaultName: "cover.jpg") }
        }
        .zjScreen()
    }
}

/// One Form row that previews a picked image (or a placeholder) and opens
/// the photo library. Shared by the create + edit channel screens.
struct ChannelImagePickerRow: View {
    let title: String
    let systemImage: String
    @Binding var item: PhotosPickerItem?
    @Binding var file: ChannelUploadFile?
    /// Pre-existing remote image to show before the user picks a new one.
    var existingURL: URL? = nil

    var body: some View {
        PhotosPicker(selection: $item, matching: .images) {
            HStack(spacing: 12) {
                preview
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let file, let img = UIImage(data: file.data) {
            Image(uiImage: img).resizable().scaledToFill()
        } else if let existingURL {
            AsyncImage(url: existingURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                placeholder
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Color.zjElevated
            Image(systemName: systemImage).foregroundStyle(.secondary)
        }
    }
}

/// Loads a `PhotosPickerItem` into a multipart-ready upload file under the
/// given field name. Shared by create + edit channel screens.
@MainActor
func loadFile(_ item: PhotosPickerItem?, field: String, defaultName: String) async -> ChannelUploadFile? {
    guard let item, let data = try? await item.loadTransferable(type: Data.self) else { return nil }
    let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
    return ChannelUploadFile(
        field: field,
        data: data,
        filename: isPNG ? defaultName.replacingOccurrences(of: ".jpg", with: ".png") : defaultName,
        mime: isPNG ? "image/png" : "image/jpeg"
    )
}
