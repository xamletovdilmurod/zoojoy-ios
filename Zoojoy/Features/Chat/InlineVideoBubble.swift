import SwiftUI
import AVKit
import AVFoundation

/// Rectangular inline video bubble — a regular video message (distinct from
/// the round circle). Mirrors `components/chat/InlineVideoBubble.tsx`:
///   • Not downloaded — first frame is dim; a `DownloadRing` fills as the
///     clip downloads (manual tap to start; videos don't auto-grab, matching
///     the RN prefs default).
///   • Uploading (my own optimistic send) — the local first frame shows
///     under a filling `UploadRing`.
///   • Ready — first-frame poster + a central play button + a duration pill.
///   • Tap (ready) — opens a full-screen `AVPlayer` lightbox.
struct InlineVideoBubble: View {
    let remoteURL: URL?
    var localURL: URL? = nil
    var uploading: Bool = false
    var uploadProgress: Double = 0
    /// Byte size of the clip — surfaces "X МБ · NN%" on the up/download ring.
    var bytes: Int? = nil

    @StateObject private var download = MediaDownloadModel(kind: .file, autoDownload: false)
    @State private var poster: UIImage?
    @State private var durationText: String?
    @State private var expanded = false

    private let width: CGFloat = 240
    private let height: CGFloat = 240

    private var ready: Bool { download.phase == .ready }
    /// What the player actually opens: the cached/optimistic LOCAL file when we
    /// have it (instant, offline), otherwise the signed REMOTE url so a tap
    /// streams right away — Telegram-style — instead of forcing a download
    /// first. AVFoundation picks a decoder by file extension, and a downloaded
    /// secure-chat-media clip is cached as `.bin`, so a local file is handed
    /// back through a `.mp4`-named link to the same bytes.
    private var playbackURL: URL? {
        if let local = download.localURL ?? localURL, local.isFileURL {
            return Self.videoExtensioned(local)
        }
        return remoteURL
    }

    static func videoExtensioned(_ url: URL) -> URL {
        let ext = url.pathExtension.lowercased()
        if ["mp4", "mov", "m4v", "webm", "avi", "mkv", "3gp"].contains(ext) { return url }
        let link = FileManager.default.temporaryDirectory
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".mp4")
        if !FileManager.default.fileExists(atPath: link.path) {
            do { try FileManager.default.linkItem(at: url, to: link) }
            catch { try? FileManager.default.copyItem(at: url, to: link) }
        }
        return link
    }

    var body: some View {
        ZStack {
            posterLayer
            if uploading {
                UploadRing(progress: uploadProgress, size: 52, bytes: bytes)
            } else {
                // Always a play button — a tap streams immediately (no
                // download-first dance); a subtle ring still fills while the
                // clip caches in the background.
                playOverlay
                durationPill
                if download.phase == .loading {
                    DownloadRing(phase: .loading, progress: download.progress, size: 38, bytes: bytes)
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { handleTap() }
        .onAppear { download.bind(localURL: localURL, remoteURL: remoteURL) }
        .onChange(of: remoteURL) { _, new in download.bind(localURL: localURL, remoteURL: new) }
        // A deferred send has no file until its transcode lands, so the LOCAL
        // url arriving has to re-bind too — otherwise the bubble would keep
        // showing the empty placeholder for the whole upload.
        .onChange(of: localURL) { _, new in download.bind(localURL: new, remoteURL: remoteURL) }
        // First-frame poster off whichever source we'll play (local cache or
        // the remote stream), refreshed when a download upgrades it to local.
        .task(id: playbackURL) { await loadPoster(playbackURL) }
        .fullScreenCover(isPresented: $expanded) {
            Group {
                if let url = playbackURL {
                    VideoLightbox(url: url) { expanded = false }
                } else {
                    Color.black.ignoresSafeArea()
                }
            }
            // iOS 26 bleeds the presenting view over a fullScreenCover atop a
            // TabView; an explicit black backing keeps the player opaque.
            .presentationBackground(.black)
        }
    }

    @ViewBuilder
    private var posterLayer: some View {
        if let poster {
            Image(uiImage: poster).resizable().scaledToFill()
                .frame(width: width, height: height)
                .clipped()
        } else {
            Color.black.opacity(0.9)
        }
    }

    private var playOverlay: some View {
        ZStack {
            Color.black.opacity(poster == nil ? 0.0 : 0.16)
            Image(systemName: "play.fill")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(.black.opacity(0.5), in: Circle())
        }
    }

    @ViewBuilder
    private var durationPill: some View {
        if let durationText {
            VStack {
                HStack {
                    HStack(spacing: 4) {
                        Image(systemName: "video.fill").font(.system(size: 9))
                        Text(durationText).font(.caption2.monospacedDigit().weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: Capsule())
                    Spacer()
                }
                Spacer()
            }
            .padding(8)
        }
    }

    private func handleTap() {
        if uploading { return }
        // Open the player straight away: it plays the local file if cached, or
        // streams the remote url otherwise. Kick a background download so the
        // next open (and re-entry) is instant + offline.
        if !ready { download.onTap() }
        expanded = true
    }

    /// Render the first frame + read the duration off whichever source we'll
    /// play — a local file or, before download, the remote stream.
    private func loadPoster(_ url: URL?) async {
        guard let url else { return }
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 600, height: 600)
        let time = CMTime(seconds: 0.1, preferredTimescale: 600)
        if let cg = try? await gen.image(at: time).image {
            poster = UIImage(cgImage: cg)
        }
        if let dur = try? await asset.load(.duration), dur.seconds.isFinite, dur.seconds > 0 {
            durationText = VoiceMessageView.fmt(Int(dur.seconds.rounded()))
        }
    }
}

// MARK: - Full-screen video lightbox

/// A minimal full-screen player for a regular video message — system
/// `VideoPlayer` chrome (scrubber, play/pause, AirPlay) over a black
/// backdrop, with a close button. Plays the local file (no re-download).
struct VideoLightbox: View {
    let url: URL
    let onClose: () -> Void

    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            }
            Button { onClose() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.black.opacity(0.55), in: Circle())
            }
            .padding(.top, 52)
            .padding(.trailing, 16)
        }
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let p = AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: url)))
            player = p
            p.play()
        }
        .onDisappear { player?.pause(); player = nil }
    }
}

// MARK: - Album video player

/// Full-screen player for a VIDEO member of an album. The album never holds a
/// local file or a video-extensioned URL, so handing AVPlayer the raw
/// no-extension signed URL showed AVKit's "cannot play" (slashed) glyph. This
/// DOWNLOADS the clip (or uses the optimistic local file) and plays it through
/// the `.mp4`-named link — the same path that works for a single video bubble.
struct AlbumVideoPlayer: View {
    let remoteURL: URL?
    let localURL: URL?
    let onClose: () -> Void

    @StateObject private var download = MediaDownloadModel(kind: .file, autoDownload: true)

    private var playbackURL: URL? {
        // Only a READABLE local file is playable: the optimistic localMediaURL
        // can be a security-scoped Photos path (own video mid-transcode) that
        // AVPlayer can't open — fall through to the download in that case.
        if let local = download.localURL ?? localURL, local.isFileURL,
           FileManager.default.isReadableFile(atPath: local.path) {
            return InlineVideoBubble.videoExtensioned(local)
        }
        return nil
    }

    var body: some View {
        Group {
            if let url = playbackURL {
                VideoLightbox(url: url, onClose: onClose)
            } else {
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 14) {
                        DownloadRing(phase: download.phase, progress: download.progress, size: 56, dims: false)
                        Text(download.phase == .loading
                                ? t("chat.loadingVideo", "Загрузка видео…")
                                : t("chat.tapToLoadVideo", "Нажмите, чтобы загрузить"))
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    // Tap to (re)start a failed/idle download — MediaDownloadModel
                    // resets to .initial on failure and won't auto-retry.
                    .contentShape(Rectangle())
                    .onTapGesture { if download.phase != .loading { download.onTap() } }
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .padding(.top, 52)
                    .padding(.trailing, 16)
                }
            }
        }
        .onAppear { download.bind(localURL: localURL, remoteURL: remoteURL) }
    }
}
