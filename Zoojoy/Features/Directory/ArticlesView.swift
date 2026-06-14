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
        loading = true
        error = nil
        do {
            let res = try await ArticlesAPI.list(
                category: selectedCategory.isEmpty ? nil : selectedCategory,
                lang: lang
            )
            items = res.items
            categories = res.categories
        } catch {
            self.error = zjErrorMessage(error)
        }
        loading = false
    }

    func select(_ key: String) async {
        selectedCategory = key
        await load()
    }
}

/// Articles (blog) list — category chips + cover cards. Public entry
/// point for the Articles domain.
struct ArticlesView: View {
    @StateObject private var model = ArticlesViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                chips
                content
            }
            .navigationTitle("Гайды")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: String.self) { slug in
                ArticleView(slug: slug)
            }
        }
        .task { if model.items.isEmpty { await model.load() } }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(key: "", label: "Все")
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
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.error, model.items.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }
        } else if model.items.isEmpty {
            VStack {
                Spacer()
                DirEmptyState(icon: "book", title: "Пока нет статей")
                Spacer()
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(model.items) { item in
                        NavigationLink(value: item.slug) {
                            ArticleCardCell(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 32)
            }
            .refreshable { await model.load() }
        }
    }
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
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color(red: 1.0, green: 0xE0 / 255, blue: 0xD0 / 255)
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipped()
        } else {
            Color(red: 1.0, green: 0xE0 / 255, blue: 0xD0 / 255)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
        }
    }
}
