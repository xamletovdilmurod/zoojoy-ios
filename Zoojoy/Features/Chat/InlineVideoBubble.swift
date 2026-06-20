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

    @StateObject private var download = MediaDownloadModel(kind: .file, autoDownload: false)
    @State private var poster: UIImage?
    @State private var durationText: String?
    @State private var expanded = false

    private let width: CGFloat = 240
    private let height: CGFloat = 240

    private var ready: Bool { download.phase == .ready }
    /// AVFoundation picks a decoder by file extension — but a video downloaded
    /// from secure-chat-media is cached as `.bin`, so the poster + player
    /// silently fail. Hand back a `.mp4`-named link to the same bytes.
    private var playableURL: URL? {
        guard let base = download.localURL ?? localURL else { return nil }
        return Self.videoExtensioned(base)
    }

    private static func videoExtensioned(_ url: URL) -> URL {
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
                UploadRing(progress: uploadProgress, size: 52)
            } else if ready {
                playOverlay
                durationPill
            } else {
                DownloadRing(phase: download.phase, progress: download.progress, size: 52)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { handleTap() }
        .onAppear { download.bind(localURL: localURL, remoteURL: remoteURL) }
        .onChange(of: remoteURL) { _, new in download.bind(localURL: localURL, remoteURL: new) }
        // Build the first-frame poster from the local file the moment it's
        // ready (optimistic local file, or freshly-downloaded cache).
        .task(id: download.localURL) { await loadPoster(playableURL) }
        .fullScreenCover(isPresented: $expanded) {
            if let playableURL {
                VideoLightbox(url: playableURL) { expanded = false }
            }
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
        guard ready else { download.onTap(); return }
        expanded = true
    }

    /// Render the first frame + read the duration off the local file.
    private func loadPoster(_ url: URL?) async {
        guard let url, url.isFileURL || download.phase == .ready else { return }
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
