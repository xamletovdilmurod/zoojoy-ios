import SwiftUI
import PhotosUI

@MainActor
final class ShelterStoriesViewModel: ObservableObject {
    @Published var stories: [ShelterStory] = []
    @Published var loading = false
    @Published var error: String?

    func load() async {
        loading = true
        error = nil
        if stories.isEmpty, let cached: [ShelterStory] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.stories) {
            stories = cached
        }
        do {
            stories = try await SheltersAPI.listStories()
        } catch {
            if stories.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func delete(_ story: ShelterStory) async {
        do {
            try await SheltersAPI.deleteStory(id: story.id)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                stories.removeAll { $0.id == story.id }
            }
        } catch {
            self.error = zjErrorMessage(error)
        }
    }
}

/// Shelter stories grid + composer entry. Mirrors
/// `app/(shelter)/stories.tsx`. Stories are visible 24h in subscriber feeds.
struct ShelterStoriesView: View {
    @StateObject private var model = ShelterStoriesViewModel()
    @State private var showComposer = false
    @State private var pendingDelete: ShelterStory?

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        Group {
            if model.loading && model.stories.isEmpty {
                storiesSkeleton
            } else if let error = model.error, model.stories.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                content
            }
        }
        .navigationTitle(t("shelters.stories.title", "Истории"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showComposer = true } label: { Label(t("common.create", "Создать"), systemImage: "plus") }
            }
        }
        .task { if model.stories.isEmpty { await model.load() } }
        .sheet(isPresented: $showComposer) {
            ShelterStoryComposerView {
                showComposer = false
                Task { await model.load() }
            }
        }
        .confirmationDialog(t("shelters.stories.deleteConfirmTitle", "Удалить историю?"), isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible) {
            Button(t("common.delete", "Удалить"), role: .destructive) {
                if let s = pendingDelete { Task { await model.delete(s) } }
            }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(t("common.cannotUndo", "Это действие нельзя отменить."))
        }
        .alert(t("publicProfile.failedTitle", "Не удалось"), isPresented: Binding(
            get: { model.error != nil && !model.stories.isEmpty },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: { Text(model.error ?? "") }
    }

    private var storiesSkeleton: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(0..<6, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.systemGray5))
                        .aspectRatio(1.0, contentMode: .fit)
                }
            }
            .padding()
            .shimmering()
        }
    }

    private var content: some View {
        ScrollView {
            if model.stories.isEmpty {
                ShelterEmptyState(icon: "photo", title: t("shelters.stories.emptyTitle", "Пока нет историй"),
                                  message: t("shelters.stories.emptyMessage", "Опубликуйте первую — она появится в лентах подписчиков на 24 часа."))
                    .padding(.top, 40)
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(model.stories) { story in
                        storyTile(story)
                    }
                }
                .padding()
            }
        }
        .refreshable { await model.load() }
        .zjScreen()
    }

    private func storyTile(_ story: ShelterStory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                PetAsyncImage(url: story.previewURL)
                    .aspectRatio(1.0, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if story.isVideo {
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(.white)
                                .padding(6)
                        }
                    }
                Button {
                    pendingDelete = story
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white, .black.opacity(0.5))
                        .padding(6)
                }
            }
            Text(story.caption.isEmpty ? t("shelters.stories.activeStory", "Активная история") : story.caption)
                .font(.caption.weight(.semibold)).lineLimit(2)
            Text(shelterRelativeTime(story.createdAt))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Composer

@MainActor
final class ShelterStoryComposerViewModel: ObservableObject {
    @Published var kind: ShelterStoryKind = .update
    @Published var caption = ""
    @Published var item: PhotosPickerItem?
    @Published var busy = false
    @Published var error: String?

    func post(onDone: @escaping () -> Void) async {
        guard let item else { error = t("shelters.stories.pickPhotoFirst", "Выберите фото."); return }
        busy = true
        defer { busy = false }
        guard let img = await PhotoLoader.load([item]).first else {
            error = t("shelters.stories.photoPrepareFailed", "Не удалось подготовить фото.")
            return
        }
        let media = ShelterUploadFile(field: "image", data: img.data, filename: "story.jpg", mime: "image/jpeg")
        do {
            _ = try await SheltersAPI.postStory(kind: kind, caption: caption, media: media)
            onDone()
        } catch {
            self.error = zjErrorMessage(error)
        }
    }
}

struct ShelterStoryComposerView: View {
    @StateObject private var model = ShelterStoryComposerViewModel()
    @Environment(\.dismiss) private var dismiss
    let onDone: () -> Void

    private var kinds: [(ShelterStoryKind, String)] {
        [
            (.update, t("shelters.stories.kind.update", "Новость")),
            (.adoption, t("catalog.adoption", "Усыновление")),
            (.memory, t("shelters.stories.kind.memory", "Память")),
            (.help, t("shelters.stories.kind.help", "Нужна помощь")),
        ]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotosPicker(selection: $model.item, matching: .images) {
                        Label(model.item == nil ? t("shelters.stories.pickPhoto", "Выбрать фото") : t("shelters.stories.photoSelected", "Фото выбрано"), systemImage: "photo")
                    }
                    .disabled(model.busy)
                }
                Section(t("shelters.stories.typeLabel", "Тип")) {
                    Picker(t("shelters.stories.typeLabel", "Тип"), selection: $model.kind) {
                        ForEach(kinds, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .pickerStyle(.menu)
                }
                Section(t("shelters.stories.captionLabel", "Подпись")) {
                    TextField(t("shelters.stories.captionLabel", "Подпись"), text: $model.caption, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    Button {
                        Task { await model.post(onDone: onDone) }
                    } label: {
                        HStack {
                            if model.busy { ProgressView() }
                            Text(t("shelters.stories.createStory", "Создать историю"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(model.busy)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle(t("shelters.stories.newStory", "Новая история"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(t("common.cancel", "Отмена")) { dismiss() }
                }
            }
            .alert(t("publicProfile.failedTitle", "Не удалось"), isPresented: Binding(
                get: { model.error != nil }, set: { if !$0 { model.error = nil } }
            )) {
                Button(t("common.ok", "OK"), role: .cancel) {}
            } message: { Text(model.error ?? "") }
        }
    }
}
