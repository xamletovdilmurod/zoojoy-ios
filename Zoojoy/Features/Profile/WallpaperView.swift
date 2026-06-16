import SwiftUI
import PhotosUI

@MainActor
final class WallpaperViewModel: ObservableObject {
    enum Mode: String, CaseIterable { case personal, global }

    let convoId: Int
    @Published var mode: Mode = .personal
    @Published var pickedItem: PhotosPickerItem? { didSet { Task { await loadPicked() } } }
    @Published var pickedData: Data?
    @Published var caption = ""
    @Published var busy = false
    @Published var alert: AlertItem?
    @Published var done = false

    struct AlertItem: Identifiable { let id = UUID(); let title: String; let message: String }

    init(convoId: Int) { self.convoId = convoId }

    private func loadPicked() async {
        pickedData = await ProfilePhotoLoader.load(pickedItem)
    }

    func submit() async {
        guard let pickedData else {
            alert = .init(title: t("wallpaper.pickPhotoTitle", "Выберите фото"),
                          message: t("wallpaper.pickPhotoMessage", "Сначала выберите изображение из галереи."))
            return
        }
        let snapshot = done
        switch mode {
        case .personal:
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { done = true }
            do { try await ProfileAPI.setPersonalWallpaper(convoId: convoId, image: pickedData) }
            catch {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { done = snapshot }
                alert = .init(title: t("publicProfile.failedTitle", "Не удалось"), message: zjErrorMessage(error))
            }
        case .global:
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { done = true }
            do {
                try await ProfileAPI.proposeGlobalWallpaper(
                    convoId: convoId, image: pickedData,
                    caption: caption.trimmingCharacters(in: .whitespacesAndNewlines))
            } catch {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { done = snapshot }
                alert = .init(title: t("publicProfile.failedTitle", "Не удалось"), message: zjErrorMessage(error))
            }
        }
    }

    func clearGlobal() async {
        let snapshot = done
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { done = true }
        do { try await ProfileAPI.clearGlobalWallpaper(convoId: convoId) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { done = snapshot }
            alert = .init(title: t("publicProfile.failedTitle", "Не удалось"), message: zjErrorMessage(error))
        }
    }
}

/// Chat-wallpaper picker — personal (only you) or global (proposed to the
/// partner). Mirrors RN `app/wallpaper/[id].tsx`. Presented by the chat
/// domain with the conversation id; the existing-wallpaper preview URL
/// and the "approved global exists" flag are passed in so this view stays
/// independent of the chat models.
struct WallpaperView: View {
    @StateObject private var model: WallpaperViewModel
    @Environment(\.dismiss) private var dismiss

    /// Current wallpaper to show when nothing fresh is picked yet.
    let existingPreviewURL: URL?
    /// Whether an approved global wallpaper already exists (enables "clear").
    let hasApprovedGlobal: Bool
    @State private var showClearConfirm = false

    init(convoId: Int, existingPreviewURL: URL? = nil, hasApprovedGlobal: Bool = false) {
        _model = StateObject(wrappedValue: WallpaperViewModel(convoId: convoId))
        self.existingPreviewURL = existingPreviewURL
        self.hasApprovedGlobal = hasApprovedGlobal
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                previewTile
                modePicker
                Text(model.mode == .personal
                     ? t("wallpaper.personalHint", "Эти обои увидите только вы в этой переписке. У собеседника останутся его обои.")
                     : t("wallpaper.globalHint", "Партнёру отправится предложение установить эти обои для обоих. Они начнут показываться, когда партнёр согласится."))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if model.mode == .global { captionField }
                if model.pickedData != nil { confirmButton }
                if hasApprovedGlobal { clearGlobalButton }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(t("chatDetail.chatWallpaper", "Обои чата"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if model.busy { ProgressView() }
                else {
                    Button(model.mode == .global
                           ? t("wallpaper.propose", "Предложить")
                           : t("publicProfile.done", "Готово")) {
                        Task { await model.submit() }
                    }
                    .disabled(model.pickedData == nil)
                }
            }
        }
        .onChange(of: model.done) { if model.done { dismiss() } }
        .alert(item: $model.alert) { item in
            Alert(title: Text(item.title), message: Text(item.message),
                  dismissButton: .default(Text(t("common.ok", "OK"))) {
                      if item.title == t("wallpaper.proposalSent", "Предложение отправлено") { dismiss() }
                  })
        }
        .confirmationDialog(t("wallpaper.clearGlobalConfirmTitle", "Снять общие обои?"), isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button(t("wallpaper.clear", "Снять"), role: .destructive) { Task { await model.clearGlobal() } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(t("wallpaper.clearGlobalConfirmMessage", "Обои перестанут показываться у обоих участников."))
        }
    }

    private var previewTile: some View {
        PhotosPicker(selection: $model.pickedItem, matching: .images) {
            ZStack {
                if let data = model.pickedData, let img = UIImage(data: data) {
                    Image(uiImage: img).resizable().scaledToFill().frame(height: 240)
                } else if let url = existingPreviewURL {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
                        ProgressView()
                    }
                    .frame(height: 240)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                        Text(t("wallpaper.choosePhoto", "Выбрать фото")).font(.subheadline.weight(.semibold))
                        Text(t("wallpaper.fromYourGallery", "Из вашей галереи")).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var modePicker: some View {
        Picker(t("wallpaper.mode", "Режим"), selection: $model.mode) {
            ForEach(WallpaperViewModel.Mode.allCases, id: \.self) { Text(modeLabel($0)).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private func modeLabel(_ mode: WallpaperViewModel.Mode) -> String {
        mode == .personal
            ? t("chatList.tabPrivate", "Личные")
            : t("wallpaper.modeGlobal", "Общие")
    }

    private var captionField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t("wallpaper.captionLabel", "ОПИСАНИЕ (НЕОБЯЗАТЕЛЬНО)"))
                .font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            TextField(t("wallpaper.captionPlaceholder", "Зачем эти обои? (макс. 240 символов)"), text: $model.caption, axis: .vertical)
                .lineLimit(2...4)
                .onChange(of: model.caption) {
                    if model.caption.count > 240 { model.caption = String(model.caption.prefix(240)) }
                }
            Text("\(model.caption.count) / 240").font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var confirmButton: some View {
        Button {
            Task { await model.submit() }
        } label: {
            Label(model.mode == .global
                    ? t("wallpaper.proposeGlobal", "Предложить общие обои")
                    : t("wallpaper.setThisWallpaper", "Установить эти обои"),
                  systemImage: model.mode == .global ? "paperplane.fill" : "checkmark")
                .font(.headline).foregroundStyle(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 16)
                .background(profileCoral, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(model.busy)
    }

    private var clearGlobalButton: some View {
        Button(role: .destructive) {
            showClearConfirm = true
        } label: {
            Label(t("wallpaper.clearGlobal", "Снять общие обои"), systemImage: "trash")
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .foregroundStyle(profileCoral)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}
