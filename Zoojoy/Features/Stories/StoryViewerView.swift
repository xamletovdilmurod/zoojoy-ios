import SwiftUI

/// Drives advance / rewind / progress / seen-marking for the
/// full-screen viewer across a list of bundles.
@MainActor
final class StoryViewerViewModel: ObservableObject {
    @Published var bundleIndex: Int
    @Published var storyIndex = 0
    /// 0…1 fill of the live progress bar.
    @Published var progress: Double = 0
    @Published var paused = false
    /// True once the current frame's media has loaded and is on screen.
    /// Gates the photo timer so the bar never runs over a blank frame.
    @Published var mediaReady = false
    /// Mutable copy of the bundles so poll votes / reactions re-render.
    @Published var bundles: [StoryBundle]

    /// Telegram-style peek: skip the /seen/ POST so the author never
    /// learns this user looked.
    let peekMode: Bool

    private var seenIds = Set<Int>()
    private var ticker: Timer?
    /// Monotonic token guarding the per-frame load-timeout fallback so a
    /// stale grace-period Task from a previous frame can't fire on this one.
    private var loadGuard = 0
    private let photoDuration: Double = 7
    /// Effective on-screen seconds for the current story. Photos: fixed.
    /// Videos: real clip length once known (capped), fallback meanwhile.
    var effectiveDuration: Double = 7

    var onFinished: (() -> Void)?

    init(bundles: [StoryBundle], initialBundleIndex: Int, peekMode: Bool) {
        self.bundles = bundles
        self.bundleIndex = min(max(0, initialBundleIndex), max(0, bundles.count - 1))
        self.peekMode = peekMode
    }

    var bundle: StoryBundle? { bundles.indices.contains(bundleIndex) ? bundles[bundleIndex] : nil }
    var story: Story? {
        guard let b = bundle, b.stories.indices.contains(storyIndex) else { return nil }
        return b.stories[storyIndex]
    }

    // MARK: Navigation

    func startStory() {
        progress = 0
        mediaReady = false
        guard let story else { onFinished?(); return }
        effectiveDuration = story.isVideo ? effectiveDuration : photoDuration
        markSeen(story)
        // The timer is intentionally NOT started here — it begins only once
        // the media has actually loaded (mediaDidBecomeReady), so the bar
        // never runs over a still-downloading frame.
        //
        // Safety net for photos: if AsyncImage never reaches .success or
        // .failure (a connection that hangs without erroring), don't sit on
        // the spinner forever — begin after a grace period. The token makes
        // sure a stale fallback can't fire on a later frame.
        if !story.isVideo {
            loadGuard &+= 1
            let token = loadGuard
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if token == self.loadGuard, !self.mediaReady { self.mediaDidBecomeReady() }
            }
        }
    }

    /// Called when the current frame's media has loaded and is on screen.
    /// Starts the photo timer (videos drive their own progress from the
    /// player). Idempotent — only the first call per story takes effect.
    func mediaDidBecomeReady() {
        guard !mediaReady else { return }
        mediaReady = true
        if let story, !story.isVideo, !paused { startTimer() }
    }

    func advance() {
        stopTimer()
        guard let b = bundle else { onFinished?(); return }
        if storyIndex < b.stories.count - 1 {
            storyIndex += 1
            startStory()
        } else if bundleIndex < bundles.count - 1 {
            bundleIndex += 1
            storyIndex = 0
            startStory()
        } else {
            onFinished?()
        }
    }

    func rewind() {
        stopTimer()
        if storyIndex > 0 {
            storyIndex -= 1
            startStory()
        } else if bundleIndex > 0 {
            bundleIndex -= 1
            storyIndex = max(0, (bundles[bundleIndex].stories.count) - 1)
            startStory()
        } else {
            // Already at the very first story — just restart it.
            startStory()
        }
    }

    // MARK: Hold-to-pause

    func setPaused(_ value: Bool) {
        paused = value
        if value { stopTimer() }
        else if let story, !story.isVideo, mediaReady { startTimer() }
    }

    // MARK: Photo timer (videos drive progress via the player)

    private func startTimer() {
        stopTimer()
        guard effectiveDuration > 0 else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.paused else { return }
                self.progress = min(1, self.progress + 0.05 / self.effectiveDuration)
                if self.progress >= 1 { self.advance() }
            }
        }
    }

    private func stopTimer() {
        ticker?.invalidate()
        ticker = nil
    }

    func videoDurationKnown(_ seconds: Double) {
        guard seconds > 0 else { return }
        effectiveDuration = min(seconds, 60)
    }

    /// Drives the bar from the actual playback head for video stories.
    func videoProgress(current: Double, duration: Double) {
        guard duration > 0 else { return }
        // First real callback means the video is playing/visible — clear
        // the loading spinner.
        if !mediaReady { mediaReady = true }
        let v = min(1, current / duration)
        progress = v
        if v >= 0.995 { advance() }
    }

    // MARK: Seen / actions

    private func markSeen(_ story: Story) {
        guard !peekMode, !seenIds.contains(story.id) else { return }
        seenIds.insert(story.id)
        Task { await StoriesAPI.markSeen(storyId: story.id) }
    }

    /// Optimistically replace the current story in the bundle after a
    /// poll vote / reaction so the UI re-renders with fresh counts.
    func replaceCurrent(with updated: Story) {
        guard bundles.indices.contains(bundleIndex),
              bundles[bundleIndex].stories.indices.contains(storyIndex) else { return }
        bundles[bundleIndex].stories[storyIndex] = updated
    }

    func removeCurrentAfterDelete() {
        guard bundles.indices.contains(bundleIndex),
              bundles[bundleIndex].stories.indices.contains(storyIndex) else { onFinished?(); return }
        bundles[bundleIndex].stories.remove(at: storyIndex)
        if bundles[bundleIndex].stories.isEmpty {
            onFinished?()
        } else if storyIndex >= bundles[bundleIndex].stories.count {
            storyIndex = bundles[bundleIndex].stories.count - 1
            startStory()
        } else {
            startStory()
        }
    }

    /// Re-insert a story removed by an optimistic delete that the server
    /// rejected, restoring the original viewer position.
    func reinsertStory(_ story: Story, bundleIndex: Int, storyIndex: Int) {
        guard bundles.indices.contains(bundleIndex) else { return }
        let clamped = min(max(0, storyIndex), bundles[bundleIndex].stories.count)
        bundles[bundleIndex].stories.insert(story, at: clamped)
        self.bundleIndex = bundleIndex
        self.storyIndex = clamped
        startStory()
    }

    func teardown() { stopTimer() }
}

/// Full-screen tap-through story viewer, Instagram/Telegram-style.
///
/// Public entry view. Pass pre-built `bundles` from the rail, or open
/// it for a specific username via `StoryViewerView.forUsername(_:)` /
/// `StoryViewerByUsername`.
struct StoryViewerView: View {
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var model: StoryViewerViewModel
    private let onClose: () -> Void

    @State private var showViewers = false
    @State private var showDeleteConfirm = false
    @State private var profileUser: StoryProfileTarget?
    @State private var actionError: String?

    init(bundles: [StoryBundle], initialBundleIndex: Int, peekMode: Bool = false, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: StoryViewerViewModel(
            bundles: bundles, initialBundleIndex: initialBundleIndex, peekMode: peekMode))
        self.onClose = onClose
    }

    private var myId: Int? {
        if case let .signedIn(user) = auth.phase { return user.id }
        return nil
    }
    private var isMyStory: Bool {
        guard let myId, let author = model.bundle?.author else { return false }
        return myId == author.id
    }

    /// Pause playback and open the author's public profile. No-op for the
    /// current user's own story (their profile lives in the Profile tab).
    private func openAuthor(_ author: StoryAuthor) {
        guard !author.username.isEmpty, author.id != myId else { return }
        model.setPaused(true)
        profileUser = StoryProfileTarget(username: author.username)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let story = model.story, let bundle = model.bundle {
                StoryMedia(story: story, paused: model.paused,
                           onDurationKnown: { model.videoDurationKnown($0) },
                           onProgress: { model.videoProgress(current: $0, duration: $1) },
                           onLoaded: { model.mediaDidBecomeReady() })
                    .id(story.id)
                    .ignoresSafeArea()

                if !model.mediaReady {
                    ProgressView().tint(.white).scaleEffect(1.2)
                }

                tapZones
                chrome(story: story, bundle: bundle)
            } else {
                Color.black.ignoresSafeArea()
            }
        }
        .statusBarHidden(true)
        // iOS 26 fullScreenCover-over-TabView regression: the presenting
        // (Home) view bleeds THROUGH the cover, compositing its text over the
        // story chrome — which read as "doubled" text. An opaque presentation
        // backing occludes the presenter and stops the bleed-through.
        .presentationBackground(.black)
        .onAppear { model.onFinished = onClose; model.startStory() }
        .onDisappear { model.teardown() }
        .sheet(isPresented: $showViewers, onDismiss: { model.setPaused(false) }) {
            if let story = model.story {
                StoryViewersSheet(storyId: story.id)
            }
        }
        .sheet(item: $profileUser, onDismiss: { model.setPaused(false) }) { target in
            NavigationStack {
                UserProfileView(username: target.username)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(t("common.close", "Закрыть")) { profileUser = nil }
                        }
                    }
            }
            .environment(\.router, nil)
        }
        .confirmationDialog(t("stories.viewer.deleteTitle", "Удалить историю?"), isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button(t("common.delete", "Удалить"), role: .destructive) { Task { await deleteCurrent() } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(t("stories.viewer.deleteBody", "Это действие нельзя отменить. Истории всё равно автоматически удаляются через 24 часа."))
        }
        .alert(t("publicProfile.failedTitle", "Не удалось"), isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
    }

    // MARK: Tap zones

    private var tapZones: some View {
        GeometryReader { geo in
            let third = geo.size.width / 3
            HStack(spacing: 0) {
                StoryTapZone(width: third, onTap: { model.rewind() },
                             onHoldChange: { model.setPaused($0) })
                StoryTapZone(width: third, onTap: nil,
                             onHoldChange: { model.setPaused($0) })
                StoryTapZone(width: third, onTap: { model.advance() },
                             onHoldChange: { model.setPaused($0) })
            }
        }
        .ignoresSafeArea()
    }

    // MARK: Chrome (progress bars, header, footer)

    private func chrome(story: Story, bundle: StoryBundle) -> some View {
        VStack(spacing: 0) {
            progressBars(bundle: bundle)
                .padding(.horizontal, 12)
                .padding(.top, 8)

            if model.peekMode { peekPill.padding(.top, 8) }

            header(story: story, bundle: bundle)
                .padding(.horizontal, 14)
                .padding(.top, 12)

            Spacer()

            footer(story: story)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
    }

    private func progressBars(bundle: StoryBundle) -> some View {
        HStack(spacing: 4) {
            ForEach(bundle.stories.indices, id: \.self) { i in
                StorySegmentBar(
                    fill: i < model.storyIndex ? 1
                        : i == model.storyIndex ? model.progress
                        : 0
                )
            }
        }
    }

    private var peekPill: some View {
        HStack(spacing: 5) {
            Image(systemName: "eye.slash").font(.system(size: 11))
            Text(t("stories.viewer.preview", "предпросмотр")).font(.system(size: 11, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Capsule().fill(.black.opacity(0.55)))
        .overlay(Capsule().stroke(.white.opacity(0.18)))
    }

    private func header(story: Story, bundle: StoryBundle) -> some View {
        HStack(spacing: 10) {
            Button {
                openAuthor(bundle.author)
            } label: {
                StoryAvatar(url: bundle.author.avatarURL, initial: bundle.author.initial, size: 34)
                    .overlay(Circle().stroke(.white.opacity(0.4), lineWidth: 1.5))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Button {
                    openAuthor(bundle.author)
                } label: {
                    Text(bundle.author.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                if isMyStory {
                    Button {
                        model.setPaused(true)
                        showViewers = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "eye").font(.system(size: 11))
                            Text("\(storyRelTime(story.createdAt)) · \(storyViewsLabel(story.viewsCount))")
                                .font(.system(size: 11, weight: .bold))
                                .lineLimit(1)
                                .fixedSize()
                            Image(systemName: "chevron.right").font(.system(size: 11))
                        }
                        .foregroundStyle(.white.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("\(storyRelTime(story.createdAt)) · \(storyViewsLabel(story.viewsCount))")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            Spacer()
            if isMyStory {
                roundButton("trash") { showDeleteConfirm = true }
            }
            roundButton("xmark") { model.teardown(); onClose() }
        }
    }

    private func footer(story: Story) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !story.caption.isEmpty {
                Text(story.caption)
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.6), radius: 4)
                    .padding(.bottom, 2)
            }
            if let poll = story.poll {
                StoryPollCard(poll: poll, isMyStory: isMyStory) { idx in
                    Task { await vote(optionIndex: idx) }
                }
            }
            if isMyStory {
                Button {
                    model.setPaused(true)
                    showViewers = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "person.2.fill")
                        Text("\(t("stories.viewer.whoViewed", "Кто посмотрел")) · \(story.viewsCount)")
                            .font(.system(size: 13, weight: .bold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(.white.opacity(0.18)))
                    .overlay(Capsule().stroke(.white.opacity(0.35)))
                }
                .buttonStyle(.plain)
            } else {
                StoryReactRow(story: story) { emoji in Task { await react(emoji: emoji) } }
            }
        }
        .padding(.top, 80)
    }

    private func roundButton(_ systemName: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(.black.opacity(0.45)))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }

    // MARK: Actions

    private func vote(optionIndex: Int) async {
        guard let story = model.story, var poll = story.poll,
              poll.options.indices.contains(optionIndex),
              poll.myVote != optionIndex else { return }
        let snapshot = story
        let previous = poll.myVote
        if poll.options.indices.contains(previous) {
            poll.options[previous].count = max(0, poll.options[previous].count - 1)
        } else {
            poll.totalVotes += 1
        }
        poll.options[optionIndex].count += 1
        poll.myVote = optionIndex
        var optimistic = story
        optimistic.poll = poll
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            model.replaceCurrent(with: optimistic)
        }
        do {
            let updated = try await StoriesAPI.voteOnPoll(storyId: story.id, optionIndex: optionIndex)
            model.replaceCurrent(with: updated)
            // Mirror RN's mergeStoryIntoCaches so the rail's cache-backed
            // read shows the fresh counts without a refetch.
            StoriesAPI.mergeIntoCache(updated)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                model.replaceCurrent(with: snapshot)
            }
            actionError = zjErrorMessage(error)
        }
    }

    private func react(emoji: String) async {
        guard let story = model.story else { return }
        let snapshot = story
        var optimistic = story
        if let i = optimistic.reactions.firstIndex(where: { $0.emoji == emoji }) {
            if !optimistic.reactions[i].mine {
                optimistic.reactions[i].count += 1
                optimistic.reactions[i].mine = true
            }
        } else {
            optimistic.reactions.append(StoryReaction(emoji: emoji, count: 1, mine: true))
        }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            model.replaceCurrent(with: optimistic)
        }
        do {
            let updated = try await StoriesAPI.react(storyId: story.id, emoji: emoji)
            model.replaceCurrent(with: updated)
            StoriesAPI.mergeIntoCache(updated)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                model.replaceCurrent(with: snapshot)
            }
            actionError = zjErrorMessage(error)
        }
    }

    private func deleteCurrent() async {
        guard let story = model.story else { return }
        let snapshot = story
        let bundleIndex = model.bundleIndex
        let storyIndex = model.storyIndex
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            model.removeCurrentAfterDelete()
        }
        do {
            try await StoriesAPI.delete(storyId: story.id)
            StoriesAPI.removeFromCache(storyId: story.id)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                model.reinsertStory(snapshot, bundleIndex: bundleIndex, storyIndex: storyIndex)
            }
            actionError = zjErrorMessage(error)
        }
    }
}

// MARK: - username entry point

/// Deep-link / public-profile entry — `StoryViewerView(username:)`.
/// Loads the feed, filters to one author's bundle, and opens the
/// full-screen viewer. Shows a loading screen first and bounces back
/// via `onClose` when that user has no active stories.
struct StoryViewerByUsername: View {
    let username: String
    let onClose: () -> Void

    @State private var bundles: [StoryBundle]?
    @State private var error: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let bundles {
                if bundles.isEmpty {
                    Color.clear.onAppear { onClose() }
                } else {
                    StoryViewerView(bundles: bundles, initialBundleIndex: 0, onClose: onClose)
                }
            } else if let error {
                VStack(spacing: 12) {
                    Text(error).foregroundStyle(.white)
                    Button(t("common.close", "Закрыть")) { onClose() }.tint(.white)
                }
            } else {
                StoryViewerLoadingSkeleton()
            }
        }
        .statusBarHidden(true)
        .task { await load() }
    }

    private func load() async {
        // Cache-then-fresh: open instantly off the persisted feed if it's
        // already there (mirrors the RN route reading the shared
        // react-query ["stories"] cache), then refresh from the network.
        if bundles == nil, let cached = StoriesAPI.cachedStories() {
            let filtered = StoriesAPI.bundle(cached).filter { $0.author.username == username }
            if !filtered.isEmpty { bundles = filtered }
        }
        do {
            let stories = try await StoriesAPI.listStories()
            bundles = StoriesAPI.bundle(stories).filter { $0.author.username == username }
        } catch {
            if bundles == nil { self.error = zjErrorMessage(error) }
        }
    }
}

extension StoryViewerView {
    /// Convenience public entry mirroring the RN `/stories/u/<username>`
    /// route. Returns the loading-wrapped `StoryViewerByUsername`.
    static func forUsername(_ username: String, onClose: @escaping () -> Void) -> some View {
        StoryViewerByUsername(username: username, onClose: onClose)
    }
}

/// Cold-load placeholder for the full-screen viewer — mirrors the RN
/// route skeleton: shimmering progress bars + author row over the black
/// canvas while the media fills in.
private struct StoryViewerLoadingSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    Capsule().fill(Color.white.opacity(0.22)).frame(height: 3)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            HStack(spacing: 10) {
                Circle().fill(Color.white.opacity(0.18)).frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.18)).frame(width: 130, height: 13)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.18)).frame(width: 72, height: 10)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            Spacer()
        }
        .padding(.top, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shimmering()
        .accessibilityHidden(true)
    }
}

/// Identifiable wrapper so a tapped story author can drive a single
/// `.sheet(item:)` presenting their public profile.
private struct StoryProfileTarget: Identifiable {
    let username: String
    var id: String { username }
}

extension StoryReaction {
    /// Builds a reaction bucket for an optimistic local insert. The model's
    /// custom `init(from:)` suppresses the synthesized memberwise init.
    fileprivate init(emoji: String, count: Int, mine: Bool) {
        self.emoji = emoji
        self.count = count
        self.mine = mine
    }
}
