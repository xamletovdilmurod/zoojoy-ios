import SwiftUI

@MainActor
final class AdminEmojiViewModel: ObservableObject {
    @Published var emojis: [AdminEmoji] = []
    @Published var loading = false
    @Published var error: String?

    private let cacheKey = "admin.emojis"

    func load() async {
        loading = true; error = nil
        if emojis.isEmpty, let cached: [AdminEmoji] = ResponseCache.shared.list(for: cacheKey) {
            emojis = cached
        }
        do { emojis = try await AdminAPI.listAnimatedEmojis(cacheKey: cacheKey) }
        catch { if emojis.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }
}

/// Animated-emoji gallery. The `GET /emojis/` set is the moderator-
/// uploaded AnimatedEmoji registry surfaced in the chat picker. The RN
/// `emojis.ts` only reads this set (uploads are done from Django admin),
/// so this screen is a read-only review of what's currently live.
struct AdminEmojiView: View {
    @StateObject private var model = AdminEmojiViewModel()
    @State private var adminLink: URL?

    private let grid = [GridItem(.adaptive(minimum: 84), spacing: 12)]

    var body: some View {
        Group {
            if model.loading && model.emojis.isEmpty {
                ScrollView {
                    LazyVGrid(columns: grid, spacing: 12) {
                        ForEach(0..<12, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 14)
                                .fill(Color(.systemGray5))
                                .frame(width: 84, height: 84)
                        }
                    }
                    .padding()
                    .shimmering()
                }
            } else if let error = model.error, model.emojis.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if model.emojis.isEmpty {
                AdmEmpty(title: t("admin.emoji.empty", "Анимированных эмодзи пока нет"), systemImage: "sparkles")
            } else {
                ScrollView {
                    LazyVGrid(columns: grid, spacing: 12) {
                        ForEach(model.emojis) { emoji in
                            VStack(spacing: 4) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14).fill(Color(.tertiarySystemFill))
                                    AsyncImage(url: emoji.imageURL) { $0.resizable().scaledToFit() } placeholder: {
                                        Text(emoji.emoji).font(.largeTitle)
                                    }
                                    .frame(width: 64, height: 64)
                                }
                                .frame(width: 84, height: 84)
                                Text(emoji.emoji).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .padding()

                    Button {
                        adminLink = URL(string: "https://www.zoojoy.uz/admin/stickers/animatedemoji/")
                    } label: {
                        Label(t("admin.emoji.uploadViaWeb", "Загрузить через веб-админку"), systemImage: "arrow.up.forward.app")
                            .font(.footnote)
                    }
                    .buttonStyle(.bordered)
                    .padding(.bottom)
                }
                .zjScreen()
            }
        }
        .navigationTitle(t("admin.emoji.title", "Эмодзи"))
        .navigationBarTitleDisplayMode(.inline)
        .inAppBrowser(url: $adminLink)
        .task { if model.emojis.isEmpty { await model.load() } }
        .refreshable { await model.load() }
    }
}
