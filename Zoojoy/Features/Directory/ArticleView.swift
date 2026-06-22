import SwiftUI

@MainActor
final class ArticleViewModel: ObservableObject {
    @Published var article: ArticleDetail?
    @Published var body: AttributedString = AttributedString("")
    @Published var loading = false
    @Published var error: String?

    let slug: String
    private let lang = "ru"

    init(slug: String) { self.slug = slug }

    func load() async {
        loading = true
        error = nil
        if article == nil,
           let cached: ArticleDetail = ResponseCache.shared.object(
               for: ArticlesAPI.detailCacheKey(slug: slug)) {
            article = cached
            body = DirHTML.attributed(cached.bodyHtml)
        }
        do {
            let detail = try await ArticlesAPI.get(slug: slug, lang: lang)
            article = detail
            // HTML → AttributedString off the main run loop is fine here;
            // the importer is fast for article-sized bodies.
            body = DirHTML.attributed(detail.bodyHtml)
        } catch {
            if article == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Article reader — header, cover, HTML body rendered as AttributedString
/// (no WebView), optional source link, share. Public entry point:
/// `ArticleView(slug:)`.
struct ArticleView: View {
    @StateObject private var model: ArticleViewModel

    init(slug: String) {
        _model = StateObject(wrappedValue: ArticleViewModel(slug: slug))
    }

    var body: some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let article = model.article {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: URL(string: article.shareURL) ?? URL(string: "https://www.zoojoy.uz")!,
                                  message: Text(article.title)) {
                            Image(systemName: "square.and.arrow.up").foregroundStyle(Color.dirCoral)
                        }
                    }
                }
            }
            .task { if model.article == nil { await model.load() } }
    }

    @ViewBuilder private var content: some View {
        Group {
        if let article = model.article {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(article.categoryLabel)
                        .font(.system(size: 11, weight: .black))
                        .textCase(.uppercase).kerning(1.5)
                        .foregroundStyle(Color.dirCoral)
                        .padding(.bottom, 6)

                    Text(article.title)
                        .font(.system(size: 26, weight: .black))
                        .foregroundStyle(.primary)
                        .padding(.bottom, 10)

                    if !article.summary.isEmpty {
                        Text(article.summary)
                            .font(.system(size: 15.5))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 14)
                    }

                    meta(article)

                    cover(article)

                    Text(model.body)
                        .font(.system(size: 16))
                        .lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)

                    if let source = article.sourceUrl, !source.isEmpty {
                        sourceLink(source)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .padding(.bottom, 28)
            }
        } else if let error = model.error {
            LoadFailureView(message: error) { Task { await model.load() } }
        } else {
            skeleton
        }
        }
        .zjScreen()
    }

    /// Cold-load placeholder — eyebrow → title → summary → author/meta →
    /// 16:9 cover → body lines, matching the loaded reader layout.
    private var skeleton: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SkeletonBar(width: 110, height: 11)
                SkeletonBar(height: 26)
                SkeletonBar(width: 220, height: 26)
                SkeletonBar(width: 260, height: 15)
                HStack(spacing: 8) {
                    Circle().fill(Color(.systemGray5)).frame(width: 30, height: 30)
                    SkeletonBar(width: 130, height: 12)
                }
                Color(.systemGray5)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                ForEach(0..<6, id: \.self) { _ in SkeletonBar(height: 14) }
                SkeletonBar(width: 200, height: 14)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .shimmering()
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private func meta(_ article: ArticleDetail) -> some View {
        HStack(spacing: 8) {
            if let author = article.authorName, !author.isEmpty {
                ZStack {
                    Circle().fill(Color.dirCoral)
                    Text(String(author.prefix(1)).uppercased())
                        .font(.system(size: 13, weight: .black)).foregroundStyle(.white)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(author).font(.system(size: 12, weight: .heavy))
                    Text(t("article.author", "Автор")).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
            Text(dirArticleMeta(readMinutes: article.readMinutes, viewCount: article.viewCount))
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .padding(.bottom, 16)
    }

    @ViewBuilder private func cover(_ article: ArticleDetail) -> some View {
        if let urlString = article.coverUrl, let url = URL(string: urlString), !urlString.isEmpty {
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
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.bottom, 18)
        }
    }

    private func sourceLink(_ source: String) -> some View {
        Button { dirOpen(source) } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.up.right.square").font(.system(size: 16)).foregroundStyle(Color.dirCoral)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("article.source", "Источник")).font(.system(size: 13, weight: .heavy)).foregroundStyle(.primary)
                    Text(source).font(.system(size: 12)).foregroundStyle(Color.dirCoral).lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.dirCoral.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.top, 18)
    }
}
