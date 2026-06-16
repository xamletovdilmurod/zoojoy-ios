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

    @Published var posted = false
    @Published var error: String?
    @Published var loadingMedia = false

    /// The signed-in author, injected on appear so the optimistic temp
    /// story renders on the rail with the right avatar / "Вы" label.
    var author = StoryAuthor()

    var hasMedia: Bool { video != nil || !images.isEmpty }

    var cleanPollOptions: [String] {
        Array(pollOptions.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4))
    }
    var pollIsValid: Bool {
        pollOpen && pollQuestion.trimmingCharacters(in: .whitespaces).count >= 3 && cleanPollOptions.count >= 2
    }

    /// Loads whatever the picker returned. A single video → video story;
    /// one or more images → photo/carousel story.
    ///
    /// Both branches load the raw bytes via `loadTransferable(type:
    /// Data.self)` — the same path `PhotoLoader` and `ChannelComposer`
    /// use, which PhotosUI satisfies for *both* stills and movies. The
    /// image-vs-video decision is made from `supportedContentTypes`
    /// (does any conform to `.movie`), never by attempting a movie-only
    /// `FileRepresentation` transfer that silently fails on a photo.
    func loadPicked() async {
        loadingMedia = true
        defer { loadingMedia = false }
        let items = pickerItems
        video = nil
        images = []
        previews = []
        guard !items.isEmpty else { return }

        // Video case: the first selected item reports a movie content
        // type. PhotosPicker still hands its file's bytes back through
        // `Data.self`, so no custom Transferable is needed.
        if let first = items.first,
           first.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
            if let data = try? await first.loadTransferable(type: Data.self) {
                video = .init(data: data, filename: "story.mp4", mime: "video/mp4")
            }
            return
        }

        // Image case: load up to 5 frames.
        var loaded: [StoriesAPI.UploadMedia] = []
        for item in items.prefix(5) {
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

    /// Temporary id stamped on the optimistic story before the upload
    /// resolves. Negative so it never collides with a real server id and
    /// is trivial to splice back out on success / failure.
    private static let tempStoryId = -1

    /// Optimistic publish: build a temp story from the form, splice it into
    /// the feed cache + flip `posted` IMMEDIATELY so the UI dismisses with
    /// the story already on the rail, then fire the multipart upload in the
    /// background. On failure the temp row is pulled back out and the error
    /// surfaces. Returns true as soon as the optimistic state is applied —
    /// the large file upload no longer blocks the button.
    func submit() async -> Bool {
        guard hasMedia else { return false }
        error = nil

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

        let trimmedCaption = caption.trimmingCharacters(in: .whitespaces)
        let payload = StoriesAPI.NewStory(
            media: primary,
            isVideo: isVideo,
            kind: kind,
            caption: trimmedCaption.nilIfEmptyStory,
            animalId: anchorAnimalId,
            extraImages: extras,
            pollQuestion: pollIsValid ? pollQuestion.trimmingCharacters(in: .whitespaces) : nil,
            pollOptions: pollIsValid ? cleanPollOptions : nil,
            durationHours: durationHours
        )

        if var temp = Self.blankStory() {
            temp.id = Self.tempStoryId
            temp.author = author
            temp.kind = kind
            temp.caption = trimmedCaption
            temp.createdAt = Date()
            temp.expiresAt = Date().addingTimeInterval(TimeInterval(durationHours) * 3600)
            temp.secondsLeft = durationHours * 3600
            temp.seenByMe = false
            Self.insertIntoCache(temp)
        }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            posted = true
        }

        // Fire-and-forget so the upload outlives this view's dismissal.
        // The temp row is always swept out afterwards: on success it is
        // replaced by the server row the next feed refresh pulls in; on
        // failure it is simply removed.
        Task.detached {
            do {
                _ = try await StoriesAPI.postStory(payload)
            } catch {
                let message = zjErrorMessage(error)
                await MainActor.run { self.error = message }
            }
            await MainActor.run {
                StoriesAPI.removeFromCache(storyId: Self.tempStoryId)
            }
        }
        return true
    }

    /// A fully-defaulted `Story` to stamp the optimistic fields onto. `Story`
    /// declares only `init(from:)`, so it has no callable no-arg initializer;
    /// decoding an empty object through its tolerant decoder yields the same
    /// all-defaults instance without touching the model file.
    private static func blankStory() -> Story? {
        try? JSONDecoder().decode(Story.self, from: Data("{}".utf8))
    }

    /// Splice the optimistic temp story to the FRONT of the cached feed in
    /// the SAME wire shape the cache decoder reads (snake_case keys +
    /// ISO8601-with-fractional-seconds dates) — mirroring `StoriesAPI`'s
    /// own cache encoder so the round-trip stays lossless. No-op when the
    /// cache is cold; the next live fetch fills it anyway.
    private static func insertIntoCache(_ story: Story) {
        guard var rows = StoriesAPI.cachedStories() else { return }
        rows.removeAll { $0.id == story.id }
        rows.insert(story, at: 0)
        guard let data = try? cacheEncoder.encode(rows) else { return }
        ResponseCache.shared.store(data, for: StoriesAPI.feedCacheKey)
    }

    /// Matches `StoriesAPI.cacheEncoder` exactly: a plain encoder would emit
    /// camelCase keys + numeric dates, which the shared decoder collapses to
    /// .distantPast and corrupts the rail's recency sort.
    private static let cacheEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(iso.string(from: date))
        }
        return e
    }()

    var anchorAnimalId: Int?
}

/// Create-story flow: PhotosPicker (photo carousel or video) → caption /
/// kind / duration / optional poll → multipart upload.
struct StoryComposerView: View {
    var anchorAnimalId: Int? = nil
    let onPosted: () -> Void

    @StateObject private var model = StoryComposerViewModel()
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss

    private var currentAuthor: StoryAuthor {
        var a = StoryAuthor()
        if case let .signedIn(user) = auth.phase {
            a.id = user.id
            a.username = user.username ?? ""
            a.displayName = user.displayName ?? ""
            a.avatarUrl = user.avatarUrl
        }
        return a
    }

    private var kinds: [(StoryKind, String, String)] {
        [
            (.update, t("stories.composer.kind.update", "Новость"), "pencil"),
            (.adoption, t("stories.composer.kind.adoption", "Я отдал / нашёл дом"), "heart"),
            (.memory, t("stories.composer.kind.memory", "Память"), "moon"),
            (.help, t("stories.composer.kind.help", "Нужна помощь"), "exclamationmark.triangle"),
        ]
    }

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
            .navigationTitle(t("stories.composer.title", "Новая история"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("common.cancel", "Отмена")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("volunteer.publish", "Опубликовать")) {
                        Task { if await model.submit() { onPosted() } }
                    }
                    .disabled(!model.hasMedia || model.posted)
                }
            }
            .onAppear {
                model.anchorAnimalId = anchorAnimalId
                model.author = currentAuthor
            }
            .onChange(of: model.pickerItems) { _, _ in Task { await model.loadPicked() } }
        }
    }

    private var mediaSection: some View {
        Section(t("stories.composer.media", "Медиа")) {
            PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 5,
                         matching: .any(of: [.images, .videos])) {
                Label(model.hasMedia ? t("stories.composer.replaceMedia", "Заменить медиа") : t("stories.composer.pickMedia", "Выбрать фото или видео"),
                      systemImage: "photo.on.rectangle.angled")
            }

            if model.loadingMedia {
                HStack { ProgressView(); Text(t("stories.composer.loading", "Загрузка…")).foregroundStyle(.secondary) }
            } else if model.video != nil {
                Label(t("stories.composer.videoSelected", "Видео выбрано"), systemImage: "film")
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
        Section(t("stories.composer.kindSection", "Тип истории")) {
            Picker(t("stories.composer.kindLabel", "Тип"), selection: $model.kind) {
                ForEach(kinds, id: \.0) { kind, label, icon in
                    Label(label, systemImage: icon).tag(kind)
                }
            }
            .pickerStyle(.menu)
        }
    }

    private var captionSection: some View {
        Section(t("stories.composer.captionSection", "Подпись")) {
            TextField(t("stories.composer.captionPlaceholder", "Добавьте подпись…"), text: $model.caption, axis: .vertical)
                .lineLimit(1...4)
        }
    }

    private var durationSection: some View {
        Section(t("stories.composer.durationSection", "Длительность")) {
            Picker(t("stories.composer.durationLabel", "В лентах"), selection: $model.durationHours) {
                Text(t("stories.composer.duration24", "24 часа")).tag(24)
                Text(t("stories.composer.duration48", "48 часов")).tag(48)
            }
            .pickerStyle(.segmented)
        }
    }

    private var pollSection: some View {
        Section(t("stories.composer.pollSection", "Опрос")) {
            Toggle(t("stories.composer.pollToggle", "Добавить опрос"), isOn: $model.pollOpen.animation())
            if model.pollOpen {
                TextField(t("stories.composer.pollQuestion", "Вопрос"), text: $model.pollQuestion)
                ForEach(model.pollOptions.indices, id: \.self) { i in
                    TextField("\(t("stories.composer.pollOption", "Вариант")) \(i + 1)", text: $model.pollOptions[i])
                }
                if model.pollOptions.count < 4 {
                    Button {
                        model.pollOptions.append("")
                    } label: {
                        Label(t("stories.composer.pollAddOption", "Добавить вариант"), systemImage: "plus.circle")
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
