import SwiftUI

/// App-wide catalog of moderator-uploaded animated emojis, keyed by their base
/// emoji character. Fetched once and shared, so a chat bubble can swap a plain
/// sent emoji (e.g. 🐶) for its animated GIF — the same catalog the composer's
/// «animated» tab offers. Telegram-style: send an ordinary emoji that has an
/// animated counterpart and it plays in the thread.
@MainActor
final class AnimatedEmojiStore: ObservableObject {
    static let shared = AnimatedEmojiStore()

    @Published private(set) var byEmoji: [String: URL] = [:]
    private var loading = false
    private var loaded = false

    private init() {}

    /// Fetch the catalog once (idempotent). Safe to call from every chat open.
    func loadIfNeeded() async {
        guard !loaded, !loading else { return }
        loading = true
        defer { loading = false }
        guard let list = try? await ChatAPI.fetchAnimatedEmojis() else { return }
        var map: [String: URL] = [:]
        for ae in list { if let u = ae.gifURL { map[ae.emoji] = u } }
        byEmoji = map
        loaded = true
    }

    /// The animated GIF for an emoji character, if one exists.
    func url(for emoji: String) -> URL? { byEmoji[emoji] }
}

extension Character {
    /// True for emoji glyphs (incl. variation-selector sequences like ❤️ and
    /// ZWJ/flag/skin-tone sequences) but NOT for plain digits/`#`/`*`.
    var isEmoji: Bool {
        unicodeScalars.contains { $0.properties.isEmojiPresentation }
            || (unicodeScalars.count > 1 && unicodeScalars.first?.properties.isEmoji == true)
    }
}

extension String {
    /// If the message is nothing but 1–3 emoji (Telegram's "jumbo" threshold),
    /// returns them as individual strings; otherwise nil.
    var jumboEmojiRun: [String]? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let chars = Array(trimmed)
        guard chars.count <= 3, chars.allSatisfy({ $0.isEmoji }) else { return nil }
        return chars.map(String.init)
    }
}
