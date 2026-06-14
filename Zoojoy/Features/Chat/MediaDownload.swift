import SwiftUI
import Foundation

/// Real-time, Telegram-style media download for chat bubbles. The Swift
/// port of the RN `useMediaDownload` + `mediaCache` pair:
///
///   ┌────────────┐         ┌──────────┐        ┌────────┐
///   │  initial   │  start  │ loading  │  done  │ ready  │
///   │  ↓ arrow   │ ──────► │  ✕ + arc │ ─────► │  play  │
///   └────────────┘         └──────────┘        └────────┘
///         ▲                      │
///         └────── cancel ────────┘
///
/// A circular progress ring FILLS as bytes arrive (`URLSession`
/// download-progress KVO), exactly like Telegram's "dot fillings".
/// Finished files are cached on disk keyed by the remote URL so a
/// scroll-away + back lands straight in `.ready` without re-fetching.
///
/// Auto-download policy mirrors RN: photos + voice download eagerly,
/// heavier circle video + arbitrary files wait for a manual tap.

// MARK: - Disk cache

/// On-disk cache of downloaded chat media, keyed by the remote URL +
/// kind. Mirrors RN's `mediaCache.cachePathFor`.
enum ChatMediaCache {
    enum Kind: String { case photo, voice, circle, file }

    private static let dir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("zoojoy-chat-media", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// Deterministic on-disk path for a remote URL — same URL always maps
    /// to the same file, so a finished download is reused on next mount.
    static func path(for url: URL, kind: Kind) -> URL {
        let key = url.absoluteString
        let hashed = Data(key.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        let ext = url.pathExtension.isEmpty ? defaultExt(kind) : url.pathExtension
        return dir.appendingPathComponent("\(kind.rawValue)-\(hashed).\(ext)")
    }

    static func cached(for url: URL, kind: Kind) -> URL? {
        let p = path(for: url, kind: kind)
        return FileManager.default.fileExists(atPath: p.path) ? p : nil
    }

    private static func defaultExt(_ kind: Kind) -> String {
        switch kind {
        case .photo:  return "jpg"
        case .voice:  return "m4a"
        case .circle: return "mp4"
        case .file:   return "bin"
        }
    }
}

// MARK: - Download model

/// Per-bubble download state machine. Drives a `DownloadRing` overlay and
/// hands the caller a local file URL once the bytes have landed.
@MainActor
final class MediaDownloadModel: NSObject, ObservableObject {
    enum Phase: Equatable { case initial, loading, ready }

    @Published private(set) var phase: Phase = .initial
    @Published private(set) var progress: Double = 0
    @Published private(set) var localURL: URL?

    private let kind: ChatMediaCache.Kind
    private let autoDownload: Bool
    private var remote: URL?
    private var task: URLSessionDownloadTask?
    private var session: URLSession?
    private var observation: NSKeyValueObservation?

    /// - Parameters:
    ///   - autoDownload: when true (photos/voice), the download kicks off
    ///     automatically; when false (circle/file), the bubble shows a
    ///     tap-to-download affordance first — matching RN's prefs matrix.
    init(kind: ChatMediaCache.Kind, autoDownload: Bool) {
        self.kind = kind
        self.autoDownload = autoDownload
        super.init()
    }

    /// Point the model at a (possibly new) source. A local file URL is
    /// `ready` immediately (optimistic insert / already on disk); a remote
    /// URL checks the disk cache, then either auto-starts or waits.
    func bind(localURL: URL?, remoteURL: URL?) {
        // A local optimistic file always wins and never re-resolves — the
        // optimistic→real swap must not flash a re-download (RN invariant).
        if let localURL, localURL.isFileURL {
            if phase != .ready || self.localURL != localURL {
                self.localURL = localURL
                phase = .ready
                progress = 1
            }
            return
        }
        guard let remoteURL else { return }
        if phase == .ready { return }
        if remote == remoteURL, phase == .loading { return }
        remote = remoteURL
        if let cached = ChatMediaCache.cached(for: remoteURL, kind: kind) {
            self.localURL = cached
            phase = .ready
            progress = 1
            return
        }
        if autoDownload { start() }
    }

    /// Phase-appropriate tap: start from `.initial`, cancel from
    /// `.loading`, no-op from `.ready` (caller plays/opens).
    func onTap() {
        switch phase {
        case .initial: start()
        case .loading: cancel()
        case .ready:   break
        }
    }

    func start() {
        guard phase != .ready, phase != .loading, let url = remote else { return }
        phase = .loading
        progress = 0
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = kind == .circle ? 60 : 30
        let session = URLSession(configuration: cfg)
        self.session = session
        let task = session.downloadTask(with: url) { [weak self] tmpURL, _, error in
            guard let self else { return }
            Task { @MainActor in self.finish(tmpURL: tmpURL, error: error) }
        }
        // Real-time fill: observe fractionCompleted off the task.
        observation = task.progress.observe(\.fractionCompleted) { [weak self] prog, _ in
            let p = prog.fractionCompleted
            Task { @MainActor in
                guard let self, self.phase == .loading else { return }
                self.progress = min(1, p)
            }
        }
        self.task = task
        task.resume()
    }

    func cancel() {
        task?.cancel()
        cleanupTask()
        phase = .initial
        progress = 0
    }

    private func finish(tmpURL: URL?, error: Error?) {
        cleanupTask()
        guard let tmpURL, error == nil, let remote else {
            phase = .initial
            progress = 0
            return
        }
        // Move into the deterministic cache slot so the next mount is instant.
        let dest = ChatMediaCache.path(for: remote, kind: kind)
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: tmpURL, to: dest)
            localURL = dest
        } catch {
            // Fallback: copy failed → keep the temp file for this session.
            localURL = tmpURL
        }
        progress = 1
        phase = .ready
    }

    private func cleanupTask() {
        observation?.invalidate()
        observation = nil
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    deinit {
        observation?.invalidate()
        session?.invalidateAndCancel()
    }
}

// MARK: - Progress ring overlay

/// The dark dot + filling arc Telegram shows over downloading media.
/// `.initial` → down-arrow, `.loading` → ✕ with the arc filling,
/// `.ready` → nothing (caller shows its content). Pure visual.
struct DownloadRing: View {
    let phase: MediaDownloadModel.Phase
    let progress: Double
    var size: CGFloat = 52
    /// Dim the media behind the dot while it isn't ready (Telegram does).
    var dims: Bool = true

    var body: some View {
        if phase == .ready {
            EmptyView()
        } else {
            ZStack {
                if dims { Color.black.opacity(0.18) }
                ZStack {
                    Circle().fill(Color.black.opacity(0.55))
                    Image(systemName: phase == .initial ? "arrow.down" : "xmark")
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(.white)
                    if phase == .loading {
                        Circle()
                            .trim(from: 0, to: max(0.02, progress))
                            .stroke(Color.white,
                                    style: StrokeStyle(lineWidth: max(2, size * 0.05), lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(max(2, size * 0.05) / 2)
                            .animation(.linear(duration: 0.12), value: progress)
                    }
                }
                .frame(width: size, height: size)
            }
        }
    }
}

// MARK: - Upload progress ring overlay

/// The dot + filling arc shown over my OWN media while it uploads — the
/// send-side twin of `DownloadRing`. Same dark dot + filling arc visual
/// language, but with an upward arrow and a blue accent so the user can
/// tell at a glance that bytes are LEAVING the device, not arriving.
/// Mirrors the RN `UploadOverlay`. Pure visual.
struct UploadRing: View {
    /// Fraction in [0, 1]. Fills a clockwise arc starting at 12 o'clock.
    let progress: Double
    var size: CGFloat = 52
    /// Dim the media behind the dot while it uploads (Telegram does).
    var dims: Bool = true

    private static let accent = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 1.0)

    var body: some View {
        ZStack {
            if dims { Color.black.opacity(0.22) }
            ZStack {
                Circle().fill(Color.black.opacity(0.6))
                Image(systemName: "arrow.up")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.white)
                let line = max(2, size * 0.06)
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: line)
                    .padding(line / 2)
                Circle()
                    .trim(from: 0, to: max(0.02, min(1, progress)))
                    .stroke(Self.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(line / 2)
                    .animation(.linear(duration: 0.12), value: progress)
            }
            .frame(width: size, height: size)
        }
    }
}

// MARK: - Downloadable image bubble

/// A chat photo that downloads through `MediaDownloadModel` so the bubble
/// shows the Telegram filling-ring while bytes arrive, then paints the
/// real image from the on-disk file. Photos auto-download (matching the
/// RN prefs default); the optimistic local file shows instantly with no
/// re-fetch flash.
struct DownloadableImage: View {
    let remoteURL: URL?
    let localURL: URL?
    var uploading: Bool = false
    /// Bytes-sent fraction (0…1) for my own in-flight upload — fills the
    /// send-side ring. Ignored unless `uploading` is true.
    var uploadProgress: Double = 0
    let width: CGFloat
    let height: CGFloat
    let onOpen: () -> Void

    @StateObject private var download = MediaDownloadModel(kind: .photo, autoDownload: true)
    /// Decoded once per file URL (not on every body pass) so a 800ms poll
    /// refresh never re-decodes the JPEG and jank the scroll.
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.tertiarySystemFill)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if download.phase != .ready {
                DownloadRing(phase: download.phase, progress: download.progress, size: 46)
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
            // Upload-in-flight ring for my own optimistic send — fills as
            // bytes leave the device (Telegram-style "dot fillings").
            if uploading {
                UploadRing(progress: uploadProgress, size: 46)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if download.phase == .ready { onOpen() } else { download.onTap() }
        }
        .onAppear { download.bind(localURL: localURL, remoteURL: remoteURL) }
        .onChange(of: remoteURL) { _, new in download.bind(localURL: localURL, remoteURL: new) }
        .task(id: download.localURL) { decode(download.localURL) }
    }

    private func decode(_ url: URL?) {
        guard let url else { image = nil; return }
        image = UIImage(contentsOfFile: url.path)
    }
}
