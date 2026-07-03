import LinkPresentation
import SwiftUI

/// Telegram-style compact link preview under a chat message: the site's icon,
/// page title and host. Metadata comes from LinkPresentation and is cached
/// per-URL for the session so scrolling never re-fetches.
struct LinkPreviewCard: View {
    let url: URL
    var tint: Color = .pink
    let onTap: (URL) -> Void

    @State private var title: String?
    @State private var icon: UIImage?
    @State private var failed = false

    private static let cache = NSCache<NSURL, CachedMeta>()
    final class CachedMeta {
        let title: String?
        let icon: UIImage?
        init(title: String?, icon: UIImage?) { self.title = title; self.icon = icon }
    }

    var body: some View {
        if failed {
            EmptyView()
        } else {
            Button { onTap(url) } label: {
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(tint)
                        .frame(width: 3)
                    Group {
                        if let icon {
                            Image(uiImage: icon).resizable().scaledToFill()
                        } else {
                            Image(systemName: "globe")
                                .font(.system(size: 15))
                                .foregroundStyle(tint)
                        }
                    }
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title ?? url.host() ?? url.absoluteString)
                            .font(.caption.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(url.host() ?? "")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(6)
                .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .task(id: url) { await load() }
        }
    }

    private func load() async {
        if let hit = Self.cache.object(forKey: url as NSURL) {
            title = hit.title
            icon = hit.icon
            return
        }
        let provider = LPMetadataProvider()
        provider.timeout = 8
        do {
            let meta = try await provider.startFetchingMetadata(for: url)
            var image: UIImage?
            if let iconProvider = meta.iconProvider {
                image = await withCheckedContinuation { cont in
                    iconProvider.loadObject(ofClass: UIImage.self) { obj, _ in
                        cont.resume(returning: obj as? UIImage)
                    }
                }
            }
            let t = meta.title
            await MainActor.run {
                title = t
                icon = image
                Self.cache.setObject(CachedMeta(title: t, icon: image), forKey: url as NSURL)
            }
        } catch {
            await MainActor.run {
                // Keep a minimal host-only card rather than vanishing — the
                // link still deserves a tap target (Telegram does the same).
                if title == nil && url.host() == nil { failed = true }
                Self.cache.setObject(CachedMeta(title: nil, icon: nil), forKey: url as NSURL)
            }
        }
    }
}

/// First web URL inside a text, for deciding when to show a preview. Bare
/// domains ("zoojoy.uz") come out of the detector as http:// — App Transport
/// Security blocks plain HTTP fetches outright, so links are upgraded to
/// https (which is also what the in-app browser should open).
func firstLinkURL(in text: String) -> URL? {
    guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
    let range = NSRange(text.startIndex..., in: text)
    for match in detector.matches(in: text, options: [], range: range) {
        guard let url = match.url else { continue }
        if url.scheme == "https" { return url }
        if url.scheme == "http" {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.scheme = "https"
            return comps?.url ?? url
        }
    }
    return nil
}
