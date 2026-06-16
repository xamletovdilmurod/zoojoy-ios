import SwiftUI

/// Domain-local helpers for Stories. All `Story`-prefixed per the
/// contract so they never collide with the shared Animals helpers
/// (`PetAsyncImage`, `pluralRu`, `zjErrorMessage`, …), which are
/// reused as-is.

/// Coral accent used across the rail + viewer chrome.
let storyCoral = Color(red: 1.0, green: 0.42, blue: 0.42)

/// Quick-react emoji row, matching the RN `QUICK_REACTS`.
let storyQuickReacts = ["❤️", "🐾", "🌿", "👏", "😮", "🥹"]

/// Per-kind ring gradient (start → end), matching RN `KIND_RING`.
func storyRingGradient(_ kind: StoryKind) -> [Color] {
    switch kind {
    case .update:   return [Color(hex: 0xFF8C61), Color(hex: 0xFF6B6B)]
    case .adoption: return [Color(hex: 0x34D399), Color(hex: 0x06FFA5)]
    case .memory:   return [Color(hex: 0x5CC8FF), Color(hex: 0x1480E2)]
    case .help:     return [Color(hex: 0xFFD60A), Color(hex: 0xF59E0B)]
    }
}

/// "только что" / "5 мин назад" / "3 ч назад" / "2 д назад".
@MainActor
func storyRelTime(_ date: Date) -> String {
    let sec = max(0, Int(Date().timeIntervalSince(date)))
    if sec < 60 { return t("notifications.justNow", "только что") }
    if sec < 3600 { return "\(sec / 60) " + t("stories.time.minAgo", "мин назад") }
    if sec < 86400 { return "\(sec / 3600) " + t("stories.time.hourAgo", "ч назад") }
    return "\(sec / 86400) " + t("stories.time.dayAgo", "д назад")
}

/// "1 просмотр" / "2 просмотра" / "5 просмотров".
@MainActor
func storyViewsLabel(_ n: Int) -> String {
    "\(n) " + pluralRu(
        n,
        t("stories.views.one", "просмотр"),
        t("stories.views.few", "просмотра"),
        t("stories.views.many", "просмотров")
    )
}

/// "1 голос" / "2 голоса" / "5 голосов".
@MainActor
func storyVotesLabel(_ n: Int) -> String {
    "\(n) " + pluralRu(
        n,
        t("stories.votes.one", "голос"),
        t("stories.votes.few", "голоса"),
        t("stories.votes.many", "голосов")
    )
}

/// Circular author avatar with the coral-initial placeholder fallback,
/// reused by the rail cell, the viewer header, and the viewers sheet.
struct StoryAvatar: View {
    let url: URL?
    let initial: String
    var size: CGFloat = 60
    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    placeholder
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var placeholder: some View {
        ZStack {
            Color(hex: 0xFFE0D0)
            Text(initial)
                .font(.system(size: size * 0.34, weight: .bold))
                .foregroundStyle(storyCoral)
        }
    }
}

extension Color {
    /// 0xRRGGBB literal initializer for the kind gradients.
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
