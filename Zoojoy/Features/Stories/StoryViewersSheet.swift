import SwiftUI

@MainActor
final class StoryViewersViewModel: ObservableObject {
    @Published var data: StoryViewersResponse?
    @Published var loading = false
    @Published var error: String?

    func load(storyId: Int) async {
        loading = true
        error = nil
        do {
            data = try await StoriesAPI.fetchViewers(storyId: storyId)
        } catch {
            self.error = zjErrorMessage(error)
        }
        loading = false
    }
}

/// Owner-only "Кто посмотрел" bottom sheet — view count, reaction
/// buckets with avatar piles, and the per-viewer list.
struct StoryViewersSheet: View {
    let storyId: Int
    @StateObject private var model = StoryViewersViewModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.loading && model.data == nil {
                    StoryViewersSkeleton()
                } else if let error = model.error, model.data == nil {
                    LoadFailureView(message: error) { Task { await model.load(storyId: storyId) } }
                } else if let data = model.data {
                    content(data)
                } else {
                    EmptyView()
                }
            }
            .navigationTitle(t("stories.viewers.title", "Кто посмотрел"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("publicProfile.done", "Готово")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await model.load(storyId: storyId) }
    }

    private func content(_ data: StoryViewersResponse) -> some View {
        List {
            Section {
                HStack(spacing: 16) {
                    statTile(value: data.viewsCount, label: storyViewsLabel(data.viewsCount), icon: "eye")
                    statTile(value: data.reactionsCount,
                             label: pluralRu(data.reactionsCount,
                                             t("stories.viewers.reaction.one", "реакция"),
                                             t("stories.viewers.reaction.few", "реакции"),
                                             t("stories.viewers.reaction.many", "реакций")),
                             icon: "heart")
                }
                .frame(maxWidth: .infinity)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }

            if !data.reactions.isEmpty {
                Section(t("stories.viewers.reactions", "Реакции")) {
                    ForEach(data.reactions) { bucket in
                        HStack(spacing: 10) {
                            Text(bucket.emoji).font(.system(size: 22))
                            Text("\(bucket.count)")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            avatarPile(bucket.avatars)
                        }
                    }
                }
            }

            Section(t("stories.viewers.views", "Просмотры")) {
                if data.viewers.isEmpty {
                    Text(t("stories.viewers.empty", "Пока никто не посмотрел."))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(data.viewers) { viewer in
                        viewerRow(viewer)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func viewerRow(_ viewer: StoryViewer) -> some View {
        let row = HStack(spacing: 12) {
            StoryAvatar(url: viewer.avatarURL, initial: String(viewer.name.first ?? "?").uppercased(), size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(viewer.name).font(.subheadline.weight(.semibold))
                Text(storyRelTime(viewer.viewedAt))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let reaction = viewer.reaction {
                Text(reaction).font(.system(size: 18))
            }
        }
        if viewer.username.isEmpty {
            row
        } else {
            NavigationLink { UserProfileView(username: viewer.username) } label: { row }
                .buttonStyle(.plain)
        }
    }

    private func statTile(value: Int, label: String, icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.title3).foregroundStyle(storyCoral)
            Text("\(value)").font(.title2.weight(.bold))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func avatarPile(_ urls: [String]) -> some View {
        HStack(spacing: -10) {
            ForEach(Array(urls.prefix(6).enumerated()), id: \.offset) { _, raw in
                StoryAvatar(url: URL(string: raw), initial: "?", size: 26)
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
            }
        }
    }
}

/// Cold-load placeholder for the viewers sheet — two stat-tile blanks over
/// a list of shimmering viewer rows, matching the loaded layout's geometry.
private struct StoryViewersSkeleton: View {
    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 16) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(spacing: 6) {
                        Circle().fill(Color(.systemGray5)).frame(width: 26, height: 26)
                        SkeletonBar(width: 36, height: 18)
                        SkeletonBar(width: 64, height: 10)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            }
            .padding(.horizontal)
            .padding(.top, 12)

            SkeletonList(count: 6, style: .row)
            Spacer()
        }
        .shimmering()
        .accessibilityHidden(true)
    }
}
