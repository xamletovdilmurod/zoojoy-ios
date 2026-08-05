import SwiftUI
import AVFoundation

/// Telegram-style photo/video ALBUM bubble: 2–10 media that share a
/// media_group_id, folded into one rounded mosaic with a single caption.
/// Layout uses the classic Telegram templates (2 side-by-side, 3 = big+2,
/// 4 = 2×2, 5–10 = 3-column grid); cells center-crop-fill and never stretch.
struct AlbumBubble: View {
    let messages: [Message]
    let mine: Bool
    /// Non-nil when at least one member failed — shows the group's own
    /// «Не отправлено · Повторить» line so a half-sent album is impossible to
    /// miss and finishable in one tap.
    var onRetryFailed: (() -> Void)? = nil
    /// True while a member is being prepared or uploaded. The retry line is
    /// disabled and reads «Отправляется…» while it is, so tapping it always has
    /// a visible consequence and a second tap can't queue the same part twice.
    var retryInFlight: Bool = false
    let onTap: (Int) -> Void

    private let maxW: CGFloat = 268
    private let gap: CGFloat = 2

    var body: some View {
        let items = Array(messages.prefix(10))
        let layout = AlbumLayout.frames(count: items.count, width: maxW, gap: gap)
        // The caption + reply anchor ride tile 0. `items` is already in tile
        // order, so this reads the head — never whichever part happened to
        // upload first.
        let caption = items.first.flatMap { $0.text.isEmpty ? nil : $0.text }
            ?? items.compactMap { $0.text.isEmpty ? nil : $0.text }.first
        let failedCount = items.filter { $0.sendState == .failed }.count

        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(items.enumerated()), id: \.element.stableKey) { idx, msg in
                    AlbumCell(message: msg)
                        .frame(width: layout.frames[idx].width, height: layout.frames[idx].height)
                        .clipped()
                        .contentShape(Rectangle())
                        .onTapGesture { onTap(idx) }
                        .offset(x: layout.frames[idx].minX, y: layout.frames[idx].minY)
                }
            }
            .frame(width: maxW, height: layout.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            if let caption {
                Text(caption)
                    .font(.body)
                    .foregroundStyle(mine ? .white : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }

            if failedCount > 0, let onRetryFailed {
                Button(action: onRetryFailed) {
                    HStack(spacing: 4) {
                        Image(systemName: retryInFlight
                              ? "arrow.triangle.2.circlepath"
                              : "exclamationmark.circle.fill")
                        Text("\(t("chat.notSent", "Не отправлено")): \(failedCount)")
                        Text("·").opacity(0.5)
                        Text(retryInFlight
                             ? t("chat.retrySending", "Отправляется…")
                             : t("chat.retryFailed", "Отправить снова"))
                            .underline(!retryInFlight)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(retryInFlight ? Color.secondary : Color.red)
                }
                .buttonStyle(.plain)
                .disabled(retryInFlight)
                .padding(.horizontal, 2)
            }
        }
    }
}

/// One mosaic cell — the optimistic local file if present, else the server
/// image. While the member is uploading it shows a fill ring (so a batch of
/// videos clearly reads as "being sent"); a failed member shows a warning; a
/// ready video shows the play badge.
private struct AlbumCell: View {
    let message: Message

    /// Video poster source: the optimistic local clip, else the cached copy on
    /// disk (keyed by stable id — survives the signed URL rotating), else the
    /// remote URL. Keeps the cell from going blank on re-enter.
    private var videoThumbURL: URL? {
        if let local = message.localMediaURL, local.isFileURL { return local }
        if let a = message.attachmentURL, let cached = ChatMediaCache.cached(for: a, kind: .file) { return cached }
        return message.attachmentURL
    }

    var body: some View {
        ZStack {
            Color(.secondarySystemFill)
            if message.kind == .image {
                // Cache-aware (stable-key) — shows the pre-cached / downloaded
                // bytes so a re-entered album paints instead of graying behind an
                // expired secure-chat-media signature.
                CachedAlbumImage(message: message)
            } else if message.kind == .video, let vurl = videoThumbURL {
                VideoThumb(url: vurl)
            }
            switch message.sendState {
            case .sending:
                UploadRing(progress: message.uploadProgress ?? 0, size: 34)
            case .failed:
                // A rejected tile reads as failed AND as tappable-to-retry —
                // the mosaic is the only place this member exists, so a silent
                // grey square would be exactly the disappearance being fixed.
                ZStack {
                    Color.black.opacity(0.45)
                    VStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.title2).foregroundStyle(.white)
                        Text(t("chat.retryShort", "Повторить"))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
            case .sent:
                if message.kind == .video {
                    Image(systemName: "play.circle.fill")
                        .font(.title)
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(radius: 3)
                }
            }
        }
    }
}

/// Album photo cell backed by the shared chat-media cache. Resolves through
/// `MediaDownloadModel` (stable-key disk cache → pre-cached sent bytes, or an
/// auto-download for a received photo), so a re-entered album paints from disk
/// instead of graying behind an expired signed URL — the same path single
/// photos already use via `DownloadableImage`.
private struct CachedAlbumImage: View {
    let message: Message
    @StateObject private var dl = MediaDownloadModel(kind: .photo, autoDownload: true)
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Color(.secondarySystemFill) }
        }
        .onAppear { dl.bind(localURL: message.localMediaURL, remoteURL: message.displayImageURL) }
        .onChange(of: message.displayImageURL) { _, u in
            dl.bind(localURL: message.localMediaURL, remoteURL: u)
        }
        // A deferred send starts with no bytes and is repointed at its file the
        // moment they exist; without re-binding on the LOCAL url the cell would
        // stay on the empty placeholder until the whole view was rebuilt.
        .onChange(of: message.localMediaURL) { _, u in
            dl.bind(localURL: u, remoteURL: message.displayImageURL)
        }
        .task(id: dl.localURL) { image = dl.localURL.flatMap { UIImage(contentsOfFile: $0.path) } }
    }
}

/// Pure, testable mosaic geometry. All values are points within a bubble of
/// the given `width`; returns each cell's CGRect plus the total height.
enum AlbumLayout {
    static func frames(count n: Int, width W: CGFloat, gap: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        switch max(1, n) {
        case 1:
            return ([CGRect(x: 0, y: 0, width: W, height: W * 0.95)], W * 0.95)
        case 2:
            let h = W * 0.66, cw = (W - gap) / 2
            return ([CGRect(x: 0, y: 0, width: cw, height: h),
                     CGRect(x: cw + gap, y: 0, width: cw, height: h)], h)
        case 3:
            let h = W * 0.9
            let bigW = (W - gap) * 0.64
            let smW = W - bigW - gap
            let smH = (h - gap) / 2
            return ([CGRect(x: 0, y: 0, width: bigW, height: h),
                     CGRect(x: bigW + gap, y: 0, width: smW, height: smH),
                     CGRect(x: bigW + gap, y: smH + gap, width: smW, height: smH)], h)
        case 4:
            let cw = (W - gap) / 2, h = W, ch = (h - gap) / 2
            return ([CGRect(x: 0, y: 0, width: cw, height: ch),
                     CGRect(x: cw + gap, y: 0, width: cw, height: ch),
                     CGRect(x: 0, y: ch + gap, width: cw, height: ch),
                     CGRect(x: cw + gap, y: ch + gap, width: cw, height: ch)], h)
        default:
            // 3-column square grid (5–10); last row left-aligned.
            let cols = 3
            let rows = Int(ceil(Double(n) / Double(cols)))
            let cw = (W - gap * CGFloat(cols - 1)) / CGFloat(cols)
            let ch = cw
            var frames: [CGRect] = []
            for i in 0..<n {
                let r = i / cols, c = i % cols
                frames.append(CGRect(x: CGFloat(c) * (cw + gap), y: CGFloat(r) * (ch + gap),
                                     width: cw, height: ch))
            }
            let h = CGFloat(rows) * ch + CGFloat(rows - 1) * gap
            return (frames, h)
        }
    }
}

/// First-frame thumbnail of a local video file (album cell for a video).
private struct VideoThumb: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Color.black }
        }
        // Keyed on the url: a deferred video is repointed from its poster to
        // the transcoded file mid-send, and an un-keyed .task never re-runs on
        // a changed property — the poster would stay black for the whole send.
        .task(id: url) { image = await Self.thumbnail(url) }
    }
    static func thumbnail(_ url: URL) async -> UIImage? {
        await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let asset = AVURLAsset(url: url)
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                let cg = try? gen.copyCGImage(at: CMTime(seconds: 0, preferredTimescale: 60), actualTime: nil)
                cont.resume(returning: cg.map { UIImage(cgImage: $0) })
            }
        }
    }
}
