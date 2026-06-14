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
        do {
            let stories = try await StoriesAPI.listStories()
            var grouped = StoriesAPI.bundle(stories)
            if let myId, let idx = grouped.firstIndex(where: { $0.author.id == myId }), idx > 0 {
                let mine = grouped.remove(at: idx)
                grouped.insert(mine, at: 0)
            }
            bundles = grouped
        } catch {
            self.error = zjErrorMessage(error)
        }
        loading = false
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

    /// Hide the leading "+ Создать" cell (e.g. on a read-only surface).
    var hideCreate = false
    /// Pre-anchor any new story to this animal when the rail lives on
    /// an animal / shelter page.
    var anchorAnimalId: Int? = nil

    @State private var openBundleIndex: Int?
    @State private var showComposer = false

    private var myId: Int? {
        if case let .signedIn(user) = auth.phase { return user.id }
        return nil
    }

    var body: some View {
        Group {
            if model.loading && model.bundles.isEmpty && hideCreate {
                ProgressView().tint(storyCoral).padding(.vertical, 12)
            } else if model.bundles.isEmpty && hideCreate {
                EmptyView()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        if !hideCreate {
                            StoryCreateCell { showComposer = true }
                        }
                        ForEach(Array(model.bundles.enumerated()), id: \.element.id) { index, bundle in
                            StoryRingCell(bundle: bundle, isMine: bundle.author.id == myId) {
                                openBundleIndex = index
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
        }
        .task { if model.bundles.isEmpty { await model.load(myId: myId) } }
        .fullScreenCover(item: Binding(
            get: { openBundleIndex.map { StoryRailSelection(index: $0) } },
            set: { openBundleIndex = $0?.index }
        )) { selection in
            StoryViewerView(bundles: model.bundles, initialBundleIndex: selection.index) {
                openBundleIndex = nil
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

/// `fullScreenCover(item:)` needs an Identifiable selection wrapper.
private struct StoryRailSelection: Identifiable {
    let index: Int
    var id: Int { index }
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
                Text("Создать")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 64)
        }
        .buttonStyle(.plain)
    }
}

private struct StoryRingCell: View {
    let bundle: StoryBundle
    let isMine: Bool
    let action: () -> Void

    @State private var pulse = false

    private var seen: Bool { bundle.allSeen }
    private var ringColors: [Color] {
        seen ? [Color(hex: 0xD7CDB8), Color(hex: 0xD7CDB8)]
             : storyRingGradient(bundle.primary?.kind ?? .update)
    }

    var body: some View {
        Button(action: action) {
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

                Text(isMine ? "Вы" : bundle.author.name)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 60)
            }
            .frame(width: 64)
        }
        .buttonStyle(.plain)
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
