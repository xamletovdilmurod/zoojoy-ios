import SwiftUI

@MainActor
final class ArticlesViewModel: ObservableObject {
    @Published var items: [ArticleCard] = []
    @Published var categories: [ArticleCategory] = []
    @Published var selectedCategory = ""
    @Published var loading = false
    @Published var error: String?

    /// RU app — articles are requested in Russian.
    private let lang = "ru"

    func load() async {
        withAnimation(.easeInOut(duration: 0.3)) {
            loading = true
            error = nil
        }
        // Instant paint from the cached envelope for this category chip.
        if items.isEmpty,
           let cached: ArticleListResponse = ResponseCache.shared.object(
               for: ArticlesAPI.listCacheKey(category: selectedCategory.isEmpty ? nil : selectedCategory)) {
            withAnimation(.easeInOut(duration: 0.3)) {
                items = cached.items
            }
            if categories.isEmpty { categories = cached.categories }
        }
        do {
            let res = try await ArticlesAPI.list(
                category: selectedCategory.isEmpty ? nil : selectedCategory,
                lang: lang
            )
            withAnimation(.easeInOut(duration: 0.3)) {
                items = res.items
            }
            categories = res.categories
        } catch {
            if items.isEmpty {
                withAnimation(.easeInOut(duration: 0.3)) { self.error = zjErrorMessage(error) }
            }
        }
        withAnimation(.easeInOut(duration: 0.3)) { loading = false }
    }

    func select(_ key: String) async {
        guard key != selectedCategory else { return }
        selectedCategory = key
        // Clear the previous chip's rows so the new chip can paint from its
        // own cache (or a skeleton) rather than showing stale items.
        withAnimation(.easeInOut(duration: 0.3)) {
            items = []
        }
        error = nil
        await load()
    }
}

/// Articles (blog) list — category chips + cover cards. Public entry
/// point for the Articles domain.
struct ArticlesView: View {
    @StateObject private var model = ArticlesViewModel()
    @Namespace private var heroNS

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                chips
                content
            }
            .navigationTitle(t("articles.title", "Гайды"))
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: String.self) { slug in
                ArticleView(slug: slug)
                    .zoomTarget(id: slug, in: heroNS)
            }
        }
        .task { if model.items.isEmpty { await model.load() } }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(key: "", label: t("catalog.all", "Все"))
                ForEach(model.categories) { c in
                    chip(key: c.key, label: c.label)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .frame(maxHeight: 56)
    }

    private func chip(key: String, label: String) -> some View {
        let active = key == model.selectedCategory
        return Button { Task { await model.select(key) } } label: {
            Text(label)
                .font(.system(size: 12.5, weight: .heavy))
                .foregroundStyle(active ? Color.white : Color.primary)
                .padding(.horizontal, 14).frame(height: 34)
                .background(active ? Color.dirCoral : Color(.secondarySystemGroupedBackground), in: Capsule())
                .overlay(Capsule().stroke(active ? Color.dirCoral : Color.primary.opacity(0.1), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var content: some View {
        if model.loading && model.items.isEmpty {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(0..<4, id: \.self) { _ in articleCardSkeleton }
                }
                .padding(.horizontal, 16).padding(.top, 6)
                .shimmering()
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        } else if let error = model.error, model.items.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }
                .transition(.opacity)
        } else if model.items.isEmpty {
            VStack {
                Spacer()
                DirEmptyState(icon: "book", title: t("articles.empty", "Пока нет статей"))
                Spacer()
            }
            .transition(.opacity)
        } else {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(model.items) { item in
                        NavigationLink(value: item.slug) {
                            ArticleCardCell(item: item)
                        }
                        .buttonStyle(.plain)
                        .zoomSource(id: item.slug, in: heroNS)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 32)
            }
            .refreshable { await model.load() }
            .transition(.opacity)
        }
    }
}

/// Cold-load placeholder mirroring `ArticleCardCell` — 16:9 cover band
/// plus eyebrow / title / summary / meta lines.
private var articleCardSkeleton: some View {
    VStack(alignment: .leading, spacing: 0) {
        Color(.systemGray5)
            .frame(maxWidth: .infinity)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
        VStack(alignment: .leading, spacing: 8) {
            SkeletonBar(width: 80, height: 10)
            SkeletonBar(height: 16)
            SkeletonBar(width: 220, height: 16)
            SkeletonBar(width: 120, height: 11)
        }
        .padding(14)
    }
    .background(Color(.secondarySystemGroupedBackground))
    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.dirCoral.opacity(0.1), lineWidth: 1))
}

/// One article cover card in the list.
struct ArticleCardCell: View {
    let item: ArticleCard

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            cover
            VStack(alignment: .leading, spacing: 4) {
                Text(item.categoryLabel)
                    .font(.system(size: 10.5, weight: .black))
                    .textCase(.uppercase).kerning(1.4)
                    .foregroundStyle(Color.dirCoral)
                Text(item.title)
                    .font(.system(size: 16.5, weight: .black))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if !item.summary.isEmpty {
                    Text(item.summary)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                Text(dirArticleMeta(readMinutes: item.readMinutes, viewCount: item.viewCount))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .padding(14)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.dirCoral.opacity(0.1), lineWidth: 1))
    }

    @ViewBuilder private var cover: some View {
        if let urlString = item.coverUrl, let url = URL(string: urlString), !urlString.isEmpty {
            Color(red: 1.0, green: 0xE0 / 255, blue: 0xD0 / 255)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Color(red: 1.0, green: 0xE0 / 255, blue: 0xD0 / 255)
                        }
                    }
                }
                .clipped()
        } else {
            Color(red: 1.0, green: 0xE0 / 255, blue: 0xD0 / 255)
                .frame(maxWidth: .infinity)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
        }
    }
}
