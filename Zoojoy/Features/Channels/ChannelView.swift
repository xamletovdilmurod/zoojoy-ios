import SwiftUI

@MainActor
final class ChannelViewModel: ObservableObject {
    let slug: String

    @Published var channel: Channel?
    @Published var posts: [ChannelPost] = []
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?

    private var socket: ChannelSocket?
    private var socketTask: Task<Void, Never>?

    init(slug: String) { self.slug = slug }

    /// Posts come back newest-first (-created_at); the design reads
    /// top→bottom oldest→newest, so we reverse for display.
    var orderedPosts: [ChannelPost] { posts.reversed() }

    func load() async {
        loading = true
        error = nil
        if channel == nil,
           let cached: Channel = ResponseCache.shared.object(for: ChannelsAPI.channelCacheKey(slug)) {
            channel = cached
        }
        if posts.isEmpty,
           let cached: [ChannelPost] = ResponseCache.shared.list(for: ChannelsAPI.postsCacheKey(slug)) {
            posts = cached
        }
        async let channelTask = ChannelsAPI.fetchChannel(slug: slug)
        async let postsTask = ChannelsAPI.fetchChannelPosts(slug: slug)
        let ch = try? await channelTask
        let ps = try? await postsTask
        if let ch { channel = ch }
        if let ps { posts = ps }
        if channel == nil { error = t("channels.loadFailed", "Не удалось загрузить канал.") }
        loading = false
    }

    func refreshPosts() async {
        if let ps = try? await ChannelsAPI.fetchChannelPosts(slug: slug) { posts = ps }
        if let ch = try? await ChannelsAPI.fetchChannel(slug: slug) { channel = ch }
    }

    /// Real-time: join the channel's broadcast group so new/edited/deleted
    /// posts land instantly (mirrors the chat socket). Connect once the
    /// screen appears; the poll below stays a fallback for a dropped socket.
    func connectSocket() {
        guard socket == nil else { return }
        let s = ChannelSocket(slug: slug)
        socket = s
        s.connect()
        socketTask = Task { [weak self] in
            for await event in s.events {
                guard let self else { break }
                switch event {
                case let .new(post):     self.applyIncoming(post)
                case let .updated(post): self.applyIncoming(post)
                case let .deleted(id):   self.applyDeleted(id)
                }
            }
        }
    }

    func disconnectSocket() {
        socketTask?.cancel(); socketTask = nil
        socket?.disconnect(); socket = nil
    }

    /// Insert a freshly-broadcast post or merge an update onto an existing
    /// row. `posts` is stored newest-first (`-created_at`), so a brand-new
    /// post goes to index 0.
    private func applyIncoming(_ post: ChannelPost) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            if let idx = posts.firstIndex(where: { $0.id == post.id }) {
                posts[idx] = post
            } else {
                posts.insert(post, at: 0)
            }
        }
    }

    private func applyDeleted(_ id: Int) {
        guard posts.contains(where: { $0.id == id }) else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            posts.removeAll { $0.id == id }
        }
    }

    /// Background polling fallback. With the broadcast socket primary this
    /// only needs to catch a dropped connection, so it runs slowly (15s).
    private var pollTask: Task<Void, Never>?

    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if Task.isCancelled { break }
                guard let self else { break }
                if let ps = try? await ChannelsAPI.fetchChannelPosts(slug: self.slug) {
                    self.posts = ps
                }
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func toggleSubscribe() async {
        guard let snapshot = channel else { return }
        let willSubscribe = !snapshot.isSubscribed
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            channel?.isSubscribed = willSubscribe
            channel?.subscribersCount = max(0, snapshot.subscribersCount + (willSubscribe ? 1 : -1))
        }
        do {
            let r = try await ChannelsAPI.toggleSubscribe(slug: slug)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                channel?.isSubscribed = r.isSubscribed
                channel?.subscribersCount = r.subscribersCount
            }
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { channel = snapshot }
            actionError = zjErrorMessage(error)
        }
    }

    func submitPost(text: String, media: [ChannelUploadFile], poll: ChannelPollPayload?) async -> Bool {
        do {
            let saved = try await ChannelsAPI.createChannelPost(slug: slug, text: text, media: media, poll: poll)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                posts.insert(saved, at: 0)
            }
            await refreshPosts()
            return true
        } catch {
            actionError = zjErrorMessage(error)
            return false
        }
    }

    func editPost(id: Int, text: String) async -> Bool {
        do {
            let saved = try await ChannelsAPI.editChannelPost(slug: slug, postId: id, text: text)
            if let idx = posts.firstIndex(where: { $0.id == id }) { posts[idx] = saved }
            return true
        } catch {
            actionError = zjErrorMessage(error)
            return false
        }
    }

    func deletePost(id: Int) async {
        guard posts.contains(where: { $0.id == id }) else { return }
        let snapshot = posts
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            posts.removeAll { $0.id == id }
        }
        do {
            try await ChannelsAPI.deleteChannelPost(slug: slug, postId: id)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { posts = snapshot }
            actionError = zjErrorMessage(error)
        }
    }

    func vote(postId: Int, options: [Int]) async {
        guard let idx = posts.firstIndex(where: { $0.id == postId }),
              posts[idx].poll != nil else { return }
        let snapshot = posts[idx]
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            if var poll = posts[idx].poll {
                poll.myVotes = options
                poll.totalVotes += 1
                for i in poll.options.indices where options.contains(poll.options[i].index) {
                    poll.options[i].count += 1
                }
                posts[idx].poll = poll
            }
        }
        do {
            let saved = try await ChannelsAPI.voteChannelPoll(slug: slug, postId: postId, options: options)
            if let i = posts.firstIndex(where: { $0.id == postId }) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { posts[i] = saved }
            }
        } catch {
            if let i = posts.firstIndex(where: { $0.id == postId }) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { posts[i] = snapshot }
            }
            actionError = zjErrorMessage(error)
        }
    }
}

/// Channel feed — posts, subscribe banner, and an owner-only composer.
/// Public entry point for a single channel, addressed by slug.
struct ChannelView: View {
    let slug: String

    @EnvironmentObject private var auth: AuthStore
    @StateObject private var model: ChannelViewModel
    @State private var editingPost: ChannelPost?
    @State private var editText = ""
    @State private var pendingDelete: ChannelPost?
    @State private var lightboxImage: ChannelLightboxItem?

    init(slug: String) {
        self.slug = slug
        _model = StateObject(wrappedValue: ChannelViewModel(slug: slug))
    }

    private var isSignedIn: Bool {
        if case .signedIn = auth.phase { return true }
        return false
    }

    private var authorName: String {
        if case let .signedIn(user) = auth.phase { return user.name }
        return model.channel?.title ?? t("channels.fallbackTitle", "Канал")
    }

    var body: some View {
        Group {
            if let channel = model.channel {
                feed(channel: channel)
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                // Initial + loading state. This MUST always render content: an
                // empty conditional body never "appears", which suppressed the
                // `.task` below from ever firing — so the feed sat permanently
                // blank and never even requested the channel. The skeleton
                // gives the view content so `.task` runs and loads the feed.
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(0..<3, id: \.self) { _ in ChannelPostSkeleton() }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .shimmering()
                }
            }
        }
        .navigationTitle(model.channel?.title ?? t("channels.fallbackTitle", "Канал"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if let channel = model.channel {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        ChannelInfoView(slug: slug)
                    } label: {
                        ChannelAvatar(channel: channel, size: 30)
                    }
                }
            }
        }
        .task {
            if model.channel == nil { await model.load() }
            model.connectSocket()
            model.startPolling()
        }
        .onDisappear {
            model.stopPolling()
            model.disconnectSocket()
        }
        .fullScreenCover(item: $lightboxImage) { item in
            ChannelImageLightbox(url: item.url) { lightboxImage = nil }
        }
        .sheet(item: $editingPost) { post in
            EditPostSheet(initialText: post.text) { newText in
                Task {
                    if await model.editPost(id: post.id, text: newText) { editingPost = nil }
                }
            } onCancel: { editingPost = nil }
        }
        .alert(t("channels.deletePost.title", "Удалить пост?"), isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button(t("common.cancel", "Отмена"), role: .cancel) { pendingDelete = nil }
            Button(t("common.delete", "Удалить"), role: .destructive) {
                if let post = pendingDelete { Task { await model.deletePost(id: post.id) } }
                pendingDelete = nil
            }
        } message: {
            Text(t("channels.deletePost.message", "Действие нельзя отменить."))
        }
        .alert(t("publicProfile.failedTitle", "Не удалось"), isPresented: Binding(
            get: { model.actionError != nil },
            set: { if !$0 { model.actionError = nil } }
        )) {
            Button(t("common.ok", "ОК"), role: .cancel) { model.actionError = nil }
        } message: {
            Text(model.actionError ?? "")
        }
    }

    @ViewBuilder
    private func feed(channel: Channel) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 12) {
                    if model.orderedPosts.isEmpty && model.loading {
                        ForEach(0..<3, id: \.self) { _ in ChannelPostSkeleton() }
                            .shimmering()
                    } else if model.orderedPosts.isEmpty {
                        ContentUnavailableView(t("channels.empty", "Пока нет постов"),
                                               systemImage: "doc.text",
                                               description: nil)
                            .padding(.top, 60)
                    } else {
                        ForEach(model.orderedPosts) { post in
                            ChannelPostCard(post: post,
                                            canManage: channel.canPost,
                                            onVote: { opts in Task { await model.vote(postId: post.id, options: opts) } },
                                            onEdit: { editingPost = post },
                                            onDelete: { pendingDelete = post },
                                            onImageTap: { url in lightboxImage = ChannelLightboxItem(url: url) })
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await model.refreshPosts() }

            Divider()

            if channel.canPost {
                ChannelComposer(authorName: authorName) { text, media, poll in
                    await model.submitPost(text: text, media: media, poll: poll)
                }
            } else {
                subscribeBar(channel: channel)
            }
        }
    }

    @ViewBuilder
    private func subscribeBar(channel: Channel) -> some View {
        Group {
            if isSignedIn {
                Button {
                    Task { await model.toggleSubscribe() }
                } label: {
                    Text(channel.isSubscribed ? t("channels.openNotifications", "Открыть уведомления") : t("channels.subscribe", "ПОДПИСАТЬСЯ"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(channel.isSubscribed ? Color(.systemGray) : Color(red: 0.13, green: 0.62, blue: 0.85))
            } else {
                NavigationLink {
                    LoginView()
                } label: {
                    Text(t("channels.loginToSubscribe", "Войти, чтобы подписаться"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.13, green: 0.62, blue: 0.85))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// A single post bubble: optional image, media badges, poll, text, and a
/// view-count / timestamp footer. Owners get an edit/delete context menu.
struct ChannelPostCard: View {
    let post: ChannelPost
    let canManage: Bool
    var onVote: ([Int]) -> Void = { _ in }
    var onEdit: () -> Void = {}
    var onDelete: () -> Void = {}
    var onImageTap: (URL) -> Void = { _ in }

    @State private var browser = InAppBrowser()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let url = post.imageURL {
                Button { onImageTap(url) } label: {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color(.tertiarySystemBackground)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 280)
                    .clipped()
                    .contentShape(Rectangle())
                }
                .pressable()
            }

            VStack(alignment: .leading, spacing: 8) {
                mediaBadges

                if let poll = post.poll {
                    ChannelPollView(poll: poll, onVote: onVote)
                }

                if !post.text.isEmpty {
                    LinkifiedText(text: post.text, tint: .pink, baseColor: .primary) { browser.open($0) }
                        .font(.body)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 4) {
                    Spacer()
                    Image(systemName: "eye")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(post.viewsCount)  ·  \(footerDate)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contextMenu {
            if canManage {
                Button { onEdit() } label: { Label(t("common.edit", "Редактировать"), systemImage: "pencil") }
                Button(role: .destructive) { onDelete() } label: { Label(t("common.delete", "Удалить"), systemImage: "trash") }
            }
        }
        .inAppBrowser(browser)
    }

    @ViewBuilder
    private var mediaBadges: some View {
        HStack(spacing: 8) {
            if post.videoURL != nil { mediaBadge("video.fill", t("attachment.video", "Видео")) }
            if post.circleVideoURL != nil { mediaBadge("circle.circle.fill", t("channels.badge.circle", "Кружок")) }
            if post.audioURL != nil { mediaBadge("waveform", t("channels.badge.voice", "Голосовое")) }
        }
    }

    private func mediaBadge(_ symbol: String, _ label: String) -> some View {
        Label(label, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(.tertiarySystemBackground), in: Capsule())
    }

    private var footerDate: String {
        guard let date = post.createdAt else { return "" }
        if Calendar.current.isDateInToday(date) {
            let f = DateFormatter()
            f.dateFormat = "HH:mm"
            return f.string(from: date)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM"
        return f.string(from: date)
    }
}

/// Inline poll renderer: shows options with vote bars once the viewer has
/// voted (or for anonymous results), tappable to cast a vote otherwise.
struct ChannelPollView: View {
    let poll: ChannelPoll
    var onVote: ([Int]) -> Void

    private var showResults: Bool { poll.hasVoted }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: poll.isQuiz ? "checkmark.circle" : "chart.bar")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(poll.question)
                    .font(.subheadline.weight(.semibold))
            }

            ForEach(poll.options) { option in
                Button {
                    if !poll.hasVoted { onVote([option.index]) }
                } label: {
                    optionRow(option)
                }
                .buttonStyle(.plain)
                .disabled(poll.hasVoted)
            }

            Text("\(poll.totalVotes) " + pluralRu(poll.totalVotes,
                                                  t("channels.votes.one", "голос"),
                                                  t("channels.votes.few", "голоса"),
                                                  t("channels.votes.many", "голосов")))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func optionRow(_ option: ChannelPoll.Option) -> some View {
        let isMine = poll.myVotes.contains(option.index)
        HStack {
            if isMine {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
            }
            Text(option.label).font(.subheadline)
            Spacer()
            if showResults {
                Text(percentLabel(option.count))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
    }

    private func percentLabel(_ count: Int) -> String {
        guard poll.totalVotes > 0 else { return "0%" }
        return "\(Int(round(Double(count) / Double(poll.totalVotes) * 100)))%"
    }
}

/// Bottom sheet for editing a post's text (media stays as-is).
struct EditPostSheet: View {
    @State private var text: String
    var onSave: (String) -> Void
    var onCancel: () -> Void

    init(initialText: String, onSave: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        _text = State(initialValue: initialText)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(t("channels.editPost.section", "Текст поста")) {
                    TextField(t("channels.editPost.placeholder", "Текст"), text: $text, axis: .vertical)
                        .lineLimit(4...12)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle(t("channels.editPost.title", "Редактировать пост"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("common.cancel", "Отмена"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("common.save", "Сохранить")) { onSave(text) }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Identifiable wrapper so a tapped post image can drive a
/// `.fullScreenCover(item:)` without a global `URL: Identifiable` extension.
struct ChannelLightboxItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Full-screen, pinch-to-zoom viewer for a tapped post image. Mirrors the
/// RN `ImageLightbox` the channel feed opens on image tap.
struct ChannelImageLightbox: View {
    let url: URL
    var onClose: () -> Void

    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                ProgressView().tint(.white)
            }
            .scaleEffect(scale * pinch)
            .gesture(
                MagnificationGesture()
                    .updating($pinch) { value, state, _ in state = value }
                    .onEnded { value in
                        scale = min(max(scale * value, 1), 4)
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring) { scale = scale > 1 ? 1 : 2.5 }
            }

            VStack {
                HStack {
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding()
                }
                Spacer()
            }
        }
        .statusBarHidden()
    }
}

/// Loading placeholder for one post bubble: square image block → two text
/// lines → a trailing view-count/time bar, mirroring `ChannelPostCard`.
struct ChannelPostSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(Color(.systemGray5))
                .frame(maxWidth: .infinity)
                .frame(height: 220)
            VStack(alignment: .leading, spacing: 8) {
                SkeletonBar(height: 14)
                SkeletonBar(width: 200, height: 14)
                SkeletonBar(width: 96, height: 11)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(12)
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
