import SwiftUI

/// Loads + groups the flat `GET /stories/` feed into per-author
/// bundles for the rail and the viewer.
@MainActor
final class StoriesBarViewModel: ObservableObject {
    @Published var bundles: [StoryBundle] = []
    @Published var loading = false
    @Published var error: String?

    /// Hoist the current user's own bundle to the front, mirroring RN.
    func load(myId: Int?) async {
        loading = true
        error = nil
        // Cache-then-fresh: paint instantly from the persisted feed on a
        // cold launch (no spinner), then overwrite with the live fetch.
        if bundles.isEmpty, let cached = StoriesAPI.cachedStories() {
            bundles = grouped(cached, myId: myId)
        }
        do {
            let stories = try await StoriesAPI.listStories()
            bundles = grouped(stories, myId: myId)
        } catch {
            if bundles.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    /// Bundle the flat feed and hoist the viewer's own bundle to the front.
    private func grouped(_ stories: [Story], myId: Int?) -> [StoryBundle] {
        var grouped = StoriesAPI.bundle(stories)
        if let myId, let idx = grouped.firstIndex(where: { $0.author.id == myId }), idx > 0 {
            let mine = grouped.remove(at: idx)
            grouped.insert(mine, at: 0)
        }
        return grouped
    }
}

/// Horizontal rail of avatar rings — one cell per author with active
/// stories, plus a leading "+ Создать" cell. Tap a ring → full-screen
/// viewer; tap the create cell → the create-story flow.
///
/// Public entry view. Render at the top of a feed / chat list.
struct StoriesBarView: View {
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var model = StoriesBarViewModel()
    @ObservedObject private var uploadStore = StoryUploadStore.shared

    /// Hide the leading "+ Создать" cell (e.g. on a read-only surface).
    var hideCreate = false
    /// Pre-anchor any new story to this animal when the rail lives on
    /// an animal / shelter page.
    var anchorAnimalId: Int? = nil

    @State private var openSelection: StoryRailSelection?
    @State private var showComposer = false

    private var myId: Int? {
        if case let .signedIn(user) = auth.phase { return user.id }
        return nil
    }

    var body: some View {
        Group {
            if model.bundles.isEmpty && model.loading && hideCreate {
                StoriesRailSkeleton()
            } else if let error = model.error, model.bundles.isEmpty {
                StoriesRailErrorView(message: error) {
                    Task { await model.load(myId: myId) }
                }
                .transition(.opacity)
            } else if model.bundles.isEmpty && hideCreate {
                EmptyView()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        if !hideCreate {
                            StoryCreateCell { showComposer = true }
                        }
                        ForEach(uploadStore.uploads) { up in
                            StoryUploadingCell(upload: up,
                                               onRetry: { uploadStore.retry(up.id) },
                                               onCancel: { uploadStore.cancel(up.id) })
                        }
                        ForEach(Array(model.bundles.enumerated()), id: \.element.id) { index, bundle in
                            StoryRingCell(
                                bundle: bundle,
                                isMine: bundle.author.id == myId,
                                action: { openSelection = StoryRailSelection(index: index, peek: false) },
                                onLongPress: { openSelection = StoryRailSelection(index: index, peek: true) }
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
        }
        .task { if model.bundles.isEmpty { await model.load(myId: myId) } }
        .onChange(of: uploadStore.completedTick) { _, _ in Task { await model.load(myId: myId) } }
        .fullScreenCover(item: $openSelection) { selection in
            // No zoom transition on the cover — the navigation zoom transition
            // misbehaves on iOS 26 presentations (glitchy double-render of the
            // viewer chrome). Plain cover present.
            StoryViewerView(bundles: model.bundles, initialBundleIndex: selection.index, peekMode: selection.peek) {
                openSelection = nil
                Task { await model.load(myId: myId) }
            }
        }
        .fullScreenCover(isPresented: $showComposer) {
            StoryComposerView(anchorAnimalId: anchorAnimalId) {
                showComposer = false
                Task { await model.load(myId: myId) }
            }
        }
    }
}

/// Skeleton rail shown on a cold load with no cache — a row of shimmering
/// rings standing in for the avatars, matching the live rail's geometry.
private struct StoriesRailSkeleton: View {
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(0..<6, id: \.self) { _ in
                    VStack(spacing: 4) {
                        Circle()
                            .fill(Color(.systemGray5))
                            .frame(width: 64, height: 64)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color(.systemGray5))
                            .frame(width: 40, height: 9)
                    }
                    .frame(width: 64)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .shimmering()
        .accessibilityHidden(true)
    }
}

/// Compact inline error + retry affordance for the rail. Sized to the
/// rail's row height so a load failure shows something tappable instead
/// of a blank strip.
private struct StoriesRailErrorView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        Button(action: retry) {
            HStack(spacing: 8) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(storyCoral)
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .bold))
                    Text(t("chat.list.retry", "Повторить"))
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(storyCoral)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .pressable()
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

/// `fullScreenCover(item:)` needs an Identifiable selection wrapper.
/// `peek` flags a Telegram-style long-press open: the viewer skips the
/// /seen/ POST so the author never learns this user looked.
private struct StoryRailSelection: Identifiable {
    let index: Int
    let peek: Bool
    var id: String { "\(index)-\(peek)" }
}

// MARK: - Rail cells

private struct StoryCreateCell: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                        .foregroundStyle(storyCoral)
                        .background(Circle().fill(storyCoral.opacity(0.05)))
                        .frame(width: 60, height: 60)
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(storyCoral)
                }
                .frame(width: 64, height: 64)
                Text(t("stories.create", "Создать"))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 64)
        }
        .buttonStyle(.plain)
    }
}

/// Optimistic "uploading" cell shown on the rail while a story's multipart
/// POST streams. A green progress ring fills with the bytes-sent fraction
/// and a travelling green dot sweeps to signal the upload is alive. On
/// failure the cell dims, shows a retry glyph, and a tap re-fires the POST.
private struct StoryUploadingCell: View {
    let upload: StoryUploadStore.Upload
    let onRetry: () -> Void
    let onCancel: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false

    // Telegram "adoption-green" ring — reuse the adoption gradient.
    private var green: [Color] { storyRingGradient(.adoption) }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: 3)
                    .frame(width: 64, height: 64)
                Circle()
                    .trim(from: 0, to: max(0.04, upload.progress))
                    .stroke(LinearGradient(colors: green, startPoint: .topLeading, endPoint: .bottomTrailing),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: 64, height: 64)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.25), value: upload.progress)
                // The travelling green dot ("yashil dot aylanadi") — a
                // continuous sweep that signals the upload is alive.
                if !reduceMotion && !upload.failed {
                    Circle().fill(green.last ?? storyCoral)
                        .frame(width: 7, height: 7)
                        .offset(y: -32)
                        .rotationEffect(.degrees(spin ? 360 : 0))
                        .animation(.linear(duration: 1.0).repeatForever(autoreverses: false), value: spin)
                }
                StoryAvatar(url: upload.author.avatarURL, initial: upload.author.initial, size: 54)
                    .opacity(upload.failed ? 0.5 : 0.92)
                if upload.failed {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                    // Dismiss a stuck failed upload (tap the ✕ badge) so it
                    // never pins an undismissable cell on the rail.
                    Button(action: onCancel) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.white, .red)
                            .background(Circle().fill(Color(.systemBackground)).padding(2))
                    }
                    .buttonStyle(.plain)
                    .offset(x: 22, y: -22)
                }
            }
            .frame(width: 64, height: 64)
            .contentShape(Circle())
            .onTapGesture { if upload.failed { onRetry() } }
            Text(upload.failed ? t("stories.upload.failed", "Ошибка") : t("stories.upload.loading", "Загрузка…"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: 60)
        }
        .frame(width: 64)
        .onAppear { spin = true }
    }
}

private struct StoryRingCell: View {
    let bundle: StoryBundle
    let isMine: Bool
    let action: () -> Void
    /// Telegram-style peek: held-press opens the viewer without marking
    /// the stories seen. Optional — falls back to a normal open.
    var onLongPress: (() -> Void)? = nil

    @State private var pulse = false

    private var seen: Bool { bundle.allSeen }
    private var ringColors: [Color] {
        seen ? [Color(hex: 0xD7CDB8), Color(hex: 0xD7CDB8)]
             : storyRingGradient(bundle.primary?.kind ?? .update)
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: ringColors,
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 64, height: 64)
                Circle()
                    .fill(Color(.systemBackground))
                    .frame(width: seen ? 61 : 59, height: seen ? 61 : 59)
                StoryAvatar(url: bundle.author.avatarURL, initial: bundle.author.initial, size: 56)
                    .opacity(seen ? 0.78 : 1)

                // Multi-story dot cluster pinned to the bottom edge.
                if bundle.stories.count > 1 {
                    StoryDotCluster(count: bundle.stories.count)
                        .offset(y: 32)
                }
            }
            .frame(width: 64, height: 64)
            .scaleEffect(seen ? 1 : (pulse ? 1.03 : 1))
            .animation(seen ? nil : .easeInOut(duration: 0.7).repeatForever(autoreverses: true),
                       value: pulse)

            Text(isMine ? t("stories.youLabel", "Вы") : bundle.author.name)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: 60)
        }
        .frame(width: 64)
        .contentShape(Rectangle())
        // Tap and long-press are MUTUALLY EXCLUSIVE here. The old
        // Button(action:) + simultaneousGesture(LongPress) double-fired on a
        // held press (both `action` AND `onLongPress`), flipping `openSelection`
        // twice → the viewer cover dismissed + re-presented, overlapping two
        // chrome layers (doubled text). One tap gesture + one long-press fixes it.
        .onTapGesture { action() }
        .onLongPressGesture(minimumDuration: 0.28) { onLongPress?() ?? action() }
        .onAppear { if !seen { pulse = true } }
    }
}

private struct StoryDotCluster: View {
    let count: Int
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<min(count, 5), id: \.self) { _ in
                Circle().fill(storyCoral).frame(width: 4, height: 4)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(Color(.systemBackground)))
        .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
    }
}
