import SwiftUI
import Foundation
import os

/// Cache-slot instrumentation: pre-cache writes + circle bind hit/miss land
/// here (subsystem com.zoojoy.circle, category cache) so a re-entry that
/// re-downloads instead of hitting the disk slot is greppable in
/// `idevicesyslog`.
private let cacheLog = Logger(subsystem: "com.zoojoy.circle", category: "cache")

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
/// Auto-download policy: photos, voice, and circle video download
/// eagerly so they show on appear; arbitrary files wait for a manual tap.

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

    /// Deterministic on-disk path for a remote URL — same LOGICAL file
    /// always maps to the same slot, even after the server rotates the
    /// URL's signature. Keying on a STABLE identifier (not the raw URL)
    /// is the fix for re-entering a chat re-downloading everything:
    /// `secure-chat-media` URLs carry a rotating `:timestamp:signature`
    /// suffix, so hashing `absoluteString` forked a fresh cache slot on
    /// every fetch → permanent cache miss. Mirrors RN `mediaCache.stableKey`.
    static func path(for url: URL, kind: Kind) -> URL {
        let hashed = hash(stableKey(url))
        let ext = stableExtension(for: url, kind: kind)
        return dir.appendingPathComponent("\(kind.rawValue)-\(hashed).\(ext)")
    }

    /// Reduce a URL to a STABLE identifier that doesn't rotate when the
    /// server hands us a fresh signature. Three layers, matching the RN
    /// `stableKey()`:
    ///   1. Best: base64-decode the signed payload, parse JSON, key off
    ///      the relative file path (`"p"`) + audience (`"a"`) inside —
    ///      immune to ALL URL-level encoding differences.
    ///   2. Fallback: the raw base64 payload chunk (stable on its own —
    ///      only the appended `:timestamp:signature` rotate).
    ///   3. Last resort: the URL with the query string stripped, so a
    ///      `?v=2` cache-bust hint doesn't fork the slot.
    static func stableKey(_ url: URL) -> String {
        let s = url.absoluteString
        if let range = s.range(of: "secure-chat-media/") {
            let after = s[range.upperBound...]
            // The token runs up to the next path/query/fragment delimiter.
            let tokenSlice = after.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
            var token = String(tokenSlice)
            // Normalise URL-encoded colons so split sees the real
            // Django signer separators regardless of HTTP-client encoding.
            if token.range(of: "%3A", options: .caseInsensitive) != nil {
                token = token.replacingOccurrences(of: "%3A", with: ":", options: .caseInsensitive)
            }
            if let payloadB64 = token.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first,
               !payloadB64.isEmpty {
                let chunk = String(payloadB64)
                if let json = b64URLDecode(chunk),
                   let data = json.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let p = obj["p"] as? String, !p.isEmpty {
                    let a = obj["a"] as? String ?? ""
                    return "sec:\(p)::\(a)"
                }
                // Couldn't decode (e.g. Django compressed-payload `.`
                // prefix) — the raw payload chunk is itself stable.
                return "sec:\(chunk)"
            }
        }
        // Non-secured URL — strip the query so a cache-bust hint doesn't fork.
        if let qIdx = s.firstIndex(of: "?") { return String(s[..<qIdx]) }
        return s
    }

    /// Pick a stable file extension. For signed URLs the path ends in the
    /// token (no real extension), so fall back to the per-kind default
    /// rather than letting the volatile token influence the slot name.
    private static func stableExtension(for url: URL, kind: Kind) -> String {
        let ext = url.pathExtension
        // A signed token isn't a real extension; keep slots deterministic.
        if ext.isEmpty || ext.count > 5 || url.absoluteString.contains("secure-chat-media/") {
            return defaultExt(kind)
        }
        return ext
    }

    /// Cheap stable 8-char hex hash — matches the RN `hash()` so the
    /// debugging mental model is identical. Collisions only ever mean a
    /// duplicate download once, never a wrong file.
    private static func hash(_ s: String) -> String {
        var h: Int32 = 0
        for b in s.utf8 { h = h &* 31 &+ Int32(b) }
        return String(format: "%08x", UInt32(bitPattern: h))
    }

    /// Decode Django signing's URL-safe base64 (standard alphabet swap +
    /// padding restore). Returns the decoded UTF-8 string, or nil.
    private static func b64URLDecode(_ s: String) -> String? {
        var std = s.replacingOccurrences(of: "-", with: "+")
                   .replacingOccurrences(of: "_", with: "/")
        let pad = (4 - (std.count % 4)) % 4
        std += String(repeating: "=", count: pad)
        guard let data = Data(base64Encoded: std) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func cached(for url: URL, kind: Kind) -> URL? {
        let p = path(for: url, kind: kind)
        return FileManager.default.fileExists(atPath: p.path) ? p : nil
    }

    /// Pre-seed the disk cache: copy a local file the user just sent (a
    /// recorded circle / voice / picked photo) into the deterministic slot
    /// keyed by the SERVER url the finalize/echo returned. This is the Swift
    /// port of RN's `mediaCache.preCacheLocal` — without it, re-entering the
    /// chat spins up a fresh bubble whose `localMediaURL` is gone (the temp
    /// file vanished), so it falls back to the remote url → a black circle
    /// behind a download ring (the "circle disappears on re-enter" bug). With
    /// it, `bind` finds the cached bytes and lands straight in `.ready`,
    /// showing the real first frame with no re-download. Returns the cached
    /// slot URL on success.
    @discardableResult
    static func preCacheLocal(localFile: URL, serverURL: URL, kind: Kind) -> URL? {
        guard localFile.isFileURL,
              FileManager.default.fileExists(atPath: localFile.path) else {
            cacheLog.error("preCache MISS-SOURCE kind=\(kind.rawValue, privacy: .public) local-missing=\(localFile.path, privacy: .public)")
            return nil
        }
        // The dest slot is keyed by the SERVER url through the exact same
        // `path(for:kind:)` → `stableKey` that `cached(for:)` reads on
        // re-entry, so a successful write here is a guaranteed cache HIT
        // later (the slot can't drift with the rotating signed token).
        let dest = path(for: serverURL, kind: kind)
        // Overwrite any pre-existing bytes so a stale slot (e.g. a half
        // download from a prior failed re-fetch) can't shadow the real clip.
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.copyItem(at: localFile, to: dest)
            let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
            let size = (attrs?[.size] as? Int) ?? -1
            cacheLog.notice("preCache WROTE slot kind=\(kind.rawValue, privacy: .public) key=\(stableKey(serverURL), privacy: .public) slot=\(dest.lastPathComponent, privacy: .public) bytes=\(size, privacy: .public)")
            return dest
        } catch {
            cacheLog.error("preCache COPY-FAIL kind=\(kind.rawValue, privacy: .public) slot=\(dest.lastPathComponent, privacy: .public) err=\(String(describing: error), privacy: .public)")
            return nil
        }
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
    ///   - autoDownload: when true (photos/voice/circle), the download kicks
    ///     off automatically on `bind` after a cache miss; when false (files),
    ///     the bubble shows a tap-to-download affordance first.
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
            if kind == .circle {
                cacheLog.notice("bind cache HIT circle key=\(ChatMediaCache.stableKey(remoteURL), privacy: .public) slot=\(cached.lastPathComponent, privacy: .public)")
            }
            self.localURL = cached
            phase = .ready
            progress = 1
            return
        }
        if kind == .circle {
            cacheLog.error("bind cache MISS circle key=\(ChatMediaCache.stableKey(remoteURL), privacy: .public) slot=\(ChatMediaCache.path(for: remoteURL, kind: self.kind).lastPathComponent, privacy: .public) autoDownload=\(self.autoDownload, privacy: .public)")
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
        let task = session.downloadTask(with: url) { [weak self] tmpURL, response, error in
            guard let self else { return }
            Task { @MainActor in self.finish(tmpURL: tmpURL, response: response, error: error) }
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

    private func finish(tmpURL: URL?, response: URLResponse?, error: Error?) {
        cleanupTask()
        // Reject non-2xx (e.g. a 403 on an expired signed URL): a download
        // "succeeds" with the error page AS the body, and caching that poisons
        // the slot with un-decodable bytes → the photo grays permanently. Drop
        // back to .initial so the bubble stays retryable instead.
        let httpOK = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? true
        guard let tmpURL, error == nil, httpOK, let remote else {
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
    /// Total byte size — shows "X.X МБ" (idle) / "X.X МБ · NN%" (downloading).
    var bytes: Int? = nil
    /// Dim the media behind the dot while it isn't ready (Telegram does).
    var dims: Bool = true

    var body: some View {
        if phase == .ready {
            EmptyView()
        } else {
            ZStack {
                if dims { Color.black.opacity(0.18) }
                VStack(spacing: 6) {
                    ZStack {
                        Circle().fill(Color.black.opacity(0.55))
                        // While downloading, the percent replaces the ✕ so the
                        // user sees how much is left to fetch.
                        if phase == .loading {
                            Text("\(Int(progress * 100))")
                                .font(.system(size: size * 0.3, weight: .bold))
                                .foregroundStyle(.white)
                        } else {
                            Image(systemName: "arrow.down")
                                .font(.system(size: size * 0.42, weight: .bold))
                                .foregroundStyle(.white)
                        }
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

                    if let bytes, bytes > 0 {
                        Text(phase == .loading ? MediaSize.label(bytes, progress: progress) : MediaSize.mb(bytes))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.black.opacity(0.55), in: Capsule())
                    }
                }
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
    /// Total byte size of the upload — shows "X.X МБ · NN%" under the ring.
    var bytes: Int? = nil
    /// Dim the media behind the dot while it uploads (Telegram does).
    var dims: Bool = true

    private static let accent = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 1.0)

    var body: some View {
        ZStack {
            if dims { Color.black.opacity(0.22) }
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(Color.black.opacity(0.6))
                    // The percent number replaces the arrow once bytes start
                    // leaving, so the user sees how much is left to upload.
                    if progress > 0.01 {
                        Text("\(Int(progress * 100))")
                            .font(.system(size: size * 0.3, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: size * 0.42, weight: .bold))
                            .foregroundStyle(.white)
                    }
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

                if let bytes, bytes > 0 {
                    Text(MediaSize.label(bytes, progress: progress))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                }
            }
        }
    }
}

/// Human "X.X МБ" / "NN%" labels for the upload + download rings.
enum MediaSize {
    static func mb(_ bytes: Int) -> String {
        let m = Double(bytes) / 1_000_000
        if m >= 10 { return String(format: "%.0f МБ", m) }
        if m >= 1  { return String(format: "%.1f МБ", m) }
        return String(format: "%.0f КБ", Double(bytes) / 1000)
    }
    /// "12.3 МБ · 45%" for an in-flight transfer.
    static func label(_ bytes: Int, progress: Double) -> String {
        "\(mb(bytes)) · \(Int(min(1, max(0, progress)) * 100))%"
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
    /// Byte size of the photo — surfaces "X МБ · NN%" on the up/download ring.
    var bytes: Int? = nil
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
                DownloadRing(phase: download.phase, progress: download.progress, size: 46, bytes: bytes)
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
            // Upload-in-flight ring for my own optimistic send — fills as
            // bytes leave the device (Telegram-style "dot fillings").
            if uploading {
                UploadRing(progress: uploadProgress, size: 46, bytes: bytes)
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
        // A deferred send is repointed at its local file only once the bytes
        // exist, so the LOCAL url changing has to re-bind too — otherwise the
        // bubble sits on its placeholder for the whole upload.
        .onChange(of: localURL) { _, new in download.bind(localURL: new, remoteURL: remoteURL) }
        .task(id: download.localURL) { decode(download.localURL) }
    }

    private func decode(_ url: URL?) {
        guard let url else { image = nil; return }
        image = UIImage(contentsOfFile: url.path)
    }
}
