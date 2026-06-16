import SwiftUI

/// Shared UI helpers for the Directory + Articles domains. All `Dir`-
/// prefixed so they never clash with the app-wide accent or other
/// feature modules.

extension Color {
    /// Directory coral accent — matches the RN `#FF6B6B`.
    static let dirCoral = Color(red: 1.0, green: 0x6B / 255, blue: 0x6B / 255)
    /// Warm secondary text — the RN `#8B7E74`.
    static let dirWarm = Color(red: 0x8B / 255, green: 0x7E / 255, blue: 0x74 / 255)
    /// Red emergency accent — the RN `#dc2626`.
    static let dirEmergency = Color(red: 0xDC / 255, green: 0x26 / 255, blue: 0x26 / 255)
}

/// Blue verification check, the SwiftUI stand-in for the RN `<VerifiedTick>`.
struct DirVerifiedTick: View {
    var size: CGFloat = 14
    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .font(.system(size: size))
            .foregroundStyle(Color(red: 0x37 / 255, green: 0x9B / 255, blue: 0xFF / 255))
    }
}

/// Square logo thumbnail — image when present, else the entry initial on
/// a coral tint. Used in directory cards and the detail identity card.
struct DirLogo: View {
    let url: String?
    let initial: String
    var size: CGFloat = 48
    var corner: CGFloat = 12

    var body: some View {
        Group {
            if let url, let parsed = URL(string: url), !url.isEmpty {
                Color.dirCoral.opacity(0.14)
                    .overlay {
                        AsyncImage(url: parsed) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                placeholder
                            }
                        }
                    }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            Color.dirCoral.opacity(0.14)
            Text(initial.isEmpty ? "?" : initial)
                .font(.system(size: size * 0.42, weight: .black))
                .foregroundStyle(Color.dirCoral)
        }
        .frame(width: size, height: size)
    }
}

/// Small uppercase section header used on the entry-detail screen.
struct DirSectionEyebrow: View {
    let icon: String
    let label: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Color.dirCoral)
            Text(label)
                .font(.system(size: 10, weight: .black))
                .textCase(.uppercase)
                .kerning(1.2)
                .foregroundStyle(.secondary)
        }
    }
}

/// Standard empty-state block (icon + title + optional subtitle) used by
/// the directory / article list screens.
struct DirEmptyState: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var tint: Color = .dirCoral

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                tint.opacity(0.10)
                Image(systemName: icon).font(.system(size: 24)).foregroundStyle(tint)
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            Text(title)
                .font(.system(size: 16, weight: .black))
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

/// Cold-load placeholder for one directory / clinic card — logo square
/// plus name / city / description lines. Wrap a column of these in
/// `.shimmering()` and show it instead of a spinner on a cache-cold load.
var dirCardSkeleton: some View {
    HStack(alignment: .top, spacing: 12) {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(.systemGray5)).frame(width: 48, height: 48)
        VStack(alignment: .leading, spacing: 7) {
            SkeletonBar(width: 140, height: 14)
            SkeletonBar(width: 80, height: 11)
            SkeletonBar(height: 11)
            SkeletonBar(width: 180, height: 11)
        }
        Spacer(minLength: 0)
    }
    .padding(12)
    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.dirCoral.opacity(0.12), lineWidth: 1))
}

/// Renders an article's HTML body into an `AttributedString`. Uses the
/// system NSAttributedString HTML importer (no WebView). On failure it
/// strips tags into readable plain text so the reader never goes blank.
enum DirHTML {
    static func attributed(_ html: String) -> AttributedString {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return AttributedString("") }
        if let data = trimmed.data(using: .utf8) {
            let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue,
            ]
            if let ns = try? NSAttributedString(data: data, options: options, documentAttributes: nil) {
                var out = AttributedString(ns)
                // The HTML importer bakes in tiny Times-ish fonts and hard
                // colors; clear them so SwiftUI applies the readable body
                // font + adaptive foreground (works in dark mode).
                out.font = .system(size: 16)
                out.foregroundColor = .primary
                return out
            }
        }
        return AttributedString(plainText(from: trimmed))
    }

    /// Crude tag-strip fallback — collapses tags + decodes a few common
    /// entities so a failed HTML parse still reads as prose.
    static func plainText(from html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "<br>", with: "\n")
        s = s.replacingOccurrences(of: "<br/>", with: "\n")
        s = s.replacingOccurrences(of: "<br />", with: "\n")
        s = s.replacingOccurrences(of: "</p>", with: "\n\n")
        s = s.replacingOccurrences(of: "</h2>", with: "\n\n")
        s = s.replacingOccurrences(of: "</h3>", with: "\n\n")
        s = s.replacingOccurrences(of: "</li>", with: "\n")
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">",
                        "&quot;": "\"", "&#39;": "'", "&laquo;": "«", "&raquo;": "»",
                        "&mdash;": "—", "&ndash;": "–"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        return s
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// "5 мин · 1 240 просмотров" meta line shared by article card + reader.
@MainActor
func dirArticleMeta(readMinutes: Int, viewCount: Int) -> String {
    let views = pluralRu(viewCount,
                         t("directory.article.views.one", "просмотр"),
                         t("directory.article.views.few", "просмотра"),
                         t("directory.article.views.many", "просмотров"))
    return "\(readMinutes) \(t("directory.article.minutesShort", "мин")) · \(viewCount) \(views)"
}

/// Opens a URL via the system handler (Safari / Telegram / phone dialer).
@MainActor
func dirOpen(_ urlString: String) {
    let trimmed = urlString.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return }
    UIApplication.shared.open(url)
}

/// `tel:` dialer for a phone number.
@MainActor
func dirCall(_ number: String) {
    let cleaned = number.filter { $0.isNumber || $0 == "+" }
    guard let url = URL(string: "tel:\(cleaned)") else { return }
    UIApplication.shared.open(url)
}
