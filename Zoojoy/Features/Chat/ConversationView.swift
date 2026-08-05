import SwiftUI
import UIKit
import PhotosUI
import Photos
import AVFoundation
import UniformTypeIdentifiers

/// One chat thread. Public entry: `ConversationView(conversationId:)` (the
/// chat list passes a `seed` Conversation so the header paints instantly).
///
/// Layout (Telegram-style): a full-screen scrolling message list (oldest at
/// top, newest at the bottom, auto-scrolled into view), a custom inline nav
/// header with a live status subtitle, an optional pinned-message banner,
/// an optional in-chat search bar, a reply/edit preview strip, and the
/// composer. The tab bar is hidden so the chat is edge-to-edge.
struct ConversationView: View {
    @StateObject private var model: ConversationViewModel
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    /// Non-nil when hosted in the UIKit shell (Chats tab): the header-tap profile
    /// push goes through it so the bar stays hidden on the profile too. In a
    /// plain SwiftUI stack (the other tabs) it is nil and `$profileLink` drives
    /// the push instead.
    @Environment(\.router) private var router

    /// Round-video record session, shared with the composer's hold gesture; the
    /// recorder cover is presented from its `isActive`.
    @StateObject private var circleBus = CircleRecordBus()
    /// Round-video PLAYBACK session — the SHARED app-wide instance so the mini
    /// player (hosted at the app root) keeps playing + follows when you leave the
    /// chat. Drives the now-playing bar; injected into the bubbles.
    @ObservedObject private var circlePlayback = CirclePlaybackBus.shared
    /// Shared voice player — observed here so the top now-playing bar (the same
    /// Telegram bar the round uses) shows + updates while a voice plays.
    @ObservedObject private var voicePlayer = VoicePlayer.shared
    /// Captured scroll proxy so the floating mini round-player can scroll back
    /// to its source message on tap.
    @State private var scrollProxy: ScrollViewProxy?
    @State private var deleteCandidate: Message?
    /// Long-press → delete on a photo/video album (deletes every member).
    @State private var albumDeleteCandidate: [Message]?
    /// The message awaiting a forward target — drives the conversation-picker
    /// sheet (Telegram «Переслать»).
    @State private var forwardCandidate: Message?
    @State private var profileLink: ProfileLink?
    @State private var showGroupMembers = false
    @State private var showFileImporter = false
    // Attachment-panel state.
    @State private var showAttachPanel = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    /// «Видео» shortcut — system gallery filtered to videos.
    @State private var showVideoPicker = false
    @State private var videoItems: [PhotosPickerItem] = []
    /// True from open until the conversation has actually LANDED on its newest
    /// message. While pinning, layout-driven offset changes (the lazy list
    /// settling from the top) are treated as "not yet pinned" — never as a
    /// user scroll — so a tall thread can't strand the open mid-history. The
    /// pin lands when the bottom anchor reaches the fold.
    @State private var pinning = true
    /// True for the short window of a tap-to-bottom jump, so the scroll-up
    /// detector is suppressed and a single clean animation runs (no per-frame
    /// pin re-assert fighting it).
    @State private var jumpingDown = false
    /// The underlying UIScrollView, captured so the scroll-to-bottom button can
    /// do a smooth, reliable native scroll — SwiftUI's ScrollViewReader.scrollTo
    /// is flaky to the bottom on iOS 26 (smooth = doesn't land, landing = janky).
    @State private var uiScrollView: UIScrollView?
    @State private var showLiveMap = false
    @State private var showLocationPicker = false
    /// When true the location picker opens primed for a LIVE share.
    @State private var locationPickerLive = false
    @State private var showContactPicker = false
    /// Telegram-style "jump to date" calendar sheet.
    @State private var showCalendar = false
    /// Live height of the scrolling viewport — used to decide when the
    /// newest message has scrolled off the bottom (drives the scroll-to-
    /// bottom button + the "don't yank me back" auto-scroll guard).
    @State private var scrollViewportHeight: CGFloat = 0
    /// Tapped album cell → full-screen image viewer.
    @State private var albumLightbox: ImageViewerItem?
    /// Tapped photo → conversation-wide swipeable gallery (all chat photos).
    @State private var galleryItem: ImageGalleryItem?
    /// Tapped album cell that is a VIDEO → full-screen player.
    @State private var albumVideo: AlbumVideoItem?

    private let scrollSpace = "chat-scroll-space"

    /// Optional conversation handed over by the chat list, so the header
    /// (name + avatar) renders with zero blank frame on open.
    private let seed: Conversation?

    init(conversationId: Int, seed: Conversation? = nil) {
        _model = StateObject(wrappedValue: ConversationViewModel(conversationId: conversationId))
        self.seed = seed
    }

    /// Typed navigation value for the 1:1 header tap (avoids colliding with
    /// other `String`/`Int` destinations on the enclosing stack).
    private struct ProfileLink: Hashable { let username: String }
    /// A video member of an album, opened full-screen in the player on tap.
    /// Carries both sources so the player can download-then-play (the album
    /// has no playable local/extensioned URL up front).
    private struct AlbumVideoItem: Identifiable { let id = UUID(); let remote: URL?; let local: URL? }

    var body: some View {
        // The composer is pinned via a native bottom safe-area inset (NOT a
        // custom keyboard float) and has NO bar background — only the rounded
        // input field + buttons float over the chat (Telegram-exact), and the
        // nav bar background is hidden — so the conversation shows fully behind
        // both the header and the input. The system still handles keyboard
        // avoidance, so there's no double-shift regression.
        messageList
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if model.isIncomingRequest {
                    incomingRequestBar
                } else if model.isOutgoingRequest {
                    outgoingRequestStrip
                } else {
                    composerBar
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            // Tab bar is hidden by the UIKit shell (Router sets
            // hidesBottomBarWhenPushed); a SwiftUI .toolbar(.hidden, for:.tabBar)
            // is a no-op under the UITabBarController and only desyncs the slide.
            .background(ChatNavBarStyler())
        // Pushed onto its parent stack: the system supplies the leading back
        // chevron + interactive edge-swipe-back for free (Telegram-exact
        // right-slide nav). Keep the SYSTEM back button — a custom dismiss()
        // is a documented cause of "tab bar gone after back".
        .toolbar {
            ToolbarItem(placement: .principal) { headerCapsule }
            ToolbarItem(placement: .topBarTrailing) { avatarButton }
            ToolbarItem(placement: .topBarTrailing) { headerMenu }
        }
        .task {
            await AnimatedEmojiStore.shared.loadIfNeeded()
            if case let .signedIn(user) = auth.phase {
                model.start(meId: user.id,
                            meUser: ChatUser(id: user.id,
                                             username: user.username,
                                             displayName: user.displayName,
                                             avatarUrl: user.avatarUrl),
                            seed: seed)
            } else {
                model.start(meId: nil, meUser: nil, seed: seed)
            }
        }
        .onDisappear { model.stop() }
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: [.item],
                      allowsMultipleSelection: false) { handleFileImport($0) }
        .confirmationDialog(t("chat.deleteMessage", "Удалить сообщение?"),
                            isPresented: Binding(get: { deleteCandidate != nil },
                                                 set: { if !$0 { deleteCandidate = nil } }),
                            titleVisibility: .visible) {
            Button(t("common.delete", "Удалить"), role: .destructive) {
                if let m = deleteCandidate { model.delete(m) }
                deleteCandidate = nil
            }
            Button(t("common.cancel", "Отмена"), role: .cancel) { deleteCandidate = nil }
        } message: {
            Text(t("chat.messageGone", "Его больше не увидишь ни ты, ни собеседник."))
        }
        .confirmationDialog(t("chat.deleteAlbum", "Удалить альбом?"),
                            isPresented: Binding(get: { albumDeleteCandidate != nil },
                                                 set: { if !$0 { albumDeleteCandidate = nil } }),
                            titleVisibility: .visible) {
            Button(t("common.delete", "Удалить"), role: .destructive) {
                albumDeleteCandidate?.forEach { model.delete($0) }
                albumDeleteCandidate = nil
            }
            Button(t("common.cancel", "Отмена"), role: .cancel) { albumDeleteCandidate = nil }
        } message: {
            Text(t("chat.messageGone", "Его больше не увидишь ни ты, ни собеседник."))
        }
        // Full-screen cover (not a sheet) so the recorder owns the whole screen
        // and can run Telegram's exact entrance: the cover's own animation is
        // suppressed at the call site, and CircleRecorderView springs the round
        // preview up from below while the dim fades in. It self-dismisses with
        // the reverse animation, then resets the shared bus (which dismisses it).
        .fullScreenCover(isPresented: Binding(
            get: { circleBus.isActive },
            set: { if !$0 { circleBus.reset() } }
        )) {
            CircleRecorderView(conversationId: model.conversationId, bus: circleBus) { clipURL, duration in
                // Optimistic round inserts immediately (off the single recorded
                // file: mic + both lenses across any flip) and uploads in one
                // multipart send, pre-cached for instant re-entry.
                if let clipURL {
                    model.sendCircle(localURL: clipURL, duration: duration)
                }
            }
        }
        // Round-video playback bus reaches every CircleVideoBubble in the thread.
        .environmentObject(circlePlayback)
        // Telegram's now-playing bar: pinned at the top while a round plays with
        // sound, chat still visible behind it (no separate page).
        .overlay(alignment: .top) {
            if circlePlayback.isActive && circlePlayback.sourceVisible {
                CircleNowPlayingBar(bus: circlePlayback)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if voicePlayer.isActive {
                VoiceNowPlayingBar(player: voicePlayer)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: circlePlayback.isActive)
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: circlePlayback.sourceVisible)
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: voicePlayer.isActive)
        // The floating mini round-player is hosted at the APP ROOT (RootView) so
        // it keeps playing + follows when you leave the chat. We just expose the
        // scroll-back action while this chat is open.
        .onDisappear { circlePlayback.onReturnToSource = nil }
        .sheet(isPresented: $showGroupMembers) {
            groupMembersSheet
        }
        // Telegram-style attachment sheet: inline recents grid + multi-select
        // bubbles + bottom shortcut row. Gallery picks send as one album.
        .sheet(isPresented: $showAttachPanel) {
            TelegramAttachSheet(
                onSelect: { handleAttach($0) },
                onSend: { assets, caption in handlePickedAssets(assets, caption: caption) }
            )
        }
        // «Фото/Видео» — system picker for images + videos.
        // Telegram-style: pick up to 10 photos/videos; >1 send as ONE album
        // (a shared media_group_id), each item independently retryable.
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItems,
                      maxSelectionCount: 10, matching: .any(of: [.images, .videos]))
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            let picked = items
            photoItems = []
            handlePickedMedia(picked)
        }
        // «Видео» — open the gallery filtered to VIDEOS (not the camera).
        .photosPicker(isPresented: $showVideoPicker, selection: $videoItems,
                      maxSelectionCount: 10, matching: .videos)
        .onChange(of: videoItems) { _, items in
            guard !items.isEmpty else { return }
            let picked = items
            videoItems = []
            handlePickedMedia(picked)
        }
        // «Геопозиция» / «Трансляция» — in-app MapKit picker. Opening it
        // from «Трансляция» pre-arms a 15-min live share.
        .sheet(isPresented: $showLocationPicker) {
            LocationPickerView(initialLiveMinutes: locationPickerLive ? 15 : 0) { lat, lon, label, liveMinutes in
                model.sendLocation(lat: lat, lon: lon, label: label, liveMinutes: liveMinutes)
            }
        }
        // «Контакт» — system contact picker → contact card message.
        .sheet(isPresented: $showContactPicker) {
            ContactPicker { card in model.sendContact(card: card) }
        }
        // «Переслать» — pick a target conversation, then re-send via the
        // existing send path.
        .sheet(item: $forwardCandidate) { message in
            ForwardPickerView(currentConversationId: model.conversationId) { targetId in
                model.forward(message: message, toConversationId: targetId)
                forwardCandidate = nil
            } onCancel: {
                forwardCandidate = nil
            }
        }
        .navigationDestination(item: $profileLink) { link in
            UserProfileView(username: link.username)
        }
        // «Календарь» — Telegram-style jump-to-date over the full history.
        .sheet(isPresented: $showCalendar) {
            ChatCalendarView(conversationId: model.conversationId) { date in
                Task { await model.jump(toDate: date) }
            }
        }
        .imageViewer(item: $albumLightbox)
        .imageGallery(item: $galleryItem)
        .fullScreenCover(item: $albumVideo) { item in
            AlbumVideoPlayer(remoteURL: item.remote, localURL: item.local) { albumVideo = nil }
                .presentationBackground(.black)
        }
        // «Камера» — shoot a photo or video and send it.
        .fullScreenCover(isPresented: $showCamera) {
            CameraCapture(
                onImage: { image in
                    showCamera = false
                    guard let data = image.jpegData(compressionQuality: 0.9) else { return }
                    let url = VideoPrep.outboxDir.appendingPathComponent(UUID().uuidString + ".jpg")
                    try? data.write(to: url)
                    model.sendImage(data: data, localURL: url, mime: "image/jpeg", filename: "photo.jpg")
                },
                onVideo: { url in
                    showCamera = false
                    Task { await sendCapturedVideo(url) }
                },
                onCancel: { showCamera = false }
            )
            .ignoresSafeArea()
        }
    }

    /// Copy the just-shot video out of the picker temp and send it through the
    /// same deferred pipeline (transcode, else upload the original).
    private func sendCapturedVideo(_ url: URL) async {
        let stable = VideoPrep.outboxDir.appendingPathComponent(UUID().uuidString + ".mov")
        try? FileManager.default.copyItem(at: url, to: stable)
        model.sendVideoDeferred(posterURL: stable, filename: "video.mp4",
                                mime: "video/mp4", mediaGroupId: nil) {
            await VideoPrep.prepareUpload(original: stable)
        }
    }

    /// Route an attachment-panel choice to its picker / send path. A short
    /// hop lets the panel finish dismissing before the next sheet opens (two
    /// sheets can't present in the same runloop tick).
    private func handleAttach(_ option: AttachOption) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            switch option {
            case .camera:       showCamera = true
            case .video:        showVideoPicker = true
            case .photoVideo:   showPhotoPicker = true
            case .file:         showFileImporter = true
            case .location:     locationPickerLive = false; showLocationPicker = true
            case .liveLocation: locationPickerLive = true;  showLocationPicker = true
            case .contact:      showContactPicker = true
            case .circle:       openCircleRecorder()
            }
        }
    }

    // MARK: - Header

    /// Title + subtitle in a liquid-glass capsule (center), separated from the
    /// back chevron and the avatar — Telegram iOS 26 header style.
    private var headerCapsule: some View {
        Button { openInfo() } label: {
            VStack(spacing: 1) {
                Text(model.headerTitle)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !model.headerSubtitle.isEmpty {
                    Text(model.headerSubtitle)
                        .font(.caption2)
                        .foregroundStyle(subtitleColor)
                        .lineLimit(1)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 22)
            .padding(.vertical, 7)
            .liquidGlass(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// The peer/chat avatar as its own glass-ringed circle (right). Opens the
    /// same profile/info the capsule does.
    private var avatarButton: some View {
        Button { openInfo() } label: {
            ChatAvatar(url: model.headerAvatarURL,
                       fallback: model.headerTitle,
                       isGroup: model.headerIsGroup,
                       isSavedMessages: model.headerIsSavedMessages,
                       size: 36)
        }
        .buttonStyle(.plain)
    }

    /// Chat actions (search, calendar, restrict forwarding) folded into one
    /// glass-circle menu so the bar stays three clean shapes.
    private var headerMenu: some View {
        Menu {
            Button {
                if model.searchOpen { model.closeSearch() } else { model.searchOpen = true }
            } label: {
                Label(t("chat.search", "Поиск"), systemImage: "magnifyingglass")
            }
            Button {
                showCalendar = true
            } label: {
                Label(t("chat.jumpToDate", "Календарь"), systemImage: "calendar")
            }
            if model.conversation?.isSavedMessages != true {
                Button {
                    model.toggleForwarding()
                } label: {
                    Label(model.forwardingDisabled
                            ? t("chat.allowForwarding", "Разрешить пересылку")
                            : t("chat.restrictForwarding", "Запретить пересылку"),
                          systemImage: model.forwardingDisabled ? "lock.open" : "lock")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .liquidGlass(Circle())
        }
    }

    private var subtitleColor: Color {
        if model.isTyping { return .pink }
        if model.headerIsOnline { return .green }
        return .secondary
    }

    /// Attachment-menu "round video" entry: a TAP with no held finger, so open
    /// hands-free (begin + lock) — the recorder shows the STOP button. The
    /// composer-button HOLD path instead drives circleBus directly (begin →
    /// release-to-send). begin()/beginLocked() suppress the cover animation so
    /// CircleRecorderView's own spring is the only motion.
    private func openCircleRecorder() {
        circleBus.beginLocked()
    }

    private func openInfo() {
        if model.conversation?.isSavedMessages == true { return }
        if model.headerIsGroup { showGroupMembers = true; return }
        // 1:1 → push the peer's profile. Resolve the username from the
        // freshest source first (presence polls every ~5s), then the seeded
        // conversation's `other_user`, then the lone non-me participant — so
        // the tap always lands on a profile even before presence arrives.
        let peer = model.conversation?.participants.first { $0.id != model.meId }
        let username = model.presence?.username
            ?? model.conversation?.otherUser?.username
            ?? peer?.username
        if let username, !username.isEmpty {
            if let router { router.push(UserProfileView(username: username)) }
            else { profileLink = ProfileLink(username: username) }
        }
    }

    // MARK: - Message list

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ScrollViewAccessor { sv in
                        if uiScrollView !== sv { uiScrollView = sv }
                    }
                    .frame(height: 0)
                    .onAppear {
                        scrollProxy = proxy
                        // Let the root-hosted mini scroll back to the round while
                        // this chat is open.
                        circlePlayback.onReturnToSource = { [weak model] in
                            guard let model, let id = CirclePlaybackBus.shared.sourceMessageID else { return }
                            withAnimation { proxy.scrollTo(model.rowKey(forMessageId: id), anchor: .center) }
                        }
                    }
                    if model.loading && model.messages.isEmpty {
                        MessageSkeletonList()
                    } else if model.messages.isEmpty {
                        emptyState
                    }
                    if model.hasMoreAbove {
                        loadOlderSentinel
                    }
                    ForEach(model.daySections) { section in
                        daySeparator(section.label)
                        ForEach(albumRows(section.messages)) { row in
                            switch row {
                            case let .single(msg):
                                messageRow(msg)
                                    .id(msg.stableKey)
                                    // Telegram-like bubble pop-in: a new (mine,
                                    // optimistic) row springs up from a touch
                                    // below + slightly small as it lands.
                                    .transition(.asymmetric(
                                        insertion: .move(edge: model.isMine(msg) ? .trailing : .leading)
                                            .combined(with: .opacity)
                                            .combined(with: .scale(scale: 0.96)),
                                        removal: .opacity))
                            case let .album(_, group):
                                albumRow(group).id(row.id)
                            }
                        }
                    }
                    // Snappier settle so an optimistic bubble reads as instant
                    // (the old 0.34 spring made the row visibly slide in ~340ms).
                    .animation(.spring(response: 0.22, dampingFraction: 0.9), value: model.messages.count)
                    Color.clear.frame(height: 1).id(bottomAnchor)
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: BottomOffsetKey.self,
                                    value: geo.frame(in: .named(scrollSpace)).minY)
                            }
                        )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .coordinateSpace(name: scrollSpace)
            .onPreferenceChange(BottomOffsetKey.self) { bottomY in
                // The bottom anchor's Y in the scroll viewport. When the
                // newest message is on screen it sits near the viewport
                // bottom; once the user scrolls UP it slides far below the
                // visible area (large positive Y). +200pt past the fold is
                // the RN ~300px "scrolled up" threshold scaled to points.
                guard scrollViewportHeight > 0, !jumpingDown else { return }
                let atBottom = bottomY <= scrollViewportHeight + 200
                if pinning {
                    // During the initial pin, an above-the-fold offset is the
                    // lazy list still laying out — not a user scroll. Keep
                    // pulling to the newest until the anchor reaches the fold;
                    // only THEN is the open landed. (A calendar jump cancels
                    // pinning via scrollTarget, so guard it here too.)
                    guard !model.daySections.isEmpty, !model.jumpedAway else { return }
                    if atBottom {
                        pinning = false
                    } else {
                        proxy.scrollTo(bottomAnchor, anchor: .bottom)
                    }
                    return
                }
                let up = !atBottom
                if up != model.scrolledUp {
                    withAnimation(.easeInOut(duration: 0.2)) { model.scrolledUp = up }
                }
            }
            // iOS 18+ reliable scroll tracking — the BottomOffsetKey
            // preference above does NOT fire during scroll on iOS 26, which is
            // why the scroll-to-bottom button only showed after a calendar
            // jump. This drives the same land/up-detection off the real scroll
            // geometry.
            .scrollBottomDistance { handleScrollDistance($0, proxy) }
            .onUserScrollBegan {
                // A user-initiated drag is explicit intent and must win over the
                // initial auto-pin or a tap-to-bottom jump — otherwise the
                // per-frame yank in handleScrollDistance / onPreferenceChange
                // snaps the user back every frame. The pin/jump has already
                // kicked us toward the newest row by the time a finger lands, so
                // releasing both here keeps the landing while freeing the scroll.
                if pinning { pinning = false }
                if jumpingDown { jumpingDown = false }
            }
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { scrollViewportHeight = geo.size.height }
                        .onChange(of: geo.size.height) { _, h in scrollViewportHeight = h }
                }
            )
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .alert(t("common.error", "Ошибка"), isPresented: .init(
                get: { model.actionError != nil },
                set: { if !$0 { model.actionError = nil } })) {
                Button(t("common.ok", "OK"), role: .cancel) {}
            } message: { Text(model.actionError ?? "") }
            .background(Color.zjGroupedBackground.ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 0) { pinnedBanner }
            .safeAreaInset(edge: .top, spacing: 0) { liveLocationBanner }
            .safeAreaInset(edge: .top, spacing: 0) { if model.searchOpen { searchBar } }
            .fullScreenCover(isPresented: $showLiveMap) {
                CombinedLiveLocationMap(model: model)
            }
            .overlay(alignment: .bottomTrailing) { scrollToBottomButton(proxy) }
            .overlay(alignment: .top) { forwardToast }
            .onChange(of: model.messages.count) { _, _ in
                // Don't yank to the bottom when the user has scrolled up or is
                // browsing history after a calendar jump — the jump owns the
                // scroll position via its explicit requestScroll(to:).
                guard !model.scrolledUp, !model.jumpedAway else { return }
                // Animate only live appends; during the initial pin the scroll
                // is non-animated so it never visibly travels from the top.
                if pinning {
                    proxy.scrollTo(bottomAnchor, anchor: .bottom)
                } else {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(bottomAnchor, anchor: .bottom) }
                }
            }
            .onChange(of: model.loading) { _, isLoading in
                if !isLoading && !model.scrolledUp && !model.jumpedAway { proxy.scrollTo(bottomAnchor, anchor: .bottom) }
            }
            // First entry: kick the pin to the NEWEST message the moment rows
            // exist (cache merge OR network load). onPreferenceChange then
            // converges + detects the landing as the lazy list settles.
            .onChange(of: model.daySections.isEmpty) { _, isEmpty in
                guard !isEmpty, pinning, !model.jumpedAway else { return }
                pinToBottom(proxy)
            }
            .onAppear {
                guard !model.daySections.isEmpty, pinning, !model.jumpedAway else { return }
                pinToBottom(proxy)
            }
            .onChange(of: model.scrollTarget) { _, target in
                guard let target else { return }
                // A calendar jump owns the scroll position — abandon any
                // pending initial pin so it can't fight the jump.
                pinning = false
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(model.rowKey(forMessageId: target), anchor: .center)
                }
                model.consumedScrollTarget()
            }
            .onChange(of: model.anchorOnPrepend) { _, anchor in
                // A previous page was just revealed at the top. Pin the
                // scroll to the row that was the top of the old window so
                // the newly-prepended bubbles slot in ABOVE the fold with
                // no visible jump (Telegram-style position preservation).
                guard let anchor else { return }
                let key = model.rowKey(forMessageId: anchor)
                // Defer one runloop tick so the freshly-revealed rows are
                // laid out before we re-pin to the old top row.
                DispatchQueue.main.async {
                    proxy.scrollTo(key, anchor: .top)
                    model.consumedPrependAnchor()
                }
            }
        }
    }

    /// Land the conversation on its newest message without any visible travel.
    /// The lazy list often isn't laid out on the first attempt, so the scroll
    /// is repeated across the next runloops; all attempts target the same
    /// anchor (idempotent) and none animate, so the chat simply appears at the
    /// bottom rather than sliding down from the top.
    /// Land the initial pin + drive the scroll-to-bottom button from the real
    /// scroll geometry (iOS 18+, reliable on iOS 26). `dist` is points from the
    /// bottom: ~0 at the newest message, large as the user scrolls up.
    /// The view-id of the LAST rendered row (a real, sized bubble), so a
    /// tap-to-bottom jump targets something scrollTo lands on reliably — unlike
    /// the zero-height bottom anchor, which iOS 26 often refuses to scroll to.
    private var lastRowID: String? {
        guard let section = model.daySections.last else { return nil }
        return albumRows(section.messages).last?.id
    }

    /// Smoothly ride to the newest message in ONE uninterrupted animation.
    /// Targets the last real row (a sized bubble) — scrollTo lands on it
    /// reliably, unlike the zero-height anchor. `jumpingDown` suppresses the
    /// scroll-up detector for the ride so nothing re-asserts scrollTo and snaps
    /// it; the flag clears AFTER the animation settles (no mid-flight re-scroll,
    /// which is what made it janky). A user drag cancels it via onUserScrollBegan.
    private func jumpToBottom(_ proxy: ScrollViewProxy) {
        pinning = false
        jumpingDown = true
        model.scrolledUp = false
        if let sv = uiScrollView {
            // Native smooth scroll straight to the content bottom — reliable
            // where ScrollViewReader.scrollTo is not.
            let maxY = max(-sv.adjustedContentInset.top,
                           sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.height)
            sv.setContentOffset(CGPoint(x: 0, y: maxY), animated: true)
        } else {
            withAnimation(.easeInOut(duration: 0.35)) {
                proxy.scrollTo(lastRowID ?? bottomAnchor, anchor: .bottom)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { jumpingDown = false }
    }

    private func handleScrollDistance(_ dist: CGFloat, _ proxy: ScrollViewProxy) {
        if jumpingDown { return }
        let atBottom = dist < 250
        if pinning {
            guard !model.daySections.isEmpty, !model.jumpedAway else { return }
            if atBottom { pinning = false } else { proxy.scrollTo(bottomAnchor, anchor: .bottom) }
            return
        }
        let up = !atBottom
        if up != model.scrolledUp {
            withAnimation(.easeInOut(duration: 0.2)) { model.scrolledUp = up }
        }
    }

    private func pinToBottom(_ proxy: ScrollViewProxy) {
        proxy.scrollTo(bottomAnchor, anchor: .bottom)
        // The deferred retries re-check the live pin state so a calendar jump
        // (or any landing) that happens before they fire can't yank the user
        // back to the bottom.
        let retry = { if pinning, !model.jumpedAway { proxy.scrollTo(bottomAnchor, anchor: .bottom) } }
        DispatchQueue.main.async(execute: retry)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: retry)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: retry)
        // Deterministic landing fallback. The offset-based landing in
        // onPreferenceChange flips `pinning` false the moment the bottom anchor
        // reaches the fold — but on a short thread (or when an inset/rounding
        // keeps the anchor's reported minY just under the +200 tolerance, or a
        // settle tick is coalesced away) that atBottom report may never arrive,
        // which would leave `pinning` stuck TRUE forever and gate out ALL
        // scroll-up detection (the chevron-down button never appears). After
        // the re-pulls have had their runloops to converge, release the pin
        // unconditionally so up-detection always goes live. The offset path
        // still wins whenever it fires first; this is a pure safety net.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if pinning, !model.jumpedAway { pinning = false }
        }
    }

    /// Top-of-list trigger: when this row scrolls into view, reveal the
    /// previous page from the in-hand thread. A tap also works (manual
    /// affordance) when the auto-trigger hasn't fired yet.
    private var loadOlderSentinel: some View {
        HStack(spacing: 8) {
            ProgressView().scaleEffect(0.8)
            Text(t("chat.loadingHistory", "Загрузка истории…"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .onAppear {
            // Only auto-reveal once the user is actually browsing history,
            // so the initial scroll-to-bottom on open isn't fought by a
            // spurious top-page reveal. A manual tap always works.
            if model.scrolledUp { model.revealOlderPage() }
        }
        .onTapGesture { model.revealOlderPage() }
    }

    @ViewBuilder
    private func messageRow(_ msg: Message) -> some View {
        let highlighted = model.highlightedId == msg.id && msg.id > 0
        MessageBubble(
            message: msg,
            mine: model.isMine(msg),
            replyPreview: model.replyPreview(for: msg),
            reactionBumped: model.reactionBumpId == msg.id && msg.id > 0,
            onReact: { emoji in model.toggleReaction(msg, emoji: emoji) },
            onReply: { model.replyTarget = msg },
            onForward: { forwardCandidate = msg },
            onEdit: { model.beginEdit(msg) },
            onDelete: { deleteCandidate = msg },
            onRetry: { model.retry(msg) },
            isPinned: model.isMessagePinned(msg),
            onTogglePin: { model.isMessagePinned(msg) ? model.unpin(msg) : model.pin(msg) },
            onStopLive: model.liveLocationMessageId == msg.id ? { model.stopLiveLocation() } : nil,
            canForward: !model.forwardingDisabled,
            onOpenImage: { openPhoto($0) }
        )
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.pink.opacity(highlighted ? 0.16 : 0))
                .padding(.horizontal, -6)
                .animation(.easeInOut(duration: 0.3), value: highlighted)
        }
    }

    /// Open a swipeable gallery of EVERY photo in the chat, starting at the
    /// tapped one — Telegram-style "swipe to the next photo". Videos are left to
    /// their own player; a photo not in the list falls back to the single viewer.
    private func openPhoto(_ tapped: Message) {
        let photos = model.messages.filter { $0.kind == .image }
        let items = photos.map {
            ImageViewerItem(url: $0.displayImageURL, local: $0.localMediaURL,
                            caption: $0.text.isEmpty ? nil : $0.text)
        }
        if let idx = photos.firstIndex(where: { $0.stableKey == tapped.stableKey }) {
            galleryItem = ImageGalleryItem(items: items, index: idx)
        } else {
            albumLightbox = ImageViewerItem(url: tapped.displayImageURL, local: tapped.localMediaURL,
                                            caption: tapped.text.isEmpty ? nil : tapped.text)
        }
    }

    // MARK: - Album grouping (Telegram media_group_id)

    private enum ChatRow: Identifiable {
        case single(Message)
        case album(String, [Message])
        var id: String {
            switch self {
            case let .single(m):  return m.stableKey
            case let .album(g, _): return "album-\(g)"
            }
        }
    }

    /// Fold media messages sharing a non-empty mediaGroupId into one album row.
    /// Grouping is by id, NOT strict adjacency: on reload, server `created_at`
    /// ties can interleave members, which previously split the album back into
    /// one-by-one bubbles. The album is anchored at the position of its first
    /// member; the rest are emitted in-place as part of it.
    ///
    /// Members are laid out in TILE order (`albumOrdered`), never in thread
    /// order. Thread order is `created_at`, which for a half-sent album mixes
    /// the pick time of the members still uploading with the SERVER time of
    /// the ones that already landed — so the mosaic used to re-shuffle itself
    /// as each part confirmed, dragging the caption's tile with it.
    private func albumRows(_ messages: [Message]) -> [ChatRow] {
        // Only group ids that actually have >1 member in this section.
        var counts: [String: Int] = [:]
        for m in messages {
            if let g = m.mediaGroupId, !g.isEmpty { counts[g, default: 0] += 1 }
        }
        var rows: [ChatRow] = []
        var emitted = Set<String>()
        for m in messages {
            if let g = m.mediaGroupId, !g.isEmpty, (counts[g] ?? 0) > 1 {
                if emitted.contains(g) { continue }
                emitted.insert(g)
                rows.append(.album(g, messages.filter { $0.mediaGroupId == g }.albumOrdered))
            } else {
                rows.append(.single(m))
            }
        }
        return rows
    }

    private func albumRow(_ group: [Message]) -> some View {
        let mine = model.isMine(group[0])
        return HStack(spacing: 0) {
            if mine { Spacer(minLength: 40) }
            AlbumBubble(messages: group, mine: mine,
                        onRetryFailed: model.hasFailedMember(group) ? { model.retryAlbum(group) } : nil,
                        retryInFlight: model.isGroupWorking(group)) { idx in
                let m = group[idx]
                // A tile the server rejected retries in place — the mosaic is
                // the only surface that member has, so without this a group
                // could sit half-sent with no way to finish it.
                if m.sendState == .failed { model.retry(m); return }
                // A tile still waiting on its own bytes has nothing to open;
                // one that already has its local file opens normally.
                let hasBytes = m.localMediaURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                if m.sendState == .sending, !hasBytes { return }
                if m.kind == .video {
                    // Play the video member (download-then-play handles both an
                    // own optimistic local file and a received remote clip).
                    albumVideo = AlbumVideoItem(remote: m.attachmentURL, local: m.localMediaURL)
                } else {
                    // Swipe through all chat photos, starting at this album cell.
                    openPhoto(m)
                }
            }
            if !mine { Spacer(minLength: 40) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 1)
        .contextMenu { albumMenu(group) }
    }

    /// Long-press menu for a photo/video ALBUM — the actions act on the whole
    /// group (reply/forward to its first member, pin the album, delete every
    /// member). Mirrors the single-bubble menu, which albums previously lacked.
    @ViewBuilder
    private func albumMenu(_ group: [Message]) -> some View {
        let first = group.first
        if model.hasFailedMember(group) {
            Button { model.retryAlbum(group) } label: {
                Label(t("chat.retryFailed", "Отправить снова"), systemImage: "arrow.clockwise")
            }
            .disabled(model.isGroupWorking(group))
        }
        Button { model.replyTarget = first } label: {
            Label(t("common.reply", "Ответить"), systemImage: "arrowshape.turn.up.left")
        }
        if !model.forwardingDisabled {
            Button { forwardCandidate = first } label: {
                Label(t("chat.forward", "Переслать"), systemImage: "arrowshape.turn.up.right")
            }
        }
        if let first, first.id > 0 {
            Button { model.isMessagePinned(first) ? model.unpin(first) : model.pin(first) } label: {
                model.isMessagePinned(first)
                    ? Label(t("chat.unpin", "Открепить"), systemImage: "pin.slash")
                    : Label(t("chat.pin", "Закрепить"), systemImage: "pin")
            }
        }
        if let caption = group.compactMap({ $0.text.isEmpty ? nil : $0.text }).first {
            Button { UIPasteboard.general.string = caption } label: {
                Label(t("chatDetail.copy", "Скопировать"), systemImage: "doc.on.doc")
            }
        }
        if model.isMine(group[0]) {
            Button(role: .destructive) { albumDeleteCandidate = group } label: {
                Label(t("common.delete", "Удалить"), systemImage: "trash")
            }
        }
    }

    private func daySeparator(_ label: String) -> some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
    }

    private let bottomAnchor = "chat-bottom-anchor"

    /// Empty chat shows nothing (Telegram-style) — no placeholder copy.
    private var emptyState: some View { EmptyView() }

    // MARK: - Pinned-message banner

    /// Compact, Telegram-style pinned bar: a single fixed-height capsule
    /// directly under the header showing ONLY the current pin's short
    /// preview (sender/title + one truncated line), a pin icon, and "i/N"
    /// when several are pinned. Tapping scrolls to the pin and cycles to
    /// Messages in this chat still broadcasting live location (not expired).
    private var activeLiveLocations: [Message] {
        let now = Date()
        return model.messages.filter { m in
            guard m.kind == .location, let until = m.locationLiveUntil, until > now else { return false }
            return m.locationLat != nil && m.locationLon != nil
        }
    }

    /// Telegram's "N people sharing live location" banner — opens the combined map.
    @ViewBuilder
    private var liveLocationBanner: some View {
        let live = activeLiveLocations
        if !live.isEmpty {
            Button { showLiveMap = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "location.fill.viewfinder")
                        .font(.headline)
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("chat.liveLocationBroadcast", "Трансляция геопозиции"))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.green)
                        Text(live.count == 1
                             ? (live[0].sender?.name ?? t("chatDetail.composerUserFallback", "Пользователь"))
                             : t("chat.liveSharingCount", "{{n}} участника делятся геопозицией")
                                .replacingOccurrences(of: "{{n}}", with: "\(live.count)"))
                            .font(.caption).foregroundStyle(.primary).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "map.fill").font(.caption).foregroundStyle(.green)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(.bar, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.green.opacity(0.4), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.top, 6)
        }
    }

    /// the next. It never renders the conversation body and never grows.
    @ViewBuilder
    private var pinnedBanner: some View {
        if let pin = model.currentPin {
            let total = model.pins.count
            Button { model.tapPinnedBanner() } label: {
                HStack(spacing: 10) {
                    Rectangle().fill(Color.pink).frame(width: 3, height: 30).clipShape(Capsule())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pinTitle(for: pin, total: total))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.pink)
                            .lineLimit(1)
                        Text(pin.previewText)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 6)
                    if total > 1 {
                        Text("\(min(model.pinCycleIdx, total - 1) + 1)/\(total)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(.pink)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(.bar, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color(.separator).opacity(0.4), lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(role: .destructive) { model.unpin(pin) } label: {
                    Label(t("chatDetail.unpin", "Открепить"), systemImage: "pin.slash")
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
        }
    }

    /// The pin bar's top line: the pinned message's sender name (Telegram
    /// shows who said it), prefixed with the "i из N" counter when more
    /// than one message is pinned. Falls back to a generic label.
    @MainActor
    private func pinTitle(for pin: Message, total: Int) -> String {
        let who = pin.sender?.name
        let base = (who?.isEmpty == false) ? who! : t("chatDetail.pinnedMessage", "Закреплённое сообщение")
        if total > 1 {
            return "\(min(model.pinCycleIdx, total - 1) + 1) \(t("chat.pinCounterOf", "из")) \(total) · \(base)"
        }
        return base
    }

    // MARK: - In-chat search

    private var searchBar: some View {
        let matches = model.searchMatches
        let total = matches.count
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(t("chat.searchPlaceholder", "Поиск в чате…"), text: $model.searchQuery)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if total > 0 {
                    Text("\(min(model.searchIdx, total - 1) + 1)/\(total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .animation(.easeInOut(duration: 0.2), value: total)
                    Button { model.stepSearch(-1) } label: { Image(systemName: "chevron.up") }
                    Button { model.stepSearch(1) } label: { Image(systemName: "chevron.down") }
                } else if !model.searchQuery.isEmpty {
                    Text("0").font(.caption).foregroundStyle(.secondary)
                }
                Button { model.closeSearch() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                ForEach(ConversationViewModel.SearchScope.allCases) { scope in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { model.searchScope = scope }
                    } label: {
                        Label(scope.label, systemImage: scope.icon)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(model.searchScope == scope ? Color.pink.opacity(0.18) : Color(.tertiarySystemFill),
                                        in: Capsule())
                            .foregroundStyle(model.searchScope == scope ? Color.pink : .secondary)
                    }
                    .buttonStyle(.plain)
                    .pressable()
                }
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Scroll-to-bottom button

    @ViewBuilder
    private var forwardToast: some View {
        if let text = model.forwardToast {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(text).font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            .padding(.top, 10)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func scrollToBottomButton(_ proxy: ScrollViewProxy) -> some View {
        if model.scrolledUp || model.jumpedAway {
            Button {
                if model.jumpedAway {
                    // We're mid-history after a calendar jump — return to the
                    // live present, then settle at the bottom.
                    Task {
                        await model.reloadLatest()
                        jumpToBottom(proxy)
                    }
                } else {
                    jumpToBottom(proxy)
                }
            } label: {
                ZStack(alignment: .top) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 46, height: 46)
                        .liquidGlass(Circle())
                        .contentShape(Circle())
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                    if let unread = model.conversation?.unreadCount, unread > 0 {
                        Text("\(unread)")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Color.pink, in: Capsule())
                            .offset(y: -8)
                    }
                }
            }
            .buttonStyle(.plain)
            // The overlay aligns to the messageList ABOVE the safe-area-inset
            // composer, so a small inset hugs the chevron just above the input
            // bar, right over the mic/audio button (Telegram placement).
            .padding(.trailing, 12)
            .padding(.bottom, 10)
            .transition(.scale.combined(with: .opacity))
        }
    }

    // MARK: - Group members sheet

    private var groupMembersSheet: some View {
        NavigationStack {
            List(model.conversation?.participants ?? []) { member in
                HStack(spacing: 12) {
                    ChatAvatar(url: member.avatarURL, fallback: member.name, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(member.name).font(.subheadline.weight(.semibold))
                        if member.isOnline == true {
                            Text(t("publicProfile.online", "в сети")).font(.caption2).foregroundStyle(.green)
                        } else if let u = member.username, !u.isEmpty {
                            Text("@\(u)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }
            .navigationTitle(model.headerTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("publicProfile.done", "Готово")) { showGroupMembers = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Message-request banners

    /// Shown to the recipient of a pending request — Accept / Decline.
    /// Declining pops the screen; the composer is hidden until accepted.
    private var incomingRequestBar: some View {
        VStack(spacing: 12) {
            Text("\(model.headerTitle) \(t("chat.wantsToChat", "хочет начать переписку"))")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    Task { if await model.declineRequest() { dismiss() } }
                } label: {
                    Text(t("chat.declineRequest", "Отклонить"))
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.zjElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(model.requestBusy)

                Button {
                    model.acceptRequest()
                } label: {
                    Text(t("volunteer.accept", "Принять"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.pink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(model.requestBusy)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.bar)
    }

    /// Shown to the initiator of a pending request — passive waiting state.
    private var outgoingRequestStrip: some View {
        Text("⏳ " + t("chat.requestSent", "Запрос на переписку отправлен. Дождитесь подтверждения."))
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .background(.bar)
    }

    // MARK: - Composer

    private var composerBar: some View {
        VStack(spacing: 0) {
            if let reply = model.replyTarget {
                previewStrip(icon: "arrowshape.turn.up.left",
                             title: "\(t("chat.replying", "В ответ:")) \(reply.sender?.name ?? "")",
                             body: reply.previewText) { model.replyTarget = nil }
            }
            if let edit = model.editTarget {
                previewStrip(icon: "pencil",
                             title: t("chat.editing", "Редактирование"),
                             body: edit.text) { model.cancelEdit() }
            }
            ChatComposer(
                draft: $model.draft,
                editing: model.editTarget != nil,
                onSendText: { model.sendText() },
                onTyping: { model.noteTyping() },
                onDraftChange: { model.noteDraftChanged() },
                onSendVoice: { data, url, secs in
                    model.sendVoice(data: data, localURL: url, duration: secs)
                },
                circle: circleBus,
                onOpenAttachments: { showAttachPanel = true },
                onEmoji: { model.draft += $0 }
            )
        }
        // No bar background — only the rounded input field + buttons float
        // over the chat, Telegram-style. The inline emoji panel carries its
        // own material (it replaces the keyboard, so it must be opaque).
    }

    private func previewStrip(icon: String, title: String, body: String, onClose: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(.pink)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.bold()).foregroundStyle(.pink)
                Text(body).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { onClose() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - Photo / video / file handling

    /// A picked PhotosPicker item is either an image or a video. Sniff the
    /// supplied content types: a movie/video type routes to the inline-video
    /// send (plays with AVPlayer), everything else is treated as a photo.
    /// Hard ceiling on one album. The pickers already cap their selection, so
    /// this only ever matters as a second lock — the server rejects an 11th
    /// member of a media group with a 400 and creates NOTHING, which would
    /// surface as a red tile the user cannot explain.
    private static let albumLimit = 10

    private func handlePickedMedia(_ items: [PhotosPickerItem]) {
        let batch = capped(items)
        guard !batch.isEmpty else { return }
        // One shared album id when sending more than one; a single pick stays
        // ungrouped. Every bubble + durable outbox row is created here, in tap
        // order and WITHOUT awaiting anything, so the group is fully recorded
        // before any byte-loading starts; the model's queue then serializes
        // the actual uploads.
        let groupId = batch.count > 1 ? UUID().uuidString : nil
        for (idx, item) in batch.enumerated() {
            let index = groupId == nil ? nil : idx
            let isVideo = item.supportedContentTypes.contains {
                $0.conforms(to: .movie) || $0.conforms(to: .video)
            }
            if isVideo { sendPickedVideo(item, groupId: groupId, index: index) }
            else       { sendPickedImage(item, groupId: groupId, index: index) }
        }
    }

    /// Telegram-sheet selection: send the chosen library assets in tap order.
    /// >1 share one album id (a mosaic on both ends); each item is sent
    /// independently so a single failure is retried alone.
    ///
    /// Nothing is awaited before the bubbles exist. That is what pins the pick
    /// order (tile `idx` is stamped now, not inferred later from whichever
    /// upload finished first), keeps the caption + reply anchor on tile 0
    /// (only the first send consumes the composer's reply target), and makes
    /// every member durable from frame one — leaving the chat or killing the
    /// app during an iCloud pull used to drop every part that hadn't loaded.
    private func handlePickedAssets(_ assets: [PHAsset], caption: String?) {
        let batch = capped(assets)
        guard !batch.isEmpty else { return }
        let groupId = batch.count > 1 ? UUID().uuidString : nil
        for (idx, asset) in batch.enumerated() {
            let cap = idx == 0 ? caption : nil
            let index = groupId == nil ? nil : idx
            if asset.mediaType == .video { sendAssetVideo(asset, groupId: groupId, index: index, caption: cap) }
            else                          { sendAssetImage(asset, groupId: groupId, index: index, caption: cap) }
        }
    }

    /// Trim a selection to the album cap, telling the user when anything was
    /// left behind — a silently dropped pick is the same bug as a silently
    /// dropped send.
    private func capped<T>(_ items: [T]) -> [T] {
        guard items.count > Self.albumLimit else { return items }
        model.actionError = t("chat.albumLimit", "За раз можно отправить до 10 файлов.")
        return Array(items.prefix(Self.albumLimit))
    }

    private func sendAssetImage(_ asset: PHAsset, groupId: String?, index: Int?, caption: String? = nil) {
        // The bubble + outbox row exist NOW; the (possibly iCloud) full-size
        // fetch runs inside the queued job. The asset id rides along so a
        // replay in a later session can re-export the very same photo.
        let cid = model.sendImageDeferred(filename: "photo.jpg", mime: "image/jpeg",
                                          mediaGroupId: groupId, mediaGroupIndex: index,
                                          caption: caption, assetLocalId: asset.localIdentifier) {
            await PhotoPrep.exportJPEG(asset)
        }
        // Fill the tile with the library thumbnail meanwhile, so the mosaic
        // shows what is being sent instead of an empty square.
        Task {
            if let poster = await Self.thumbnailFile(for: asset) {
                model.attachPreview(clientId: cid, localURL: poster)
            }
        }
    }

    private func sendAssetVideo(_ asset: PHAsset, groupId: String?, index: Int?, caption: String? = nil) {
        // The bubble appears NOW; in the background we copy the ORIGINAL bytes
        // to a durable file (iCloud/security-scope/slow-mo safe) and transcode
        // — falling back to the original so a clip the encoder rejects (HEVC/
        // HDR/Dolby-Vision) still uploads instead of turning to "!".
        // The asset id rides along so the outbox row can re-export the original
        // bytes if this send is replayed in a later session.
        let cid = model.sendVideoDeferred(posterURL: nil, filename: "video.mp4",
                                          mime: "video/mp4", mediaGroupId: groupId,
                                          mediaGroupIndex: index, caption: caption,
                                          assetLocalId: asset.localIdentifier) {
            let original = await VideoPrep.exportOriginal(asset)
            return await VideoPrep.prepareUpload(original: original)
        }
        // A quick LOCAL-only AVAsset just for the poster (no iCloud download
        // here — the real bytes are pulled inside prepare()). Fetched AFTER the
        // bubble so it can never hold up the rest of the album; the poster
        // drops in whenever it resolves.
        Task {
            let opts = PHVideoRequestOptions()
            opts.isNetworkAccessAllowed = false
            opts.deliveryMode = .fastFormat
            let avAsset: AVAsset? = await withCheckedContinuation { cont in
                PHImageManager.default().requestAVAsset(forVideo: asset, options: opts) { av, _, _ in
                    cont.resume(returning: av)
                }
            }
            model.attachPreview(clientId: cid, localURL: (avAsset as? AVURLAsset)?.url)
        }
    }

    /// A small on-disk JPEG of a library asset, used only as the send-time
    /// poster for a tile whose real bytes are still being fetched.
    private static func thumbnailFile(for asset: PHAsset) async -> URL? {
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .fastFormat
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = false
        let image: UIImage? = await withCheckedContinuation { cont in
            PHImageManager.default().requestImage(for: asset,
                                                  targetSize: CGSize(width: 600, height: 600),
                                                  contentMode: .aspectFill, options: opts) { img, _ in
                cont.resume(returning: img)
            }
        }
        guard let data = image?.jpegData(compressionQuality: 0.7) else { return nil }
        let dest = VideoPrep.outboxDir.appendingPathComponent("poster-\(UUID().uuidString).jpg")
        do {
            try data.write(to: dest, options: .atomic)
            return dest
        } catch {
            return nil
        }
    }

    private func sendPickedImage(_ item: PhotosPickerItem, groupId: String?, index: Int?) {
        // `itemIdentifier` is the library asset id when the picker was granted
        // library access — it lets a replay in a later session re-derive these
        // exact bytes. nil (a one-off/limited pick) just means the retry has
        // only the on-disk copy to work from.
        let assetId = item.itemIdentifier
        model.sendImageDeferred(filename: "photo.jpg", mime: "image/jpeg",
                                mediaGroupId: groupId, mediaGroupIndex: index,
                                assetLocalId: assetId) {
            if let data = try? await item.loadTransferable(type: Data.self),
               let url = await PhotoPrep.write(data) { return url }
            // The transfer failed (an iCloud original that never came down);
            // the asset id, when we have one, is a second way in.
            guard let assetId,
                  let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: nil).firstObject
            else { return nil }
            return await PhotoPrep.exportJPEG(asset)
        }
    }

    private func sendPickedVideo(_ item: PhotosPickerItem, groupId: String?, index: Int?) {
        let assetId = item.itemIdentifier
        model.sendVideoDeferred(posterURL: nil, filename: "video.mp4",
                                mime: "video/mp4", mediaGroupId: groupId,
                                mediaGroupIndex: index, assetLocalId: assetId) {
            // Load as a durable FILE (not Data — nil for HEVC/iCloud/large),
            // then transcode it, else upload its original bytes: never fail for
            // a transcode reason.
            if let movie = try? await item.loadTransferable(type: Movie.self) {
                return await VideoPrep.prepareUpload(original: movie.url)
            }
            guard let assetId,
                  let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: nil).firstObject
            else { return nil }
            let original = await VideoPrep.exportOriginal(asset)
            return await VideoPrep.prepareUpload(original: original)
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result, let picked = urls.first else { return }
        let name = picked.lastPathComponent
        let mime = mimeType(for: picked)
        // Read + copy OFF the main thread so picking a large document doesn't
        // freeze the UI before the optimistic bubble can appear. The
        // security-scoped access is held across the read inside the task.
        Task.detached(priority: .userInitiated) {
            let access = picked.startAccessingSecurityScopedResource()
            defer { if access { picked.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: picked) else { return }
            let local = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "-" + name)
            try? data.write(to: local)
            await MainActor.run {
                model.sendFile(data: data, localURL: local, filename: name, mime: mime)
            }
        }
    }

    private func mimeType(for url: URL) -> String {
        if let type = UTType(filenameExtension: url.pathExtension),
           let mime = type.preferredMIMEType {
            return mime
        }
        return "application/octet-stream"
    }
}

// MARK: - Scroll-position preference

/// Carries the bottom-anchor's Y position (in the scroll viewport's
/// coordinate space) up so the view can tell whether the user has scrolled
/// away from the newest message — the iOS-17-safe stand-in for a scroll
/// offset callback.
private struct BottomOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: - Cold-load skeleton

/// Chat-bubble skeleton shown only on a cold open (no cached thread).
/// Alternating left/right capsules of varied widths read as a half-loaded
/// conversation instead of a blank spinner.
private struct MessageSkeletonList: View {
    private let rows: [(mine: Bool, width: CGFloat)] = [
        (false, 180), (false, 120), (true, 150), (false, 210),
        (true, 90), (true, 170), (false, 140), (true, 110),
    ]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(rows.indices, id: \.self) { i in
                let row = rows[i]
                HStack {
                    if row.mine { Spacer(minLength: 60) }
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(.systemGray5))
                        .frame(width: row.width, height: 34)
                    if !row.mine { Spacer(minLength: 60) }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 16)
        .shimmering()
        .accessibilityHidden(true)
    }
}

// MARK: - Forward picker

/// Telegram «Переслать» target picker: lists the user's conversations (the
/// SAME source as the chat list — `ChatAPI.listConversations`) so a long-
/// pressed message can be forwarded into another chat. Selecting a row
/// hands its conversation id back to the caller, which re-sends via the
/// existing send path. The current chat is excluded so a message isn't
/// "forwarded" to where it already lives.
private struct ForwardPickerView: View {
    let currentConversationId: Int
    let onSelect: (Int) -> Void
    let onCancel: () -> Void

    @State private var conversations: [Conversation] = []
    @State private var loading = true
    @State private var query = ""

    private var targets: [Conversation] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return conversations
            .filter { $0.id != currentConversationId }
            .filter { q.isEmpty || $0.displayTitle.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading && conversations.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if targets.isEmpty {
                    ContentUnavailableView {
                        Label(t("chat.forwardNoChats", "Нет чатов"), systemImage: "paperplane")
                    } description: {
                        Text(t("chat.forwardPickTarget", "Выберите чат, чтобы переслать сообщение"))
                    }
                } else {
                    List(targets) { convo in
                        Button { onSelect(convo.id) } label: {
                            HStack(spacing: 12) {
                                ChatAvatar(url: convo.avatarURL,
                                           fallback: convo.displayTitle,
                                           isGroup: convo.isGroup,
                                           isSavedMessages: convo.isSavedMessages,
                                           size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(convo.displayTitle)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(convo.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                    .searchable(text: $query, prompt: t("chat.forwardSearch", "Поиск чата"))
                }
            }
            .navigationTitle(t("chat.forward", "Переслать"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(t("common.cancel", "Отмена")) { onCancel() }
                }
            }
        }
        .task {
            if let list = try? await ChatAPI.listConversations() {
                conversations = list
            }
            loading = false
        }
    }
}

/// Captures the UIScrollView backing a SwiftUI ScrollView by walking up from a
/// zero-size probe placed inside the scroll content. Lets the chat do a smooth,
/// reliable native scroll-to-bottom (setContentOffset) where ScrollViewReader
/// is flaky on iOS 26.
private struct ScrollViewAccessor: UIViewRepresentable {
    let onResolve: (UIScrollView) -> Void

    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: .zero)
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async {
            var ancestor = uiView.superview
            while let cur = ancestor {
                if let scroll = cur as? UIScrollView { onResolve(scroll); return }
                ancestor = cur.superview
            }
        }
    }
}
