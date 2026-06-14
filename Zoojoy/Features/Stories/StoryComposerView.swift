import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@MainActor
final class StoryComposerViewModel: ObservableObject {
    @Published var pickerItems: [PhotosPickerItem] = []
    /// Loaded image frames (first is primary, rest are carousel extras).
    @Published var images: [StoriesAPI.UploadMedia] = []
    @Published var previews: [UIImage] = []
    /// A picked video, when the user chose a clip instead of photos.
    @Published var video: StoriesAPI.UploadMedia?

    @Published var kind: StoryKind = .update
    @Published var caption = ""
    /// 24 (default) or 48.
    @Published var durationHours = 24

    @Published var pollOpen = false
    @Published var pollQuestion = ""
    @Published var pollOptions = ["", ""]

    @Published var posting = false
    @Published var error: String?
    @Published var loadingMedia = false

    var hasMedia: Bool { video != nil || !images.isEmpty }

    var cleanPollOptions: [String] {
        Array(pollOptions.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4))
    }
    var pollIsValid: Bool {
        pollOpen && pollQuestion.trimmingCharacters(in: .whitespaces).count >= 3 && cleanPollOptions.count >= 2
    }

    /// Loads whatever the picker returned. A single video → video story;
    /// one or more images → photo/carousel story.
    func loadPicked() async {
        loadingMedia = true
        defer { loadingMedia = false }
        video = nil
        images = []
        previews = []
        guard !pickerItems.isEmpty else { return }

        // Video case: the picker returned a movie. Try movie transfer
        // on the first item.
        if let first = pickerItems.first,
           let movie = try? await first.loadTransferable(type: StoryMovie.self) {
            if let data = try? Data(contentsOf: movie.url) {
                video = .init(data: data, filename: "story.mp4", mime: "video/mp4")
                try? FileManager.default.removeItem(at: movie.url)
                return
            }
        }

        // Image case: load up to 5 frames.
        var loaded: [StoriesAPI.UploadMedia] = []
        for item in pickerItems.prefix(5) {
            if let data = try? await item.loadTransferable(type: Data.self) {
                let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
                loaded.append(.init(
                    data: data,
                    filename: isPNG ? "story.png" : "story.jpg",
                    mime: isPNG ? "image/png" : "image/jpeg"
                ))
            }
        }
        images = loaded
        previews = loaded.compactMap { UIImage(data: $0.data) }
    }

    func submit() async -> Bool {
        guard hasMedia else { return false }
        posting = true
        error = nil
        defer { posting = false }

        let primary: StoriesAPI.UploadMedia
        let isVideo: Bool
        var extras: [StoriesAPI.UploadMedia] = []
        if let video {
            primary = video
            isVideo = true
        } else {
            primary = images[0]
            isVideo = false
            extras = Array(images.dropFirst().prefix(4))
        }

        let payload = StoriesAPI.NewStory(
            media: primary,
            isVideo: isVideo,
            kind: kind,
            caption: caption.trimmingCharacters(in: .whitespaces).nilIfEmptyStory,
            animalId: anchorAnimalId,
            extraImages: extras,
            pollQuestion: pollIsValid ? pollQuestion.trimmingCharacters(in: .whitespaces) : nil,
            pollOptions: pollIsValid ? cleanPollOptions : nil,
            durationHours: durationHours
        )
        do {
            _ = try await StoriesAPI.postStory(payload)
            return true
        } catch {
            self.error = zjErrorMessage(error)
            return false
        }
    }

    var anchorAnimalId: Int?
}

/// Create-story flow: PhotosPicker (photo carousel or video) → caption /
/// kind / duration / optional poll → multipart upload.
struct StoryComposerView: View {
    var anchorAnimalId: Int? = nil
    let onPosted: () -> Void

    @StateObject private var model = StoryComposerViewModel()
    @Environment(\.dismiss) private var dismiss

    private let kinds: [(StoryKind, String, String)] = [
        (.update, "Новость", "pencil"),
        (.adoption, "Я отдал / нашёл дом", "heart"),
        (.memory, "Память", "moon"),
        (.help, "Нужна помощь", "exclamationmark.triangle"),
    ]

    var body: some View {
        NavigationStack {
            Form {
                mediaSection
                kindSection
                captionSection
                durationSection
                pollSection
                if let error = model.error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle("Новая история")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.posting {
                        ProgressView()
                    } else {
                        Button("Опубликовать") {
                            Task { if await model.submit() { onPosted() } }
                        }
                        .disabled(!model.hasMedia)
                    }
                }
            }
            .onAppear { model.anchorAnimalId = anchorAnimalId }
            .onChange(of: model.pickerItems) { _ in Task { await model.loadPicked() } }
        }
    }

    private var mediaSection: some View {
        Section("Медиа") {
            PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 5,
                         matching: .any(of: [.images, .videos])) {
                Label(model.hasMedia ? "Заменить медиа" : "Выбрать фото или видео",
                      systemImage: "photo.on.rectangle.angled")
            }

            if model.loadingMedia {
                HStack { ProgressView(); Text("Загрузка…").foregroundStyle(.secondary) }
            } else if model.video != nil {
                Label("Видео выбрано", systemImage: "film")
                    .foregroundStyle(.secondary)
            } else if !model.previews.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(model.previews.enumerated()), id: \.offset) { _, image in
                            Image(uiImage: image)
                                .resizable().scaledToFill()
                                .frame(width: 72, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
        }
    }

    private var kindSection: some View {
        Section("Тип истории") {
            Picker("Тип", selection: $model.kind) {
                ForEach(kinds, id: \.0) { kind, label, icon in
                    Label(label, systemImage: icon).tag(kind)
                }
            }
            .pickerStyle(.menu)
        }
    }

    private var captionSection: some View {
        Section("Подпись") {
            TextField("Добавьте подпись…", text: $model.caption, axis: .vertical)
                .lineLimit(1...4)
        }
    }

    private var durationSection: some View {
        Section("Длительность") {
            Picker("В лентах", selection: $model.durationHours) {
                Text("24 часа").tag(24)
                Text("48 часов").tag(48)
            }
            .pickerStyle(.segmented)
        }
    }

    private var pollSection: some View {
        Section("Опрос") {
            Toggle("Добавить опрос", isOn: $model.pollOpen.animation())
            if model.pollOpen {
                TextField("Вопрос", text: $model.pollQuestion)
                ForEach(model.pollOptions.indices, id: \.self) { i in
                    TextField("Вариант \(i + 1)", text: $model.pollOptions[i])
                }
                if model.pollOptions.count < 4 {
                    Button {
                        model.pollOptions.append("")
                    } label: {
                        Label("Добавить вариант", systemImage: "plus.circle")
                    }
                }
            }
        }
    }
}

// MARK: - Helpers

private extension String {
    var nilIfEmptyStory: String? { isEmpty ? nil : self }
}

/// PhotosPicker movie transferable — copies the picked clip to a temp
/// file we can read into `Data` for the multipart upload.
struct StoryMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let dst = FileManager.default.temporaryDirectory
                .appendingPathComponent("story-\(UUID().uuidString).mp4")
            try? FileManager.default.removeItem(at: dst)
            try FileManager.default.copyItem(at: received.file, to: dst)
            return StoryMovie(url: dst)
        }
    }
}
