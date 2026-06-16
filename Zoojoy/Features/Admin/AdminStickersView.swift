import SwiftUI
import PhotosUI

@MainActor
final class AdminStickersViewModel: ObservableObject {
    @Published var packs: [AdminStickerPack] = []
    @Published var detail: AdminStickerPackDetail?
    @Published var activeSlug: String?
    @Published var loadingPacks = false
    @Published var loadingDetail = false
    @Published var uploading = false
    @Published var creating = false
    @Published var error: String?

    private let packsKey = "admin.stickers.packs"
    private func detailKey(_ slug: String) -> String { "admin.stickers.pack.\(slug)" }

    func loadPacks() async {
        loadingPacks = true; error = nil
        if packs.isEmpty, let cached: [AdminStickerPack] = ResponseCache.shared.list(for: packsKey) {
            packs = cached
            if activeSlug == nil, let first = packs.first { await select(first.slug) }
        }
        do {
            packs = try await AdminAPI.listStickerPacks(cacheKey: packsKey)
            if activeSlug == nil, let first = packs.first { await select(first.slug) }
        } catch { if packs.isEmpty { self.error = zjErrorMessage(error) } }
        loadingPacks = false
    }

    func select(_ slug: String) async {
        let switching = activeSlug != slug
        activeSlug = slug
        let key = detailKey(slug)
        if switching { detail = nil }
        if detail == nil, let cached: AdminStickerPackDetail = ResponseCache.shared.object(for: key) {
            detail = cached
        }
        loadingDetail = true
        do { detail = try await AdminAPI.stickerPack(slug: slug, cacheKey: key) }
        catch { if detail == nil { self.error = zjErrorMessage(error) } }
        loadingDetail = false
    }

    func createPack(title: String, emoji: String) async {
        creating = true; defer { creating = false }
        do {
            let pack = try await AdminAPI.createStickerPack(
                title: title.trimmingCharacters(in: .whitespaces),
                coverEmoji: emoji.isEmpty ? "✨" : emoji)
            packs.insert(pack, at: 0)
            await select(pack.slug)
        } catch { self.error = zjErrorMessage(error) }
    }

    func upload(data: Data) async {
        guard let slug = activeSlug else { return }
        uploading = true; defer { uploading = false }
        let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        do {
            _ = try await AdminAPI.uploadSticker(
                slug: slug, image: data,
                filename: isPNG ? "sticker.png" : "sticker.jpg",
                mime: isPNG ? "image/png" : "image/jpeg")
            await select(slug)
            await loadPacks()
        } catch { self.error = zjErrorMessage(error) }
    }
}

/// Admin sticker-pack manager — create packs and upload stickers from
/// the phone. Pack strip on top, sticker grid below.
struct AdminStickersView: View {
    @StateObject private var model = AdminStickersViewModel()
    @State private var showCreate = false
    @State private var pickerItem: PhotosPickerItem?

    private let grid = [GridItem(.adaptive(minimum: 88), spacing: 10)]

    var body: some View {
        VStack(spacing: 0) {
            packStrip

            if let detail = model.detail {
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.title).font(.headline)
                    Text("\(detail.stickers.count) \(pluralRu(detail.stickers.count, "стикер", "стикера", "стикеров"))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal).padding(.top, 4)
            }

            if model.activeSlug == nil && !model.loadingPacks {
                AdmEmpty(title: t("admin.stickers.emptyHint", "Нажмите [+] вверху, чтобы создать первый стикерпак."),
                         systemImage: "folder.badge.plus")
            } else {
                ScrollView {
                    LazyVGrid(columns: grid, spacing: 10) {
                        if model.activeSlug != nil {
                            PhotosPicker(selection: $pickerItem, matching: .images) {
                                addTile
                            }
                        }
                        if model.loadingDetail && model.detail == nil {
                            ForEach(0..<8, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(Color(.systemGray5))
                                    .frame(width: 88, height: 88)
                                    .shimmering()
                            }
                        }
                        ForEach(model.detail?.stickers ?? []) { sticker in
                            stickerTile(sticker)
                        }
                    }
                    .padding()
                }
            }
        }
        .navigationTitle(t("admin.stickers.title", "Стикерпаки"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.packs.isEmpty { await model.loadPacks() } }
        .sheet(isPresented: $showCreate) {
            CreatePackSheet(busy: model.creating) { title, emoji in
                Task { await model.createPack(title: title, emoji: emoji); showCreate = false }
            } onCancel: { showCreate = false }
        }
        .onChange(of: pickerItem) {
            guard let item = pickerItem else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await model.upload(data: data)
                }
                pickerItem = nil
            }
        }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) { Button(t("common.ok", "OK")) { model.error = nil } } message: { if let e = model.error { Text(e) } }
    }

    private var packStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { showCreate = true } label: {
                    Image(systemName: "plus")
                        .font(.title3)
                        .frame(width: 56, height: 56)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                ForEach(model.packs) { pack in
                    Button { Task { await model.select(pack.slug) } } label: {
                        packTile(pack)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal).padding(.vertical, 8)
        }
    }

    private func packTile(_ pack: AdminStickerPack) -> some View {
        let active = model.activeSlug == pack.slug
        return ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(active ? Color.accentColor.opacity(0.18) : Color(.secondarySystemBackground))
            if let url = pack.coverURL {
                AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: {
                    Text(pack.coverEmoji ?? "✨").font(.title2)
                }
                .frame(width: 44, height: 44)
            } else {
                Text(pack.coverEmoji ?? "✨").font(.title2)
            }
        }
        .frame(width: 56, height: 56)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.accentColor, lineWidth: active ? 1.5 : 0)
        )
    }

    private var addTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .stroke(style: StrokeStyle(lineWidth: 1, dash: [4]))
                .foregroundStyle(.secondary)
            if model.uploading { ProgressView() } else { Image(systemName: "plus").font(.title2) }
        }
        .frame(width: 88, height: 88)
    }

    private func stickerTile(_ sticker: AdminStickerThumb) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(Color(.tertiarySystemFill))
            AsyncImage(url: sticker.imageURL) { $0.resizable().scaledToFit() } placeholder: {
                ProgressView()
            }
            .frame(width: 76, height: 76)
        }
        .frame(width: 88, height: 88)
    }
}

private struct CreatePackSheet: View {
    let busy: Bool
    let onCreate: (String, String) -> Void
    let onCancel: () -> Void
    @State private var title = ""
    @State private var emoji = "✨"

    var body: some View {
        NavigationStack {
            Form {
                Section(t("admin.stickers.nameLabel", "Название")) {
                    TextField(t("admin.stickers.namePlaceholder", "Например, Котики"), text: $title)
                }
                Section(t("admin.stickers.coverEmojiLabel", "Эмодзи-обложка")) {
                    TextField("✨", text: $emoji)
                        .onChange(of: emoji) { if emoji.count > 8 { emoji = String(emoji.prefix(8)) } }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle(t("admin.stickers.newPack", "Новый стикерпак"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("common.cancel", "Отмена")) { onCancel() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button(t("admin.stickers.create", "Создать")) { onCreate(title, emoji) }
                            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }
}
