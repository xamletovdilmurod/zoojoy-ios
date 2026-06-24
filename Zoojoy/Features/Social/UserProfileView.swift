import SwiftUI

@MainActor
final class UserProfileViewModel: ObservableObject {
    @Published var profile: PublicProfile?
    @Published var loading = false
    @Published var error: String?
    @Published var busyMute = false
    @Published var busySave = false
    @Published var busyBlock = false

    let username: String

    private var cacheKey: String { "profile.user.\(username)" }

    init(username: String) { self.username = username }

    func load() async {
        loading = true
        error = nil
        // Cache-then-fresh: paint the last-seen profile instantly.
        if profile == nil, let cached: PublicProfile = ResponseCache.shared.object(for: cacheKey) {
            profile = cached
        }
        do {
            profile = try await UsersAPI.fetchPublicProfileCached(username: username, cacheKey: cacheKey)
        } catch {
            if profile == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func toggleMute() async {
        guard !busyMute, let snapshot = profile else { return }
        let next = !(snapshot.isMutedByMe ?? false)
        busyMute = true
        defer { busyMute = false }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            profile?.isMutedByMe = next
        }
        do { _ = try await UsersAPI.toggleMute(username: username) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { profile = snapshot }
            self.error = zjErrorMessage(error)
        }
    }

    /// Save (or rename) the contact under a chosen nickname. Empty input
    /// falls back to the display name. Optimistic: the flag flips instantly
    /// and reverts on failure.
    func saveContact(name: String) async {
        guard !busySave, let snapshot = profile else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nickname = trimmed.isEmpty ? snapshot.displayName : trimmed
        busySave = true
        defer { busySave = false }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            profile?.isSavedByMe = true
        }
        do { _ = try await UsersAPI.saveContact(username: username, nickname: nickname) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { profile = snapshot }
            self.error = zjErrorMessage(error)
        }
    }

    func removeContact() async {
        guard !busySave, let snapshot = profile else { return }
        busySave = true
        defer { busySave = false }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            profile?.isSavedByMe = false
        }
        do { _ = try await UsersAPI.unsaveContact(username: username) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { profile = snapshot }
            self.error = zjErrorMessage(error)
        }
    }

    /// Block / unblock via the Chat block list (`/chat/blocked/`). Updates
    /// the local flag optimistically on success.
    func toggleBlock() async {
        guard !busyBlock, let snapshot = profile else { return }
        let id = snapshot.id
        let willBlock = !(snapshot.isBlockedByMe ?? false)
        busyBlock = true
        defer { busyBlock = false }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            profile?.isBlockedByMe = willBlock
        }
        do {
            if willBlock {
                try await ChatAPI.blockUser(id)
            } else {
                try await ChatAPI.unblockUser(id)
            }
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { profile = snapshot }
            self.error = zjErrorMessage(error)
        }
    }

    /// Opens (or starts) the 1-to-1 conversation with this user.
    func startDirect() async -> Conversation? {
        do { return try await ChatAPI.startDirect(username: username) }
        catch { self.error = zjErrorMessage(error); return nil }
    }

    /// Builds the active-story bundles for this user from the global feed
    /// so the full-screen StoryViewer has real media to play. Returns nil
    /// if the user currently has no playable stories.
    func loadStoryBundles() async -> [StoryBundle]? {
        let rows = (try? await StoriesAPI.listStories()) ?? StoriesAPI.cachedStories() ?? []
        let bundles = StoriesAPI.bundle(rows).filter {
            $0.author.username.caseInsensitiveCompare(username) == .orderedSame
        }
        return bundles.isEmpty ? nil : bundles
    }
}

/// Another user's PUBLIC profile (app/u/[username]). Blue hero with a
/// large ringed avatar, tier banner, action strip (написать /
/// заглушить / поделиться / ещё), stories ring + archive strip,
/// channels, and an info card. The current user's OWN profile lives in
/// the Profile domain (`ProfileView`).
struct UserProfileView: View {
    @StateObject private var model: UserProfileViewModel
    @Environment(\.dismiss) private var dismiss
    /// Non-nil when hosted in the UIKit shell (reached from a chat): onward
    /// conversation opens push through it so the tab bar stays hidden. Nil in
    /// plain SwiftUI stacks (the other tabs), where `$openedConversation` drives
    /// the push.
    @Environment(\.router) private var router
    @State private var showMore = false
    @State private var openedConversation: Conversation?
    @State private var reportURL: URL?
    @State private var storyBundles: StoryBundlesBox?
    @State private var avatarPhoto: ImageViewerItem?
    @Namespace private var avatarNS
    @State private var showContactPrompt = false
    @State private var contactName = ""
    /// True once the photo header has scrolled away — glides the compact
    /// avatar+name into the nav-bar title. Stored as a guarded Bool (not a
    /// live offset) so the body only recomputes when it flips, never per frame.
    @State private var headerCollapsed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Brief "Скопировано" toast after a copy-on-tap info row.
    @State private var copiedToast = false

    init(username: String) {
        _model = StateObject(wrappedValue: UserProfileViewModel(username: username))
    }

    var body: some View {
        Group {
            if let p = model.profile {
                content(p)
            } else if model.loading {
                profileSkeleton
            } else {
                ContentUnavailableView {
                    Label(t("chat.failedLoad", "Не удалось загрузить"), systemImage: "person.crop.circle.badge.exclamationmark")
                } description: {
                    Text(model.error ?? t("userProfile.unavailable", "Профиль недоступен."))
                } actions: {
                    Button(t("userProfile.retry", "Повторить")) { Task { await model.load() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SocPalette.pageBG)
            }
        }
        .zjScreen()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let p = model.profile { navTitle(p) }
            }
        }
        .navigationDestination(item: $openedConversation) { convo in
            ConversationView(conversationId: convo.id, seed: convo)
        }
        .inAppBrowser(url: $reportURL)
        .imageViewer(item: $avatarPhoto, zoomID: "avatar", in: avatarNS)
        .fullScreenCover(item: $storyBundles) { box in
            StoryViewerView(bundles: box.bundles, initialBundleIndex: 0) {
                storyBundles = nil
            }
            .environment(\.router, nil)
        }
        .task { if model.profile == nil { await model.load() } }
    }

    private func openDirect() {
        Task {
            if let convo = await model.startDirect() {
                if let router { router.push(ConversationView(conversationId: convo.id, seed: convo)) }
                else { openedConversation = convo }
            }
        }
    }

    private func reportProfile(_ p: PublicProfile) {
        reportURL = URL(string: "https://www.zoojoy.uz/moderation/report/?type=user&id=\(p.id)")
    }

    private func openStories() {
        Task {
            if let bundles = await model.loadStoryBundles() {
                storyBundles = StoryBundlesBox(bundles: bundles)
            }
        }
    }

    /// Opens the full-screen zoomable viewer on the hero avatar.
    private func openAvatar(_ p: PublicProfile) {
        guard let url = p.avatarURL else { return }
        avatarPhoto = ImageViewerItem(url: url)
    }

    private func content(_ p: PublicProfile) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                photoHeader(p)
                if let banner = TierBannerSpec.spec(for: p.verifiedTier) {
                    tierBanner(banner, customTitle: p.customTitle)
                }
                actionStrip(p)
                statsRow(p)
                storiesSection(p)
                archiveSection(p)
                channelsSection(p)
                infoCard(p)
                sharedHistorySection(p)
            }
            .padding(.bottom, 48)
        }
        .scrollOffset(space: "userprofile") { y in
            let collapsed = y > 240
            if collapsed != headerCollapsed { headerCollapsed = collapsed }
        }
        .background(SocPalette.pageBG.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if copiedToast {
                Text(t("common.copied", "Скопировано"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.black.opacity(0.8), in: Capsule())
                    .padding(.bottom, 90)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .confirmationDialog("", isPresented: $showMore, titleVisibility: .hidden) {
            if p.isSavedByMe == true {
                Button(t("userProfile.editName", "Изменить имя")) { contactName = p.displayName; showContactPrompt = true }
                Button(t("userProfile.removeFromContacts", "Удалить из контактов"), role: .destructive) {
                    Task { await model.removeContact() }
                }
            } else {
                Button(t("userProfile.addToContacts", "Добавить в контакты")) { contactName = p.displayName; showContactPrompt = true }
            }
            if let url = p.shareURL {
                ShareLink(item: url) { Text(t("userProfile.copyLink", "Скопировать ссылку")) }
            }
            Button(t("publicProfile.report", "Пожаловаться")) {
                reportProfile(p)
            }
            Button(p.isBlockedByMe == true ? t("userProfile.unblock", "Разблокировать") : t("publicProfile.block", "Заблокировать"), role: .destructive) {
                Task { await model.toggleBlock() }
            }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        }
        .alert(p.isSavedByMe == true ? t("userProfile.editContactName", "Изменить имя контакта") : t("userProfile.addToContacts", "Добавить в контакты"),
               isPresented: $showContactPrompt) {
            TextField(t("userProfile.namePlaceholder", "Имя"), text: $contactName)
            Button(t("common.save", "Сохранить")) { Task { await model.saveContact(name: contactName) } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(t("userProfile.saveContactPrompt", "Под каким именем сохранить этот контакт?"))
        }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(t("common.ok", "ОК"), role: .cancel) {}
        } message: {
            Text(model.error ?? "")
        }
    }

    // MARK: Cold-load skeleton

    /// Mirrors the profile layout on a cold load (no cache): hero block
    /// with a round avatar + name bar, an action strip, and two card
    /// placeholders. Real data swaps in without a jump.
    private var profileSkeleton: some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    SocPalette.cardBG.frame(height: 320)
                    VStack(spacing: 14) {
                        Color.clear.frame(height: 56)
                        Circle().fill(Color.skeletonBaseSoc).frame(width: 148, height: 148)
                        SkeletonBar(width: 180, height: 22)
                        SkeletonBar(width: 110, height: 13)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { _ in
                        SkeletonBar(width: nil, height: 64, cornerRadius: 14)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                VStack(spacing: 12) {
                    SkeletonBar(width: nil, height: 120, cornerRadius: 14)
                    SkeletonBar(width: nil, height: 160, cornerRadius: 14)
                }
                .padding(.horizontal, 12)
                .padding(.top, 22)
            }
        }
        .background(SocPalette.pageBG.ignoresSafeArea())
        .shimmering()
    }

    // MARK: Photo header (Telegram-style)

    /// A full-width avatar PHOTO filling the top, name + status overlaid over a
    /// bottom gradient, Telegram-style — stretches on pull-down and scrolls
    /// away as you scroll up (the nav bar then shows a compact avatar + name).
    private func photoHeader(_ p: PublicProfile) -> some View {
        let height: CGFloat = 360
        return ZStack(alignment: .bottomLeading) {
            // Color.clear pins the layout size to the available width × height;
            // the fill-image is drawn as an overlay so its aspect-fill overflow
            // is clipped to that frame WITHOUT widening the layout. (A bare
            // `.aspectRatio(.fill).clipped()` only clips drawing — its layout
            // width stays the filled width, e.g. 360·220/164 ≈ 482 for a small
            // landscape avatar, which then forces the whole ScrollView wide.)
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .overlay {
                    if let url = p.avatarURL {
                        AnimatedImage(url: url, contentMode: .fill)
                    } else {
                        ZStack {
                            ProfileHeroBackground(colorHex: p.profileBackgroundColor,
                                                  iconSlug: p.profileBackgroundText)
                            Text(p.initials)
                                .font(.system(size: 76, weight: .bold))
                                .foregroundStyle(.white.opacity(0.92))
                        }
                    }
                }
                .clipped()

            // Legibility scrim under the overlaid name.
            LinearGradient(colors: [.clear, .black.opacity(0.6)],
                           startPoint: .center, endPoint: .bottom)
                .frame(height: 150)
                .frame(maxWidth: .infinity, alignment: .bottom)
                .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(p.displayName.isEmpty ? p.username : p.displayName)
                        .font(.system(size: 27, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    if p.verifiedTier.hasTick { SocVerifiedTick(tier: p.verifiedTier, size: 22) }
                    if let icon = p.emojiStatusIcon?.imageURL {
                        AnimatedImage(url: icon, contentMode: .fit).frame(width: 22, height: 22)
                    } else if !p.emojiStatus.isEmpty {
                        Text(p.emojiStatus).font(.system(size: 18))
                    }
                }
                HStack(spacing: 6) {
                    if p.isOnline {
                        Circle().fill(Color(red: 0.06, green: 0.72, blue: 0.51)).frame(width: 7, height: 7)
                    }
                    Text(lastSeenText(p))
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
        .scrollHeaderStretch(reduceMotion: reduceMotion)   // rubber-band pull-down, render-side (no @State)
        .contentShape(Rectangle())
        .onTapGesture { openAvatar(p) }
        .zoomSource(id: "avatar", in: avatarNS)
        .ignoresSafeArea(.container, edges: .top)      // bleed under the transparent nav bar
    }

    /// Compact avatar + name docked in the nav bar; fades in as the photo
    /// header scrolls away (Telegram's nav title hand-off).
    private func navTitle(_ p: PublicProfile) -> some View {
        HStack(spacing: 8) {
            SocRingedAvatar(url: p.avatarURL, initials: p.initials, size: 30, ring: p.profileRing)
            Text(p.displayName.isEmpty ? p.username : p.displayName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        .opacity(headerCollapsed ? 1 : 0)
        .offset(y: headerCollapsed ? 0 : 8)
        .scaleEffect(headerCollapsed ? 1 : 0.85, anchor: .center)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: headerCollapsed)
        .allowsHitTesting(false)
        .accessibilityHidden(!headerCollapsed)
    }

    private func lastSeenText(_ p: PublicProfile) -> String {
        if p.isOnline { return t("publicProfile.online", "в сети") }
        if let seen = p.lastSeen { return "\(t("userProfile.lastSeenPrefix", "был(а)")) \(seen.socTimeAgo)" }
        return t("publicProfile.lastSeen", "был(а) недавно")
    }

    // MARK: Tier banner

    private func tierBanner(_ spec: TierBannerSpec, customTitle: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Color.white.opacity(0.20)).frame(width: 40, height: 40)
                Text(spec.emoji).font(.system(size: 22))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(t(spec.titleKey, spec.title)).font(.headline.weight(.black)).foregroundStyle(.white)
                Text(customTitle.isEmpty ? t(spec.subtitleKey, spec.subtitle) : customTitle)
                    .font(.caption).foregroundStyle(.white.opacity(0.85))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: spec.colors, startPoint: .leading, endPoint: .trailing))
        )
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }

    // MARK: Action strip

    private func actionStrip(_ p: PublicProfile) -> some View {
        let saved = p.isSavedByMe == true
        return HStack(spacing: 8) {
            actionBtn(symbol: "bubble.left", label: t("publicProfile.write", "Написать"), tint: SocPalette.link) {
                openDirect()
            }
            actionBtn(symbol: p.isMutedByMe == true ? "bell" : "bell.slash",
                      label: p.isMutedByMe == true ? t("userProfile.unmuteAction", "Включить") : t("userProfile.muteAction", "Заглушить"),
                      tint: p.isMutedByMe == true ? Color(red: 0.96, green: 0.62, blue: 0.04) : SocPalette.link,
                      busy: model.busyMute) {
                Task { await model.toggleMute() }
            }
            actionBtn(symbol: saved ? "checkmark.circle.fill" : "person.badge.plus",
                      label: saved ? t("userProfile.inContacts", "В контактах") : t("userProfile.addAction", "Добавить"),
                      tint: saved ? Color(red: 0.06, green: 0.72, blue: 0.51) : SocPalette.link,
                      busy: model.busySave) {
                contactName = p.displayName
                showContactPrompt = true
            }
            actionBtn(symbol: "ellipsis", label: t("publicProfile.more", "Ещё"), tint: SocPalette.link) {
                showMore = true
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: p.isMutedByMe)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: saved)
        .animation(.easeInOut(duration: 0.2), value: model.busyMute)
        .animation(.easeInOut(duration: 0.2), value: model.busySave)
    }

    // MARK: Stats row

    /// Compact activity tiles under the action strip — only the non-zero
    /// counts among listings / channels / referrals are shown; nothing
    /// renders when the user has no activity at all.
    @ViewBuilder
    private func statsRow(_ p: PublicProfile) -> some View {
        let tiles = statTiles(p)
        if !tiles.isEmpty {
            HStack(spacing: 8) {
                ForEach(tiles) { tile in
                    statTile(tile)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
        }
    }

    private func statTiles(_ p: PublicProfile) -> [StatTile] {
        var out: [StatTile] = []
        if p.listingsCount > 0 {
            out.append(.init(value: p.listingsCount, caption: t("profileOwner.statListings", "Объявления"),
                             symbol: "square.stack.3d.up", tint: SocPalette.coral))
        }
        if !p.channels.isEmpty {
            out.append(.init(value: p.channels.count, caption: t("home.channelsTitle", "Каналы"),
                             symbol: "dot.radiowaves.left.and.right", tint: SocPalette.link))
        }
        if p.referralsCount > 0 {
            out.append(.init(value: p.referralsCount, caption: t("userProfile.statReferrals", "Рефералы"),
                             symbol: "person.badge.plus",
                             tint: Color(red: 0.2, green: 0.83, blue: 0.6)))
        }
        return out
    }

    private func statTile(_ tile: StatTile) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: tile.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tile.tint)
                Text("\(tile.value)")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(SocPalette.value)
            }
            Text(tile.caption.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(SocPalette.label)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(SocPalette.cardBG))
    }

    private func actionBtn(symbol: String, label: String, tint: Color,
                           busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            actionBtnLabel(symbol: symbol, label: label, tint: tint, busy: busy)
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private func actionBtnLabel(symbol: String, label: String, tint: Color, busy: Bool = false) -> some View {
        VStack(spacing: 6) {
            if busy {
                ProgressView().tint(tint).frame(height: 20)
                    .transition(.opacity)
            } else {
                Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
                    .transition(.opacity)
            }
            Text(label).font(.caption2.weight(.bold)).foregroundStyle(tint)
                .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(SocPalette.cardBG))
    }

    // MARK: Stories

    @ViewBuilder
    private func storiesSection(_ p: PublicProfile) -> some View {
        if let stories = p.stories, !stories.isEmpty {
            section(title: t("publicProfile.storiesTitle", "ИСТОРИИ"), right: "\(stories.count)") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(stories) { s in
                            Button {
                                openStories()
                            } label: {
                                storyThumb(thumb: s.thumbURL, ring: s.kind.socRingColor,
                                           ringWidth: 2, isVideo: s.isVideo,
                                           caption: s.caption, badge: nil)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    @ViewBuilder
    private func archiveSection(_ p: PublicProfile) -> some View {
        if let archive = p.pastStories, !archive.isEmpty {
            section(title: t("userProfile.archiveTitle", "АРХИВ"), right: "\(archive.count)") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(archive) { s in
                            storyThumb(thumb: s.thumbURL, ring: s.kind.socRingColor.opacity(0.4),
                                       ringWidth: 1.5, isVideo: s.isVideo,
                                       caption: s.caption,
                                       badge: s.createdAt?.socAgoShort)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private func storyThumb(thumb: URL?, ring: Color, ringWidth: CGFloat,
                            isVideo: Bool, caption: String, badge: String?) -> some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                SocPalette.cardBG
                if let thumb {
                    AsyncImage(url: thumb) { $0.resizable().scaledToFill() } placeholder: {
                        Image(systemName: "photo").foregroundStyle(SocPalette.label)
                    }
                } else {
                    Image(systemName: "photo").foregroundStyle(SocPalette.label)
                }
            }
            .frame(width: 96, height: 130)
            .clipped()

            if let badge {
                Text(badge)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color(red: 0.9, green: 0.87, blue: 0.79))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.65)))
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isVideo {
                Image(systemName: "play.fill")
                    .font(.system(size: 10)).foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.black.opacity(0.55)))
                    .padding(6)
            }
            if !caption.isEmpty {
                Text(caption)
                    .font(.system(size: 10)).foregroundStyle(.white)
                    .lineLimit(2)
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.55))
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(width: 96, height: 130)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(ring, lineWidth: ringWidth)
        )
    }

    // MARK: Shared history (Telegram "shared media")

    /// Bottom-of-profile shared-history block. Hides itself when you've
    /// never had a direct 1:1 chat with this user. Tapping a row / file /
    /// message opens that conversation; a photo opens the zoomable viewer;
    /// a link opens the in-app browser.
    private func sharedHistorySection(_ p: PublicProfile) -> some View {
        SharedHistorySection(userId: p.id) { convoId in
            if let router { router.push(ConversationView(conversationId: convoId)) }
            else { openedConversation = Conversation(id: convoId) }
        }
    }

    // MARK: Channels

    @ViewBuilder
    private func channelsSection(_ p: PublicProfile) -> some View {
        if !p.channels.isEmpty {
            let total = p.channels.reduce(0) { $0 + $1.subscribersCount }
            section(title: t("userProfile.channelsTitle", "КАНАЛЫ"), right: "\(total) \(t("userProfile.subscribersWord", "подписчиков"))") {
                VStack(spacing: 0) {
                    ForEach(Array(p.channels.enumerated()), id: \.element.id) { idx, c in
                        NavigationLink {
                            ChannelView(slug: c.slug)
                        } label: {
                            HStack(spacing: 12) {
                                channelAvatar(c)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Text(c.title)
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundStyle(SocPalette.value)
                                            .lineLimit(1)
                                        if c.isVerified { SocVerifiedTick(tier: .verified, size: 12) }
                                    }
                                    Text("\(c.subscribersCount) \(t("userProfile.subscribersWord", "подписчиков"))")
                                        .font(.caption).foregroundStyle(SocPalette.label)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        if idx < p.channels.count - 1 {
                            Rectangle().fill(SocPalette.divider).frame(height: 0.5)
                                .padding(.leading, 14)
                        }
                    }
                }
            }
        }
    }

    private func channelAvatar(_ c: PublicChannelSummary) -> some View {
        ZStack {
            Color(red: 1.0, green: 0.55, blue: 0.38)
            if let url = c.avatarURL {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
            } else {
                Text(String(c.title.prefix(1)).uppercased())
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(Circle())
    }

    // MARK: Info card

    private func infoCard(_ p: PublicProfile) -> some View {
        section(title: nil, right: nil) {
            VStack(spacing: 0) {
                infoRow(label: t("userProfile.usernameLabel", "Имя пользователя"), copy: "@\(p.username)") {
                    Text("@\(p.username)")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(SocPalette.link)
                }
                if !p.bio.isEmpty {
                    divider
                    infoRow(label: t("volunteer.bioLabel", "О себе"), copy: p.bio) {
                        Text(p.bio)
                            .font(.system(size: 16))
                            .foregroundStyle(SocPalette.value)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !p.city.isEmpty {
                    divider
                    infoRow(label: t("create.cityLabel", "Город")) {
                        Text(p.city).font(.system(size: 15)).foregroundStyle(SocPalette.value)
                    }
                }
                if let joined = p.dateJoined {
                    divider
                    infoRow(label: t("userProfile.joinedSince", "В сети с")) {
                        Text(joined.socJoined).font(.system(size: 15)).foregroundStyle(SocPalette.value)
                    }
                }
            }
        }
    }

    private func infoRow<Content: View>(label: String, copy: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 13)).foregroundStyle(SocPalette.label)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture {
            guard let copy, !copy.isEmpty else { return }
            UIPasteboard.general.string = copy
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation { copiedToast = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation { copiedToast = false } }
        }
    }

    private var divider: some View {
        Rectangle().fill(SocPalette.divider).frame(height: 0.5)
    }

    // MARK: Section shell

    private func section<Content: View>(title: String?, right: String?,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if title != nil || right != nil {
                HStack {
                    if let title { Text(title).font(.caption).foregroundStyle(SocPalette.label) }
                    Spacer()
                    if let right { Text(right).font(.caption).foregroundStyle(SocPalette.label) }
                }
                .padding(.horizontal, 28)
            }
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(SocPalette.cardBG))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 12)
        }
        .padding(.top, 22)
    }
}

/// Tier banner spec (CEO / Developer / Verified). Premium intentionally
/// has no banner — it shows only the gold tick next to the name.
private struct TierBannerSpec {
    let titleKey: String
    let title: String
    let subtitleKey: String
    let subtitle: String
    let emoji: String
    let colors: [Color]

    static func spec(for tier: VerifiedTier) -> TierBannerSpec? {
        switch tier {
        case .ceo:
            return .init(titleKey: "userProfile.tierCeoTitle", title: "Основатель",
                         subtitleKey: "userProfile.tierTeam", subtitle: "Команда Zoojoy", emoji: "👑",
                         colors: [Color(red: 1, green: 0.84, blue: 0), Color(red: 0.85, green: 0.46, blue: 0.04)])
        case .developer:
            return .init(titleKey: "userProfile.tierDeveloperTitle", title: "Разработчик",
                         subtitleKey: "userProfile.tierTeam", subtitle: "Команда Zoojoy", emoji: "💻",
                         colors: [Color(red: 0.06, green: 0.72, blue: 0.51), Color(red: 0.02, green: 0.59, blue: 0.41)])
        case .verified:
            return .init(titleKey: "publicProfile.verifiedSubtitle", title: "Проверенный аккаунт",
                         subtitleKey: "userProfile.tierVerifiedSubtitle", subtitle: "Подтверждён Zoojoy", emoji: "✓",
                         colors: [Color(red: 0.13, green: 0.62, blue: 0.85), Color(red: 0.12, green: 0.5, blue: 0.67)])
        default:
            return nil
        }
    }
}

/// Identifiable wrapper so a non-empty set of story bundles can drive a
/// single `.fullScreenCover(item:)` on the public-profile screen.
private struct StoryBundlesBox: Identifiable {
    let id = UUID()
    let bundles: [StoryBundle]
}

/// One activity tile in the public-profile stats row.
private struct StatTile: Identifiable {
    let value: Int
    let caption: String
    let symbol: String
    let tint: Color
    var id: String { caption }
}
