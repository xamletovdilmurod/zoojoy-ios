import SwiftUI
import UIKit
import AVKit
import AVFoundation
import os

private let log = Logger(subsystem: "com.zoojoy.circle", category: "bubble")

// MARK: - First-frame poster

/// Telegram-style still poster for a circle's resting state. A bare
/// `AVPlayerLayer` draws NOTHING until its item is `.readyToPlay` AND
/// `isReadyForDisplay`, so a fresh paused player at time 0 shows a blank/black
/// round — the confirmed "circle disappears on re-enter" bug. Instead we
/// decode the LOCAL clip's first frame once into a `UIImage` and paint that at
/// rest; a live `AVPlayer` is only ever built when the user taps to play.
///
/// Two cache layers keep re-mount instant:
///   • in-memory `NSCache` keyed by the local file path (the minimum), so a
///     re-mount in the same session never re-decodes;
///   • a small disk cache keyed by the same stable id the media cache uses, so
///     a relaunch / scroll-far-away + back also lands instantly.
enum CirclePoster {
    private static let mem: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 64
        return c
    }()

    private static let dir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("zoojoy-circle-posters", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// Synchronous in-memory peek (file path key) so a re-mount paints the
    /// already-decoded frame on the very first body pass — no spinner flash.
    static func cachedInMemory(for fileURL: URL) -> UIImage? {
        mem.object(forKey: fileURL.path as NSString)
    }

    /// On-disk JPEG slot for the poster, keyed by an already-computed STABLE
    /// id string (the caller passes `ChatMediaCache.stableKey(serverURL)` — the
    /// same inner-path key the video slot uses, so it survives the rotating
    /// signed token).
    private static func diskURL(forKey key: String) -> URL {
        dir.appendingPathComponent("\(hash(key)).jpg")
    }

    private static func hash(_ s: String) -> String {
        var h: Int32 = 0
        for b in s.utf8 { h = h &* 31 &+ Int32(b) }
        return String(format: "%08x", UInt32(bitPattern: h))
    }

    /// SYNCHRONOUS disk read of the poster by its stable key, so a re-enter
    /// can paint the still frame on the very first body pass — independent of
    /// the video file, which on a cache miss has to re-download. This is the
    /// core of the "blank-then-redownload-then-poster" fix: the poster lives
    /// in its own tiny JPEG slot keyed by the server url's stable id, so it's
    /// on screen instantly while the ~6MB clip downloads in the background.
    /// Promotes the hit into the in-memory cache (under the key itself) so a
    /// further re-mount this session is free.
    static func diskCached(forKey key: String) -> UIImage? {
        if let img = mem.object(forKey: key as NSString) { return img }
        let url = diskURL(forKey: key)
        guard let data = try? Data(contentsOf: url), let img = UIImage(data: data) else { return nil }
        mem.setObject(img, forKey: key as NSString)
        return img
    }

    /// Persist a poster JPEG to the stable-keyed disk slot (and the in-memory
    /// cache), so every later re-enter loads it instantly via `diskCached`.
    /// Called once a local clip's first frame is decoded AND the server url is
    /// known (the sender's first view / send path).
    static func save(_ image: UIImage, forKey key: String) {
        mem.setObject(image, forKey: key as NSString)
        let url = diskURL(forKey: key)
        if let jpeg = image.jpegData(compressionQuality: 0.85) {
            try? jpeg.write(to: url, options: .atomic)
        }
    }

    /// Generate (or load) the first-frame poster off the main thread, then
    /// hand the `UIImage` back on the main actor. Looks in memory (file path),
    /// then the stable-keyed disk slot, before decoding the clip's frame at
    /// time 0 via `AVAssetImageGenerator`. When the server url is known, a
    /// freshly decoded frame is ALSO persisted to the stable-keyed slot so the
    /// next re-enter loads it instantly without the video.
    static func poster(fileURL: URL, serverURL: URL?) async -> UIImage? {
        if let cached = mem.object(forKey: fileURL.path as NSString) { return cached }

        let stableKey: String? = (serverURL.map { !$0.isFileURL } == true)
            ? serverURL.map { ChatMediaCache.stableKey($0) } : nil
        let disk = stableKey.map { diskURL(forKey: $0) }
        let memKey = fileURL.path as NSString

        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            if let disk, let data = try? Data(contentsOf: disk), let img = UIImage(data: data) {
                mem.setObject(img, forKey: memKey)
                if let stableKey { mem.setObject(img, forKey: stableKey as NSString) }
                return img
            }
            let asset = AVURLAsset(url: fileURL)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            let time = CMTime(seconds: 0, preferredTimescale: 600)
            guard let cg = try? gen.copyCGImage(at: time, actualTime: nil) else { return nil }
            let img = UIImage(cgImage: cg)
            mem.setObject(img, forKey: memKey)
            // Persist the decoded frame to the stable-keyed slot so a later
            // re-enter paints it instantly, independent of the video file.
            if let stableKey {
                mem.setObject(img, forKey: stableKey as NSString)
                if let jpeg = img.jpegData(compressionQuality: 0.85) {
                    try? jpeg.write(to: diskURL(forKey: stableKey), options: .atomic)
                }
            }
            return img
        }.value
    }
}

// MARK: - Circle playback bubble

/// Round video-message bubble, Telegram-style. Robust by construction: the
/// round ALWAYS renders one of three affordances and can never settle into a
/// black/blank circle with no control.
///
///   (1) NOT downloaded / failed → dark 56pt centre dot holding a DOWNLOAD
///       arrow (`arrow.down`); tapping it (re)starts the fetch. A failed or
///       cancelled download returns here, so there is always a retry.
///   (2) DOWNLOADING → the same dot carries an `xmark` (cancel) and a real
///       circular PROGRESS ARC traces the bubble edge as bytes arrive (60s
///       request timeout + one silent retry on failure).
///   (3) READY → the on-disk clip's first-frame STILL POSTER (a decoded
///       `UIImage`, NOT a paused `AVPlayer` — which would draw nothing until
///       ready and re-mount to a black round), NO persistent play glyph; tap
///       blooms the round open in a chrome-less full-screen overlay (a spring
///       grow) that builds its OWN live player and plays, auto-collapsing on
///       play-to-end.
///
/// While READY but before the first-frame poster has been decoded, a brief
/// spinner shows — never a dead black round. The poster is cached in memory
/// (per file) + on disk (per stable id) so a re-mount paints instantly. Audio
/// plays from the merged mic track in the expanded player.
struct CircleVideoBubble: View {
    let url: URL?
    let duration: Int
    var mine: Bool = false
    var localURL: URL? = nil
    /// Server-generated still (frame 0) shown at rest so we DON'T pull the
    /// whole multi-MB clip just to open the chat — the full video downloads
    /// only on tap (Telegram-style). This is the fix for the bandwidth flood
    /// that was queuing sends behind dozens of circle downloads.
    var posterURL: URL? = nil
    var senderName: String? = nil
    var sentAt: Date? = nil
    /// Message id so the floating mini-player can scroll back to this round.
    var messageID: Int? = nil
    /// My own circle is uploading — overlay the send-side filling ring on
    /// the captured first frame so it shows instantly while bytes fly.
    var uploading: Bool = false
    var uploadProgress: Double = 0

    @StateObject private var download = MediaDownloadModel(kind: .circle, autoDownload: false)
    /// Honours the Settings toggle «Авто-загрузка кружков» — when off, a round
    /// shows the tap-to-download arrow instead of fetching itself on appear.
    @AppStorage("pref.autoDownloadCircle") private var autoDownloadCircle = false
    /// The still first-frame of the LOCAL clip, painted at rest INSTEAD of a
    /// paused `AVPlayerLayer` (which draws nothing until its item is ready and
    /// would settle into a black/blank round on re-mount). A live player is
    /// only ever built by the expanded full-screen player on tap.
    @State private var poster: UIImage?
    /// Shared playback coordinator: tapping a round plays it WITH SOUND in place
    /// (Telegram). This bubble unmutes its inline player when it's the chosen one.
    @EnvironmentObject private var playback: CirclePlaybackBus
    /// True once we've spent our one silent retry on a failed download, so
    /// the next failure surfaces the tappable retry arrow instead of looping.
    @State private var retried = false
    /// Becomes true when an auto/started download dropped back to `.initial`
    /// (a failure or cancel) — flips the centre arrow into an explicit retry.
    @State private var failed = false
    /// Set the instant the user taps the ✕ on a downloading round. A user
    /// cancel must NOT be treated as a failure (no silent retry) — it returns
    /// to the plain download arrow so the cancel actually sticks.
    @State private var userCancelled = false
    /// Inline autoplay (Telegram): the round plays muted + looping while it's
    /// on-screen. `isVisible` is debounced off scroll appear/disappear so a fast
    /// flick doesn't thrash AVPlayer sessions; `inlineProgress` feeds the ring.
    @State private var isVisible = false
    @State private var visibilityWork: DispatchWorkItem?
    @State private var inlineProgress: Double = 0

    /// Resting rounds are 220; the round playing WITH SOUND grows to ~82% of
    /// the screen width (Telegram) — a real size change so the feed reflows
    /// around it, not a scaleEffect that overlaps neighbours.
    private var size: CGFloat { isSounding ? min(UIScreen.main.bounds.width * 0.82, 340) : 220 }

    private var ready: Bool { download.phase == .ready }
    private var playableURL: URL? { download.localURL ?? localURL }
    /// Stable identity for this round in the shared playback bus.
    private var playKey: String {
        (url ?? localURL).map { ChatMediaCache.stableKey($0) } ?? "circle"
    }
    /// This round is the one currently playing WITH SOUND (tapped).
    private var isSounding: Bool { playback.playingKey == playKey }
    /// Mount the inline player whenever the round is downloaded + on-screen (it
    /// autoplays muted, or plays with sound when it's the chosen one). When
    /// false it's unmounted and the poster shows — the never-black floor.
    private var autoplayInline: Bool {
        ready && (playableURL?.isFileURL == true) && isVisible && !uploading
    }

    var body: some View {
        ZStack {
            videoLayer
            stateOverlay
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        // No border ring or resting plate — Telegram's round is a clean circular
        // clip. A drop shadow appears ONLY while it's the enlarged, sounding round.
        // Inline playback progress ring (Telegram): a white 60% arc sweeping
        // clockwise from 12 o'clock, just inside the edge, while autoplaying.
        .overlay {
            if autoplayInline || isSounding {
                let ringProgress = isSounding ? playback.progress : inlineProgress
                Circle()
                    .trim(from: 0, to: ringProgress)
                    .stroke(Color.white.opacity(isSounding ? 0.95 : 0.6), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(1.5)
                    .animation(.linear(duration: 0.1), value: ringProgress)
            }
        }
        // Grows in place to the large size when it's the sounding round; the
        // feed reflows around it (Telegram). No scaleEffect/shadow/plate.
        .animation(.spring(response: 0.42, dampingFraction: 0.85), value: isSounding)
        .padding(6)
        .contentShape(Circle())
        .onTapGesture { handleTap() }
        .onAppear {
            log.notice("bubble onAppear url=\(url != nil, privacy: .public) local=\(localURL != nil, privacy: .public) phase=\(String(describing: download.phase), privacy: .public)")
            // FIRST thing, before any download work: paint the still poster
            // from its OWN stable-keyed disk slot if present. On a re-enter the
            // ~6MB clip is a cache miss and must re-download — but the poster
            // does not depend on the video, so it shows INSTANTLY (no blank,
            // no spinner) while the clip downloads in the background.
            loadDiskPosterInstantly()
            // If the just-recorded clip is on disk and we already know the
            // server URL, pre-seed the deterministic cache slot NOW so the
            // very first remote bind is an instant hit (no re-download on
            // re-entry — the "circle disappears on re-enter" fix).
            preCacheLocalIfPossible()
            logCacheState(prefix: "onAppear")
            download.bind(localURL: localURL, remoteURL: url)
            // Visible → autoplay (and auto-fetch so it CAN autoplay, Telegram-
            // style). Cancel any pending hide from a quick scroll-by.
            visibilityWork?.cancel()
            isVisible = true
            autoDownloadIfNeeded()
            if isSounding { playback.sourceVisible = true }   // in-feed takes the video back
        }
        .onDisappear {
            // Debounce the hide so a fast flick past the round doesn't thrash
            // AVPlayer sessions (build/teardown churn). Off-screen → tear the
            // inline player down; the poster floor remains.
            let work = DispatchWorkItem { isVisible = false }
            visibilityWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
            // Sounding round scrolled off → hand the video to the floating mini
            // (audio never stops — the player is bus-owned).
            if isSounding { playback.sourceVisible = false }
        }
        .onChange(of: url) { _, new in
            loadDiskPosterInstantly(remote: new)
            preCacheLocalIfPossible(remote: new)
            logCacheState(prefix: "url-change")
            download.bind(localURL: localURL, remoteURL: new)
        }
        // Decode the LOCAL clip's first-frame POSTER the moment it's ready, so
        // the round shows the real still frame (Telegram-style) instead of a
        // black dot — and so a re-mount paints instantly from cache. No live
        // player is built at rest; tap blooms the expanded player which makes
        // its own. Never points at the remote URL.
        .task(id: download.localURL) { await loadPoster(download.localURL ?? localURL) }
        // Resting poster from the server (KB) when we have no local clip yet,
        // so the round shows a still without downloading the whole video. The
        // local-clip poster above always wins once present.
        .task(id: posterURL) {
            guard poster == nil, let p = posterURL,
                  let (data, _) = try? await URLSession.shared.data(from: p),
                  let img = UIImage(data: data) else { return }
            if poster == nil { poster = img }
        }
        // Watch the download phase: a started fetch that drops back to
        // `.initial` is a failure/cancel — spend one silent retry, then show
        // the retry arrow rather than a dead black round.
        .onChange(of: download.phase) { old, new in onPhaseChange(from: old, to: new) }
    }

    // MARK: Layers

    /// The robust state machine. Exactly one affordance is always visible:
    /// upload ring, download/retry arrow, loading arc, poster-decode spinner,
    /// or the ready still poster's duration pill.
    @ViewBuilder
    private var stateOverlay: some View {
        if uploading {
            // My own send: the local first frame shows under a filling upload
            // ring (no idle dot / download arc while bytes leave the device).
            UploadRing(progress: uploadProgress, size: 56)
        } else if download.phase == .loading {
            // Downloading — dark dot with cancel ✕ + the bytes-arriving arc.
            DownloadRing(phase: .loading, progress: download.progress, size: 56)
        } else if !ready {
            // Not downloaded, or a failed/cancelled fetch — a TAPPABLE arrow,
            // never a dead black round.
            downloadDot
        } else if poster == nil {
            // Bytes are on disk but the first frame isn't decoded yet — a
            // transient spinner, never blank black.
            ZStack {
                Color.black.opacity(0.25)
                ProgressView().tint(.white)
            }
        } else {
            // Ready: clean still poster + the duration pill. Tap blooms the
            // full-screen player (which builds its own live AVPlayer).
            durationPill
        }
    }

    @ViewBuilder
    private var videoLayer: some View {
        ZStack {
            // FLOOR: the decoded first-frame still, NOT a paused AVPlayerLayer
            // (which would draw nothing until ready and settle black on re-mount
            // — the "circle disappears on re-enter" bug). Always present.
            if let poster {
                Image(uiImage: poster)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Circle().fill(Color.black.opacity(0.9))
            }
            // SOUNDING (tapped): render the bus-OWNED player — its audio lives in
            // the bus, so when this bubble scrolls off the same player reparents
            // into the floating mini-player and keeps playing.
            if isSounding, let p = playback.player {
                CirclePlayerLayerView(player: p)
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .allowsHitTesting(false)
            } else if autoplayInline, let playableURL {
                // Muted looping preview while on-screen. Starts at alpha 0 and
                // fades in only once it can draw, so the poster is never covered
                // by a black/blank layer. Unmounted off-screen.
                InlineCirclePlayer(url: playableURL) { p in inlineProgress = p }
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .allowsHitTesting(false)
            }
        }
    }

    /// Dark 56pt centre dot holding a download (or retry) arrow. Always
    /// tappable — this is the never-black fallback.
    private var downloadDot: some View {
        ZStack {
            Color.black.opacity(0.25)
            ZStack {
                Circle().fill(Color.black.opacity(0.55))
                Image(systemName: failed ? "arrow.clockwise" : "arrow.down")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 56, height: 56)
        }
    }

    private var durationPill: some View {
        VStack {
            Spacer()
            HStack(spacing: 5) {
                if autoplayInline && !isSounding {
                    Image(systemName: "speaker.slash.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                Text(VoiceMessageView.fmt(duration))
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
                if !mine {
                    Circle().fill(.white).frame(width: 4, height: 4)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(.bottom, 12)
        }
    }

    // MARK: Interaction

    /// Tap routing:
    ///   • uploading → ignore (bytes in flight).
    ///   • downloading → cancel the fetch.
    ///   • not-downloaded / failed → (re)start the fetch.
    ///   • ready → bloom open the full-screen player (which builds its own
    ///     live AVPlayer and plays). The inline round never holds a player.
    /// Visibility-gated auto-download so a freshly-seen round can autoplay
    /// (Telegram). Only the on-screen rounds fetch (LazyVStack gates appear), so
    /// this never floods like the old eager-download-everything path. A failed
    /// or user-cancelled fetch is not auto-retried here.
    private func autoDownloadIfNeeded() {
        guard autoDownloadCircle,
              !uploading, !failed, !userCancelled, download.phase == .initial else { return }
        download.onTap()
    }

    private func handleTap() {
        log.notice("bubble tap phase=\(String(describing: download.phase), privacy: .public) ready=\(ready, privacy: .public)")
        if uploading { return }
        guard ready else {
            switch download.phase {
            case .initial:
                // Tapping the download/retry arrow → start fresh, reset budgets.
                failed = false
                retried = false
                userCancelled = false
                log.notice("download start (tap) url=\(url?.absoluteString ?? "nil", privacy: .private)")
            case .loading:
                // Tapping the ✕ → an explicit cancel, not a failure to retry.
                userCancelled = true
                log.notice("download cancel (tap)")
            case .ready:
                break
            }
            download.onTap()
            return
        }
        // Telegram: tapping a round plays it WITH SOUND in place (no separate
        // page). Hand it to the shared bus — it unmutes this round's inline
        // player, shows the now-playing bar, and stops any other sounding round.
        guard let url = playableURL else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        VoicePlayer.shared.stop()   // one media at a time — stop any sounding voice
        playback.play(key: playKey, url: url,
                      name: senderName ?? t("circle.videoMessage", "Видеосообщение"),
                      duration: duration, messageID: messageID)
    }

    /// React to the download model's phase. A `.loading → .initial` drop means
    /// the fetch failed or was cancelled: spend one silent retry, then flip the
    /// arrow to a retry affordance so the round is never a dead black circle.
    private func onPhaseChange(from old: MediaDownloadModel.Phase,
                               to new: MediaDownloadModel.Phase) {
        switch new {
        case .loading:
            failed = false
            log.notice("download start url=\(url?.absoluteString ?? "nil", privacy: .private)")
        case .ready:
            failed = false
            retried = false
            userCancelled = false
            log.notice("download finish OK local=\(download.localURL?.path ?? "nil", privacy: .public)")
        case .initial:
            guard old == .loading else { return }
            // A user-tapped cancel returns to the plain download arrow and
            // sticks — it is NOT a failure, so no silent retry.
            if userCancelled {
                userCancelled = false
                failed = false
                log.notice("download cancelled by user — download arrow")
                return
            }
            // A started download dropped back to initial on its own → it
            // failed. Spend one silent retry, then surface the retry arrow.
            if !retried {
                retried = true
                log.error("download failed — one silent retry")
                download.start()
            } else {
                failed = true
                log.error("download failed after retry — showing retry arrow")
            }
        }
    }

    /// SYNCHRONOUS instant-paint of the still poster from its own stable-keyed
    /// disk slot, run first in `onAppear` / `onChange(of:url)`. The poster is
    /// stored independently of the video, so even when the ~6MB clip is a cache
    /// miss (must re-download), the first frame shows on the very first body
    /// pass — no blank round, no spinner, no waiting for the download. If the
    /// disk poster is absent we leave `poster` alone and fall back to decoding
    /// from the local/downloaded file in `loadPoster`.
    private func loadDiskPosterInstantly(remote: URL? = nil) {
        guard poster == nil else { return }
        guard let serverURL = remote ?? url, !serverURL.isFileURL else { return }
        let key = ChatMediaCache.stableKey(serverURL)
        if let img = CirclePoster.diskCached(forKey: key) {
            poster = img
            log.notice("poster disk HIT forKey=\(key, privacy: .public)")
        } else {
            log.notice("poster disk MISS forKey=\(key, privacy: .public)")
        }
    }

    /// Decode the on-disk clip's first-frame still into the resting POSTER.
    /// This replaces the old paused-inline-`AVPlayer` (a bare `AVPlayerLayer`
    /// draws nothing until ready and re-mounts to a black round — the
    /// "circle disappears on re-enter" bug). An in-memory hit paints on the
    /// very first body pass (no spinner flash); otherwise the frame is
    /// generated off the main thread via `CirclePoster`. A live player is
    /// only ever built by the expanded full-screen player on tap. When a
    /// server url is known the decoded frame is persisted (inside
    /// `CirclePoster.poster`) to the stable-keyed slot for instant re-enter.
    private func loadPoster(_ fileURL: URL?) async {
        guard let fileURL, fileURL.isFileURL || download.phase == .ready else {
            // No usable file yet (a cache-miss clip is still downloading on
            // re-enter). Do NOT blank an already-painted instant disk poster —
            // that would re-introduce the brief black round the fix removes.
            // Only one last attempt: paint the stable-keyed disk poster now if
            // nothing is on screen yet.
            if poster == nil { loadDiskPosterInstantly() }
            return
        }
        // Instant re-mount: a frame already decoded this session paints now.
        if let cached = CirclePoster.cachedInMemory(for: fileURL) {
            poster = cached
            // Persist to the stable-keyed slot too, so a later re-enter (when
            // the file-path key + the local file are both gone) still finds the
            // poster instantly. Cheap no-op write if the slot already exists.
            saveStablePoster(cached)
            return
        }
        // Do NOT blank here: an instant disk poster may already be painted
        // (loaded synchronously in onAppear) while this cache-miss clip
        // downloads in the background. Blanking would re-introduce the brief
        // black round. We only ever paint a NEWLY decoded frame over it below.
        let img = await CirclePoster.poster(fileURL: fileURL, serverURL: url)
        log.notice("poster generated ok=\(img != nil, privacy: .public) file=\(fileURL.path, privacy: .public)")
        // The `.task(id:)` is cancelled + re-run if the file changes; guard so
        // a stale decode can't paint over a newer one.
        guard !Task.isCancelled else { return }
        if let img {
            poster = img
            // First-view / send path: a LOCAL clip's frame plus a known server
            // url — persist to the stable-keyed slot for instant re-enter.
            saveStablePoster(img)
        }
    }

    /// Persist a decoded poster to the stable-keyed disk slot when the server
    /// url is known (not a local-only optimistic clip). Keyed by the same
    /// `ChatMediaCache.stableKey(serverURL)` the instant-load path reads, so a
    /// save here is a guaranteed instant HIT on every later re-enter.
    private func saveStablePoster(_ image: UIImage) {
        guard let serverURL = url, !serverURL.isFileURL else { return }
        CirclePoster.save(image, forKey: ChatMediaCache.stableKey(serverURL))
    }

    // MARK: Cache pre-seed + instrumentation

    /// Copy the just-recorded local clip into the deterministic cache slot
    /// keyed by the SERVER url, BEFORE the remote bind runs. Without this the
    /// optimistic temp file can vanish before re-entry, forcing an unreliable
    /// re-download (the confirmed "circle disappears on re-enter" bug). With
    /// it, the next `bind` finds the bytes already cached and lands straight
    /// in `.ready` — an instant cache hit, no server round-trip.
    private func preCacheLocalIfPossible(remote: URL? = nil) {
        let serverURL = remote ?? url
        guard let serverURL, !serverURL.isFileURL,
              let local = localURL, local.isFileURL,
              FileManager.default.fileExists(atPath: local.path) else { return }
        if ChatMediaCache.cached(for: serverURL, kind: .circle) != nil {
            log.notice("preCache skip — already cached for server url")
            return
        }
        if let dest = ChatMediaCache.preCacheLocal(localFile: local, serverURL: serverURL, kind: .circle) {
            log.notice("preCache OK dest=\(dest.path, privacy: .public)")
        } else {
            log.error("preCache FAILED local=\(local.path, privacy: .public)")
        }
    }

    /// Log whether the server url resolves to an on-disk cache HIT or MISS, so
    /// re-entry behaviour (instant frame vs re-download) is traceable on-device.
    private func logCacheState(prefix: String) {
        guard let serverURL = url, !serverURL.isFileURL else {
            log.notice("\(prefix, privacy: .public) cache n/a — local-only clip")
            return
        }
        if ChatMediaCache.cached(for: serverURL, kind: .circle) != nil {
            log.notice("\(prefix, privacy: .public) cache HIT — instant ready, no download")
        } else {
            log.notice("\(prefix, privacy: .public) cache MISS — will fetch")
        }
    }
}

// MARK: - Bare AVPlayerLayer view

/// A thin `AVPlayerLayer` wrapper. Unlike SwiftUI's `VideoPlayer` (which is
/// backed by `AVPlayerViewController` and paints a system "unplayable"
/// `play.slash` placeholder while an item is loading or when it can't infer
/// playability), this renders only the video frames — no chrome, no bogus
/// can't-play icon — so a freshly-downloaded circle always shows its frames.
struct CirclePlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let v = PlayerLayerView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspectFill
        v.backgroundColor = .black
        return v
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.frame = uiView.bounds
    }

    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        /// Keep the player layer pinned to a non-zero frame on every layout
        /// pass. As the backing layer of the view, `AVPlayerLayer` does track
        /// the view bounds automatically, but pinning it explicitly here (not
        /// only in `updateUIView`) guarantees a non-zero frame the instant the
        /// view is sized — so the first decoded frame has somewhere to draw
        /// and never flashes a zero-rect blank.
        override func layoutSubviews() {
            super.layoutSubviews()
            playerLayer.frame = bounds
        }
    }
}

// MARK: - Inline autoplay (muted, looping)

/// Telegram-style inline round playback: a muted, looping AVPlayer that fades
/// ITSELF in only once the layer can actually draw (`isReadyForDisplay`), so it
/// never paints black over the poster underneath — the standing guard against
/// the "blank round on re-enter" regression. The poster stays the SwiftUI floor;
/// this is mounted on top only while the round is visible, and `dismantleUIView`
/// frees the decode session the instant it scrolls off-screen.
private struct InlineCirclePlayer: UIViewRepresentable {
    let url: URL
    /// Tapped to play WITH SOUND (Telegram plays the round in place). When it
    /// flips on, the clip restarts unmuted from the top; off → muted autoplay.
    var soundOn: Bool = false
    var paused: Bool = false
    var rate: Float = 1
    var onProgress: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onProgress: onProgress) }

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.backgroundColor = .clear
        v.alpha = 0                                  // poster shows through until ready
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .none
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspectFill
        context.coordinator.attach(player: player, item: item, view: v)
        player.play()
        return v
    }

    func updateUIView(_ uiView: HostView, context: Context) {
        context.coordinator.apply(soundOn: soundOn, paused: paused, rate: rate)
    }

    static func dismantleUIView(_ uiView: HostView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class HostView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        override func layoutSubviews() { super.layoutSubviews(); playerLayer.frame = bounds }
    }

    final class Coordinator: NSObject {
        private let onProgress: (Double) -> Void
        private weak var player: AVPlayer?
        private weak var item: AVPlayerItem?
        private weak var view: HostView?
        private var endObs: NSObjectProtocol?
        private var timeObs: Any?
        private var readyObs: NSKeyValueObservation?
        private var revealed = false
        private var soundWasOn = false

        init(onProgress: @escaping (Double) -> Void) { self.onProgress = onProgress }

        /// Drive sound on/off, pause, and rate from the shared playback bus.
        func apply(soundOn: Bool, paused: Bool, rate: Float) {
            guard let player else { return }
            if soundOn {
                if !soundWasOn {                      // just tapped → restart with sound
                    try? AVAudioSession.sharedInstance().setCategory(.playback)
                    try? AVAudioSession.sharedInstance().setActive(true)
                    player.seek(to: .zero)
                    player.isMuted = false
                }
                if paused {
                    player.pause()
                } else {
                    player.play()
                    player.rate = rate
                }
            } else if soundWasOn {                    // sound turned off → muted autoplay
                player.isMuted = true
                player.seek(to: .zero)
                player.play()
                player.rate = 1
            }
            soundWasOn = soundOn
        }

        func attach(player: AVPlayer, item: AVPlayerItem, view: HostView) {
            self.player = player; self.item = item; self.view = view
            endObs = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
            ) { [weak player] _ in player?.seek(to: .zero); player?.play() }
            // Fade in ONLY once the layer can draw — never a black flash.
            readyObs = view.playerLayer.observe(\.isReadyForDisplay, options: [.new, .initial]) { [weak self] layer, _ in
                guard let self, layer.isReadyForDisplay, !self.revealed else { return }
                self.revealed = true
                UIView.animate(withDuration: 0.2) { self.view?.alpha = 1 }
            }
            timeObs = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.08, preferredTimescale: 600), queue: .main
            ) { [weak self] t in
                guard let self, let dur = self.item?.duration.seconds, dur > 0, dur.isFinite else { return }
                self.onProgress(min(1, t.seconds / dur))
            }
        }

        func teardown() {
            if let endObs { NotificationCenter.default.removeObserver(endObs) }
            readyObs?.invalidate()
            if let timeObs { player?.removeTimeObserver(timeObs) }
            player?.pause()
            view?.playerLayer.player = nil
            endObs = nil; timeObs = nil; readyObs = nil; player = nil
        }
    }
}

// MARK: - Expanded full-screen circle player

/// Telegram's round-video viewer: the round blooms to ~82% screen width,
/// CENTRED over a soft dark-blurred backdrop (the chat shows faintly through),
/// plays with sound and LOOPS, with a progress ring you scrub by dragging
/// around it, tap to play/pause, a speed toggle, and swipe-down / tap-out /
/// close to dismiss (shrinking back).
struct ExpandedCircleVideoPlayer: View {
    let url: URL
    var senderName: String?
    var sentAt: Date?
    var mine: Bool = false
    let onClose: () -> Void

    @State private var player: AVPlayer?
    @State private var playing = true
    @State private var progress: Double = 0
    @State private var duration: Double = 0
    @State private var current: Double = 0
    @State private var speedIdx = 0
    @State private var bloom = false
    @State private var dragY: CGFloat = 0
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?

    /// True while the finger drags AROUND the ring to scrub (Telegram seeks a
    /// round video by panning its progress ring). Pauses the time-observer's
    /// progress writes so the thumb tracks the finger, not playback.
    @State private var scrubbing = false

    private let speeds: [Float] = [1, 1.5, 2]
    private let ring: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let dim = min(geo.size.width * 0.82, 360)
            ZStack {
                // Telegram-style translucent backdrop: a DARK BLUR (chat shows
                // faintly through) rather than an opaque black sheet. The blur
                // fades + the dim deepens as the circle blooms, and lightens as
                // the user drags down to dismiss.
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                    .overlay(Color.black.opacity(max(0.32, 0.62 - dragY / 600)))
                    .opacity(bloom ? 1 : 0)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { animateClose() }

                // Centred round (Telegram's full round-video viewer centres it).
                VStack(spacing: 16) {
                    Spacer()
                    circle(dim)
                    timeRow(dim)
                    Spacer()
                }
                .scaleEffect(0.4 + 0.6 * (bloom ? 1 : 0))
                .opacity(bloom ? 1 : 0)
                .offset(y: dragY)

                topBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(BackdropClearColor())
        .onAppear {
            setup()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { bloom = true }
        }
        .onDisappear { teardown() }
    }

    private func circle(_ dim: CGFloat) -> some View {
        let r = (dim - ring) / 2
        return ZStack {
            if let player {
                CirclePlayerLayerView(player: player)
                    .frame(width: dim, height: dim)
                    .clipShape(Circle())
            } else {
                Circle().fill(.black).frame(width: dim, height: dim)
            }
            if !playing {
                Circle().fill(Color.black.opacity(0.25)).frame(width: dim, height: dim)
                Image(systemName: "play.fill")
                    .font(.system(size: 42, weight: .bold))
                    .foregroundStyle(.white.opacity(0.95))
                    .shadow(color: .black.opacity(0.4), radius: 8)
            }
            // Telegram ring: a faint white track + the white played arc you can
            // scrub by dragging around it; a knob appears at the playhead.
            Circle()
                .stroke(Color.white.opacity(0.25), lineWidth: ring)
                .frame(width: dim - ring, height: dim - ring)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.white.opacity(scrubbing ? 1 : 0.85),
                        style: StrokeStyle(lineWidth: ring, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: dim - ring, height: dim - ring)
                .animation(scrubbing ? nil : .linear(duration: 0.1), value: progress)
            Circle()
                .fill(.white)
                .frame(width: scrubbing ? 16 : 0, height: scrubbing ? 16 : 0)
                .offset(x: r * CGFloat(cos(progress * 2 * .pi - .pi / 2)),
                        y: r * CGFloat(sin(progress * 2 * .pi - .pi / 2)))
                .animation(.easeOut(duration: 0.12), value: scrubbing)
        }
        .frame(width: dim, height: dim)
        .contentShape(Circle())
        .gesture(seekGesture(dim))
        .onTapGesture { toggle() }
    }

    /// Drag AROUND the ring to scrub/seek (Telegram's round-video seek). A drag
    /// that STARTS near the centre and moves down is the swipe-to-dismiss
    /// instead, so the two never fight a recognizer.
    private func seekGesture(_ dim: CGFloat) -> some Gesture {
        let c = dim / 2
        return DragGesture(minimumDistance: 0)
            .onChanged { v in
                let startDist = hypot(v.startLocation.x - c, v.startLocation.y - c)
                if startDist > dim * 0.30 {
                    scrubbing = true
                    let frac = ringFraction(v.location, center: c)
                    progress = frac
                    current = frac * max(duration, 0)
                    if duration > 0 {
                        player?.seek(to: CMTime(seconds: frac * duration, preferredTimescale: 600))
                    }
                } else if v.translation.height > 0 {
                    dragY = v.translation.height
                }
            }
            .onEnded { v in
                let startDist = hypot(v.startLocation.x - c, v.startLocation.y - c)
                if startDist > dim * 0.30 {
                    scrubbing = false
                    if playing { player?.play(); player?.rate = speeds[speedIdx] }
                } else if v.translation.height > 120 || v.velocity.height > 800 {
                    animateClose()
                } else {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { dragY = 0 }
                }
            }
    }

    /// Touch point → fraction around the ring (top = 0, clockwise).
    private func ringFraction(_ loc: CGPoint, center c: CGFloat) -> Double {
        var a = atan2(Double(loc.y - c), Double(loc.x - c)) + .pi / 2
        if a < 0 { a += 2 * .pi }
        return min(1, max(0, a / (2 * .pi)))
    }

    private func timeRow(_ dim: CGFloat) -> some View {
        HStack {
            Text(VoiceMessageView.fmt(Int(current)))
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.black.opacity(0.55), in: Capsule())
            Spacer()
            HStack(spacing: 4) {
                Text(MessageBubble.timeString(sentAt))
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                if mine { Image(systemName: "checkmark").font(.caption2).foregroundStyle(.white.opacity(0.85)) }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
        }
        .frame(width: dim)
    }

    private var topBar: some View {
        VStack {
            HStack(spacing: 8) {
                Button { toggle() } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 16)).foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                }
                VStack(spacing: 1) {
                    Text(senderName ?? t("circle.videoMessage", "Видеосообщение"))
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Text(t("circle.videoMessage", "Видеосообщение"))
                        .font(.caption2).foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity)
                Button { cycleSpeed() } label: {
                    Text(VoiceMessageView.rateLabel(speeds[speedIdx]))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
                Button { animateClose() } label: {
                    Image(systemName: "xmark").font(.system(size: 16)).foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color(red: 0.11, green: 0.13, blue: 0.15).opacity(0.92),
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.1), lineWidth: 0.5))
            .padding(.horizontal, 8)
            .padding(.top, 56)
            .opacity(bloom ? 1 : 0)
            Spacer()
        }
    }

    // MARK: Playback

    private func setup() {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        // Build from an AVURLAsset so AVFoundation infers the container from
        // the file's bytes — a downloaded cache file whose extension drifted
        // from the real codec (the old play.slash trigger) still plays.
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item)
        p.isMuted = false
        let interval = CMTime(seconds: 0.06, preferredTimescale: 600)
        timeObserver = p.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let total = p.currentItem?.duration.seconds ?? 0
            if total.isFinite, total > 0 { duration = total }
            guard !scrubbing else { return }   // finger owns the playhead while seeking
            current = time.seconds
            if total.isFinite, total > 0 { progress = min(1, time.seconds / total) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { _ in
            // Loop — Telegram's round-video viewer plays continuously.
            p.seek(to: .zero)
            if playing { p.play() }
        }
        player = p
        p.play()
    }

    private func toggle() {
        guard let player else { return }
        if playing {
            player.pause(); playing = false
        } else {
            if progress >= 0.999 { player.seek(to: .zero); progress = 0; current = 0 }
            player.rate = speeds[speedIdx]
            playing = true
        }
    }

    private func cycleSpeed() {
        speedIdx = (speedIdx + 1) % speeds.count
        if playing { player?.rate = speeds[speedIdx] }
    }

    private func animateClose() {
        // Smooth spring collapse back toward the bubble, matching the open bloom.
        player?.pause(); playing = false
        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { bloom = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { onClose() }
    }

    private func teardown() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil; endObserver = nil
        player?.pause(); player = nil
    }
}

/// Makes the `.fullScreenCover` host transparent so the chat shows through
/// behind the soft dim while the circle blooms — Telegram keeps the
/// conversation visible behind an expanded circle.
private struct BackdropClearColor: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        DispatchQueue.main.async { v.superview?.superview?.backgroundColor = .clear }
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

// MARK: - Circle recorder

/// Front-camera round video recorder, Telegram-style. Records ≤60s. A
/// mid-record camera flip swaps only the capture session's video INPUT — the
/// `AVAssetWriter` keeps appending to the SAME file across the flip, so the
/// whole take (mic + both lenses) lands as ONE continuous mp4. The Send tap
/// hands that single file to the VM, which uploads it in one multipart send
/// (`sendCircleVideo`) and pre-caches it for instant re-entry. No segments,
/// no server concat, no upload race — which is the whole class of "only the
/// pre-flip footage survives" / "circle disappears on re-enter" bug, gone.
///
/// Layout: a large round preview (~82% width) with a white progress ring that
/// sweeps over 60s. Held + unlocked shows the slide-to-cancel rail and the
/// slide-up lock chip. Locked (hands-free) shows the bottom bar — flip + torch
/// on the left, a dark pill with a red dot · live M:SS,CC timer · Cancel in the
/// center, and pause/resume above the blue SEND (↑) on the right. SEND ships the
/// take immediately; there is no separate review step.
struct CircleRecorderView: View {
    let conversationId: Int
    /// Shared record session driven by the composer's hold gesture (begin /
    /// lock / cancel / send). The recorder starts capturing when this is
    /// `.recording`/`.locked`, shows the lock/cancel hints from `dragOffset`,
    /// and consumes `finish` on release.
    @ObservedObject var bus: CircleRecordBus
    /// Hands the single just-recorded clip back to the caller (the VM) which
    /// does the OPTIMISTIC insert + one-shot upload. `clipURL` is the whole
    /// continuous take (front + any flipped-to lens, mic muxed in). A nil
    /// `clipURL` means the user cancelled / recording produced no frames
    /// (nothing to send).
    let onRecorded: (_ clipURL: URL?, _ duration: Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CircleCameraController()
    @State private var uploading = false
    /// Recording elapsed seconds as a Double so the bottom pill can show the
    /// centisecond timer (M:SS,CC) and the ring sweeps smoothly. Frozen while
    /// paused.
    @State private var recTime: Double = 0
    @State private var timer: Timer?
    /// Zoom factor displayed in the indicator pill, kept in sync with the
    /// controller's live `videoZoomFactor` as the pinch changes it.
    @State private var zoomDisplay: CGFloat = 1.0
    /// The committed zoom captured at the start of a pinch, so the live
    /// magnification multiplies from there (Telegram-style accumulation)
    /// instead of snapping back to 1× each gesture.
    @State private var zoomAtGestureStart: CGFloat = 1.0
    /// True for the duration of one pinch. The baseline is seeded from the
    /// controller's clamped `camera.zoom` on the FIRST `onChanged` so the
    /// committed value never drifts past a lens's real max zoom.
    @State private var zoomPinching = false
    /// Telegram entrance: the dim fades in (alpha 0→1, 0.4s) while the round
    /// preview springs UP from below the screen (spring, damping ~0.8) — copied
    /// from VideoMessageCameraScreen.animateIn. Reversed on close.
    @State private var dimIn = false
    @State private var slideIn = false
    /// Exit fades the content (Telegram's animateOut is a fade, not a slide).
    @State private var contentVisible = true
    /// True until the camera session finishes configuring. Drives the dark
    /// startup placeholder so the "unavailable" error never flashes during the
    /// (deferred, main-thread-heavy) configuration, and the live preview can
    /// fade in once it's running — like Telegram's blur→preview handoff.
    @State private var configuring = true
    /// One-shot guard: capture begins exactly once, the moment the camera is
    /// live and the session is active (held or locked).
    @State private var recordingStarted = false

    private static let sendBlue = Color(red: 0x22 / 255, green: 0x9E / 255, blue: 0xD9 / 255)
    /// Round preview diameter — ~82% of the screen width (capped), matching
    /// Telegram's locked-recording circle.
    private var circleD: CGFloat { min(UIScreen.main.bounds.width * 0.82, 340) }

    /// Telegram phases: held (recording, unlocked) shows the slide-to-cancel /
    /// slide-up-to-lock hints; locked shows the hands-free bar (flip · torch ·
    /// timer+Cancel · pause · send).
    private var isLocked: Bool { bus.phase == .locked }
    private var isHeldRecording: Bool { bus.phase == .recording }

    var body: some View {
        ZStack {
            // Liquid transparent backdrop (Telegram-style): a dark blur
            // material lets the chat show faintly through instead of an
            // opaque black sheet. `.presentationBackground(.clear)` below
            // makes the sheet container itself see-through, so this material
            // is the only thing painted behind the camera circle.
            Rectangle()
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
                .overlay(Color.black.opacity(0.35))
                .ignoresSafeArea()
                .opacity(dimIn ? 1 : 0)

            VStack(spacing: 0) {
                Spacer()
                cameraCircle
                Spacer()
                controls.padding(.bottom, 24)
                if uploading { ProgressView().tint(.white).padding(.bottom, 8) }
            }
            // Springs up from fully below the screen (Telegram's animateIn);
            // on close it fades in place (Telegram's animateOut), never slides.
            .offset(y: slideIn ? 0 : UIScreen.main.bounds.height)
            .opacity(contentVisible ? 1 : 0)

            // Front-camera "torch": a near-white full-screen sheet that
            // reflects light onto the user's face (the front lens has no LED).
            // Sits above everything so the brightness reaches the camera —
            // the same screen-flash trick the RN recorder + iOS Camera use.
            if camera.torchOn && camera.torchIsScreenFlash {
                Color(red: 1.0, green: 0.98, blue: 0.92)
                    .opacity(0.92)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            // Held, unlocked: the "‹ slide to cancel" rail + a floating lock
            // chip the finger slides up onto (Telegram-exact). Driven by the
            // composer's live finger offset (bus.dragOffset).
            if isHeldRecording {
                recordingHints
                    .opacity(contentVisible ? 1 : 0)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: isHeldRecording)
        .task {
            // Defer the session configuration (begin/commit + addInput is a
            // ~150ms MAIN-THREAD block) until the entrance spring has settled,
            // so it never stutters the open. The dark placeholder covers the
            // gap; the live preview fades in once the session is running.
            try? await Task.sleep(nanoseconds: 540_000_000)
            await camera.configure()
            configuring = false
            maybeStartRecording()   // camera may already be live by now
        }
        .onAppear { runEntrance() }
        // Begin capture the moment the camera is live AND the session is active
        // (held or locked) — the recorder opens already recording, Telegram-style.
        .onChange(of: camera.available) { _, _ in maybeStartRecording() }
        .onChange(of: bus.phase) { _, _ in maybeStartRecording() }
        // The composer's hold drives the finish (release-to-send / slide-to-cancel).
        .onChange(of: bus.finish) { _, f in handleFinish(f) }
        .onDisappear {
            camera.teardown(); timer?.invalidate()
        }
        .presentationBackground(.clear)
    }

    /// Telegram VideoMessageCameraScreen.animateIn: dim alpha 0→1 over 0.4s while
    /// the preview springs up from below (spring ≈ 0.5s, damping 0.8).
    private func runEntrance() {
        withAnimation(.easeInOut(duration: 0.4)) { dimIn = true }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { slideIn = true }
    }

    /// Telegram's animateOut: a quick FADE (not a slide) — the preview + dim
    /// fade together over ~0.25s, asymmetric with the spring-up entrance. Then
    /// run `then` (send / dismiss) once it has faded.
    private func animateOut(then: @escaping () -> Void) {
        withAnimation(.easeInOut(duration: 0.25)) {
            dimIn = false
            contentVisible = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26, execute: then)
    }

    // MARK: Preview

    private var cameraCircle: some View {
        ZStack {
            // Dark placeholder under everything — a dark circle until the live
            // preview's first frame; it also covers the brief deferred-
            // configuration gap so nothing flashes.
            Circle()
                .fill(Color(white: 0.08))
                .frame(width: circleD, height: circleD)
                .overlay {
                    if !camera.available && configuring {
                        ProgressView().tint(.white.opacity(0.6))
                    }
                }

            if camera.available {
                CircleCameraPreview(controller: camera)
                    .frame(width: circleD, height: circleD)
                    .clipShape(Circle())
                    .transition(.opacity)
            } else if !configuring {
                VStack(spacing: 12) {
                    Image(systemName: "video.slash").font(.system(size: 44)).foregroundStyle(.white)
                    Text(t("circle.cameraUnavailable", "Камера недоступна")).foregroundStyle(.white)
                }
                .frame(width: circleD, height: circleD)
            }

            // Zoom indicator pill near the top of the preview — appears while
            // zoomed (>1×) and fades out at 1×, Telegram-style.
            if camera.available {
                VStack {
                    Text(String(format: "%.1f×", zoomDisplay))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(.top, 18)
                        .opacity(zoomDisplay > 1.01 ? 1 : 0)
                        .animation(.easeOut(duration: 0.18), value: zoomDisplay > 1.01)
                    Spacer()
                }
                .frame(width: circleD, height: circleD)
                .allowsHitTesting(false)
            }
        }
        // Telegram-style pinch-to-zoom on the round preview. Multiplies the
        // live device zoom from the value captured at gesture start and drives
        // the capture device's `videoZoomFactor` immediately — so it feels live
        // BEFORE and DURING recording (the writer just records what the device
        // outputs). The displayed factor mirrors the controller's clamped value.
        .contentShape(Circle())
        .gesture(zoomGesture)
        .onChange(of: camera.zoom) { _, z in zoomDisplay = z }
        // Telegram's round-video recording ring: a faint full white TRACK plus a
        // brighter white arc that sweeps 0→full over 60s (clockwise from 12
        // o'clock). Idle shows just a thin white rim.
        .overlay(
            Circle().stroke(camera.isRecording ? Color.white.opacity(0.25) : Color.white.opacity(0.55),
                            lineWidth: camera.isRecording ? 3 : 2)
                .frame(width: circleD, height: circleD)
        )
        .overlay(
            Circle()
                .trim(from: 0, to: min(1, CGFloat(recTime) / 60))
                .stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: circleD, height: circleD)
                .opacity(camera.isRecording ? 1 : 0)
                .animation(.linear(duration: 0.05), value: recTime)
        )
        // Live preview fades in over the dark placeholder once the session is
        // running (the dark circle dissolves as the first frame arrives).
        .animation(.easeOut(duration: 0.35), value: camera.available)
    }

    /// Pinch-to-zoom on the round preview. At gesture start the current
    /// committed device zoom (`camera.zoom`, the controller's clamped truth) is
    /// captured as the baseline, then each magnification value multiplies from
    /// it and is pushed live to the capture device via `setZoom` (which clamps
    /// to `[1, min(maxZoomFactor, 8)]`). The displayed pill tracks the requested
    /// value optimistically and the controller's `camera.zoom` change reconciles
    /// it to the clamped truth. Seeding the baseline from `camera.zoom` (not the
    /// locally clamped request) keeps accumulation exact even on a lens whose
    /// real max zoom is below 8×, so the next pinch can't start from an
    /// out-of-range value.
    private var zoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if !zoomPinching {
                    zoomPinching = true
                    zoomAtGestureStart = camera.zoom
                }
                let target = zoomAtGestureStart * value
                zoomDisplay = max(1.0, min(target, 8.0))
                camera.setZoom(target)
            }
            .onEnded { value in
                let target = zoomAtGestureStart * value
                camera.setZoom(target)
                zoomDisplay = max(1.0, min(target, 8.0))
                zoomPinching = false
            }
    }

    // MARK: Controls

    /// Bottom controls are phase-conditional (Telegram): held+unlocked shows NO
    /// row (the finger is on the composer button; the hint rail/lock chip drive
    /// it); locked shows the hands-free bar.
    @ViewBuilder private var controls: some View {
        if isLocked {
            lockedControls
        }
        // held-recording / configuring: nothing here (hints overlay only).
    }

    /// Locked (hands-free) recording — Telegram's exact layout:
    ///   • bottom-left: flip + torch (small chips)
    ///   • bottom-center: a dark pill with a red dot · live timer · Cancel
    ///   • bottom-right: pause/resume above the blue SEND (↑)
    /// SEND ships the take immediately (no separate review step); Cancel
    /// discards; pause freezes the writer (and the timer/ring) until resumed.
    private var lockedControls: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                roundChip(systemName: "arrow.triangle.2.circlepath") { flipAction() }
                    .disabled(!camera.available)
                torchChip
                Spacer()
                Button { togglePause() } label: {
                    Image(systemName: camera.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(.ultraThinMaterial, in: Circle())
                        .environment(\.colorScheme, .dark)
                        .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 7)
            }
            .padding(.horizontal, 18)

            HStack(spacing: 12) {
                HStack(spacing: 10) {
                    Circle().fill(.red).frame(width: 9, height: 9)
                    Text(fmtCenti(recTime))
                        .font(.callout.monospacedDigit().weight(.medium))
                        .foregroundStyle(.white)
                    Spacer(minLength: 8)
                    Button { discardAndClose() } label: {
                        Text(t("common.cancel", "Отмена"))
                            .font(.callout)
                            .foregroundStyle(Self.sendBlue)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(.ultraThinMaterial, in: Capsule())
                .environment(\.colorScheme, .dark)
                .overlay(Capsule().stroke(.white.opacity(0.08), lineWidth: 0.5))

                Button { stopAndSend() } label: {
                    ZStack {
                        Circle().fill(Self.sendBlue).frame(width: 60, height: 60)
                            .shadow(color: Self.sendBlue.opacity(0.45), radius: 12, y: 5)
                        Image(systemName: "arrow.up").font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
                .disabled(uploading)
            }
            .padding(.horizontal, 16)
        }
    }

    /// Held + unlocked hints (Telegram): a "‹ slide to cancel" rail that slides
    /// with the finger and reddens past the cancel threshold, and a lock chip
    /// that brightens as the finger rises toward the lock threshold. The finger
    /// is on the composer button (off the bottom of this view), so the hints sit
    /// low. Both read the composer's live offset via `bus.dragOffset`.
    private var recordingHints: some View {
        let dx = bus.dragOffset.width
        let dy = bus.dragOffset.height
        let armedCancel = dx < -90                       // matches composer cancelThreshold
        let lockProgress = min(1, max(0, -dy / 80))      // matches composer lockThreshold
        return VStack {
            Spacer()
            HStack(alignment: .bottom) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
                    Text(armedCancel ? t("composer.releaseToCancel", "Отпустите для отмены")
                                     : t("composer.slideToCancel", "Влево — отмена"))
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(armedCancel ? Color.red : .white.opacity(0.85))
                .offset(x: max(dx / 2, -70))
                Spacer()
                // Telegram slide-up lock pill: the padlock closes + the chip
                // lifts toward the finger as it slides up (same as the composer).
                VStack(spacing: 5) {
                    Image(systemName: lockProgress > 0.85 ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(.white.opacity(0.7))
                        .opacity(1 - lockProgress)
                        .offset(y: -lockProgress * 3)
                }
                .frame(width: 40, height: 60)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .environment(\.colorScheme, .dark)
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.2), lineWidth: 1))
                .scaleEffect(1 + lockProgress * 0.06)
                .offset(y: -lockProgress * 10)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 46)
        }
        .allowsHitTesting(false)
    }

    /// Torch toggle as a small dark chip (Telegram's bottom-left flash button).
    /// Back lens lights the real LED; front lens flips on the near-white
    /// screen-flash overlay. Tinted gold when armed.
    private var torchChip: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            camera.toggleTorch()
        } label: {
            Image(systemName: camera.torchOn ? "bolt.fill" : "bolt.slash.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(camera.torchOn ? Color(red: 1, green: 0.84, blue: 0) : .white)
                .frame(width: 46, height: 46)
                .background {
                    if camera.torchOn {
                        Circle().fill(Color(red: 1, green: 0.84, blue: 0).opacity(0.18))
                    } else {
                        Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                    }
                }
                .overlay(Circle().stroke(camera.torchOn ? Color(red: 1, green: 0.84, blue: 0).opacity(0.55)
                                                         : .white.opacity(0.12),
                                         lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(!camera.available)
    }

    /// Small dark circular chip used for flip (and the like) in the locked bar.
    private func roundChip(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(.ultraThinMaterial, in: Circle())
                .environment(\.colorScheme, .dark)
                .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    // MARK: Actions

    /// M:SS,CC timer (minutes:seconds,centiseconds) — Telegram's recording
    /// readout (e.g. "0:07,30").
    private func fmtCenti(_ t: Double) -> String {
        let total = max(0, t)
        let m = Int(total) / 60
        let s = Int(total) % 60
        let cc = Int((total - floor(total)) * 100)
        return String(format: "%d:%02d,%02d", m, s, cc)
    }

    /// Begin capture exactly once, the moment the camera is live AND the session
    /// is active (held or locked) — the recorder opens already recording. A
    /// 0.03s tick advances the centisecond timer + the progress ring; it stops
    /// counting while paused and caps the take at 60s.
    private func maybeStartRecording() {
        guard !recordingStarted, camera.available, bus.phase != .idle else { return }
        recordingStarted = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        recTime = 0
        camera.startRecording()
        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { _ in
            guard !camera.isPaused else { return }
            recTime = min(60, recTime + 0.03)
            if recTime >= 60 { stopAndSend() }       // 60s cap (Telegram)
        }
    }

    /// The composer released the hold: send (unlocked) or discard (slid left).
    /// A locked release does nothing here — the locked bar's SEND drives that.
    private func handleFinish(_ finish: CircleRecordBus.Finish?) {
        guard let finish else { return }
        bus.finish = nil
        switch finish {
        case .send:   stopAndSend()
        case .cancel: discardAndClose()
        }
    }

    /// Flip during a recording swaps ONLY the capture session's video input —
    /// the `AVAssetWriter` keeps appending to the same file, so the recording
    /// continues unbroken on the new lens (no stop/restart, no second file,
    /// no segment). Flip while idle just swaps the lens.
    private func flipAction() {
        camera.flip()
        zoomAtGestureStart = 1.0
        zoomDisplay = 1.0
        zoomPinching = false
    }

    /// Pause / resume the locked recording (Telegram's pause button). The writer
    /// stops taking frames while paused and stitches the timeline back together
    /// on resume, so the take has no gap. The timer + ring freeze with it.
    private func togglePause() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if camera.isPaused { camera.resumeRecording() } else { camera.pauseRecording() }
    }

    /// Stop the writer and send the take immediately — both the unlocked
    /// release-to-send path and the locked SEND button land here (Telegram has
    /// no separate review step).
    private func stopAndSend() {
        guard recordingStarted else { discardAndClose(); return }   // released before capture began
        timer?.invalidate(); timer = nil
        let secs = Int(recTime.rounded())
        camera.stopRecording { url in
            if let url {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onRecorded(url, secs)
                closeRecorder()
            } else {
                discardAndClose()
            }
        }
    }

    private func discardAndClose() {
        timer?.invalidate(); timer = nil
        if camera.isRecording { camera.stopRecording { _ in } }
        closeRecorder()
    }

    /// Fade out (animateOut) then tear down the shared session — the cover is
    /// bound to `bus.isActive`, so resetting it dismisses the cover.
    private func closeRecorder() {
        animateOut { bus.reset() }
    }
}

// MARK: - Camera plumbing

/// Front-camera round recorder backed by `AVAssetWriter` + sample-buffer
/// data outputs (NOT `AVCaptureMovieFileOutput`).
///
/// Why the writer route: with a movie-file output, a mid-record camera flip
/// HAS to stop the current file and start a new one (`AVCaptureMovieFileOutput`
/// can't hot-swap its source while writing), which forces server-side segment
/// concat — and that second file routinely lands 0-byte / never-finalized
/// because `stopRecording` returns before the file is flushed and the session
/// reconfigure races the next `startRecording`. The user then only ever sees
/// the pre-flip footage (the confirmed prod bug).
///
/// Here, video frames arrive on `AVCaptureVideoDataOutput` and audio on
/// `AVCaptureAudioDataOutput`; we append every sample buffer to ONE
/// `AVAssetWriter`. Flipping the camera swaps only the session's video INPUT
/// inside a begin/commit block — the writer keeps appending to the SAME file
/// without interruption. The result is one continuous mp4 (mic + both lenses),
/// so there are no segments, no concat, and no upload race. This is how
/// Telegram records flip-while-recording circles.
@MainActor
final class CircleCameraController: NSObject, ObservableObject {
    @Published var available = false
    @Published var isRecording = false
    /// True while a locked recording is paused (writer stops taking frames; the
    /// take's timeline is stitched back together on resume).
    @Published private(set) var isPaused = false
    @Published private(set) var position: AVCaptureDevice.Position = .front
    /// Torch UI state. For the BACK lens this drives the real LED via
    /// `AVCaptureDevice.torchMode`; for the FRONT lens (no LED) the view
    /// shows a near-white full-screen overlay (screen-flash) instead —
    /// `torchIsScreenFlash` tells the view which mode is active.
    @Published private(set) var torchOn = false

    let session = AVCaptureSession()

    // These are immutable references created once at init, so they're safe to
    // read from the nonisolated capture delegate (the delegate compares
    // `output === videoOutput` to route buffers).
    nonisolated let videoOutput = AVCaptureVideoDataOutput()
    nonisolated let audioOutput = AVCaptureAudioDataOutput()
    /// All capture-callback + writer work hops onto this serial queue so the
    /// sample-buffer stream and the writer's state machine never race the
    /// main actor (config / flip / start / stop all funnel through here).
    nonisolated let sampleQueue = DispatchQueue(label: "circle.camera.samples")

    private var videoInput: AVCaptureDeviceInput?

    /// Live capture-device zoom factor, kept so a pinch can accumulate from
    /// the current value and so `flip()` can reset it (front/back lenses have
    /// different zoom ranges). Always reflects what the ACTIVE device is set
    /// to; never below 1.0.
    @Published private(set) var zoom: CGFloat = 1.0

    // Writer state — touched ONLY on `sampleQueue` (manual serialization), so
    // it's deliberately isolated off the main actor. Every read/write lives
    // either in a `sampleQueue.async` block or in the capture delegate (which
    // the session also runs on `sampleQueue`), so no two ever overlap.
    nonisolated(unsafe) private var writer: AVAssetWriter?
    nonisolated(unsafe) private var writerVideoInput: AVAssetWriterInput?
    nonisolated(unsafe) private var writerAudioInput: AVAssetWriterInput?
    nonisolated(unsafe) private var sessionStarted = false
    nonisolated(unsafe) private var recording = false
    nonisolated(unsafe) private var outputURL: URL?

    // Pause/resume bookkeeping — touched ONLY on `sampleQueue`. While `paused`
    // is set, captured buffers are dropped; on resume the gap is folded into
    // `timeOffset`, which is subtracted from every buffer's timestamps so the
    // written timeline is continuous (no paused dead-air). `lastSourcePTS` is
    // the source-clock end time of the last appended buffer; `resuming` flags
    // the first buffer after a resume so the offset is recomputed once.
    nonisolated(unsafe) private var paused = false
    nonisolated(unsafe) private var resuming = false
    nonisolated(unsafe) private var timeOffset = CMTime.zero
    nonisolated(unsafe) private var lastSourcePTS = CMTime.invalid

    /// The front camera has no LED — its "torch" is a bright screen overlay.
    var torchIsScreenFlash: Bool { position == .front }

    /// Pause the in-flight recording (locked mode). Frames stop being written;
    /// the capture session keeps running so the live preview continues.
    func pauseRecording() {
        guard isRecording, !isPaused else { return }
        isPaused = true
        sampleQueue.async { [weak self] in self?.paused = true }
    }

    /// Resume after a pause. The next captured buffer recomputes `timeOffset` so
    /// the written timeline picks up right where it left off.
    func resumeRecording() {
        guard isRecording, isPaused else { return }
        isPaused = false
        sampleQueue.async { [weak self] in
            self?.paused = false
            self?.resuming = true
        }
    }

    func configure() async {
        let videoOK = await AVCaptureDevice.requestAccess(for: .video)
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        guard videoOK else { available = false; return }

        session.beginConfiguration()
        session.sessionPreset = .high
        if let input = Self.cameraInput(position: .front), session.canAddInput(input) {
            session.addInput(input)
            videoInput = input
        } else {
            session.commitConfiguration(); available = false; return
        }
        if let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(micInput) {
            session.addInput(micInput)
        }

        videoOutput.alwaysDiscardsLateVideoFrames = false
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ]
        videoOutput.setSampleBufferDelegate(self, queue: sampleQueue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }

        audioOutput.setSampleBufferDelegate(self, queue: sampleQueue)
        if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }

        applyVideoConnectionGeometry()
        session.commitConfiguration()

        let s = session
        await Task.detached { s.startRunning() }.value
        available = true
    }

    /// Flip lenses by swapping ONLY the video input on the SAME running
    /// session inside a begin/commit block — never tear it down (the iOS-26
    /// Fig-queue abort rule). The `AVAssetWriter` is untouched, so frames from
    /// the new lens keep appending to the SAME in-flight file: the recording
    /// continues seamlessly across the flip (Telegram-exact, one file, no
    /// segments).
    func flip() {
        guard available else { return }
        let next: AVCaptureDevice.Position = position == .front ? .back : .front
        guard let newInput = Self.cameraInput(position: next) else { return }
        session.beginConfiguration()
        if let old = videoInput { session.removeInput(old) }
        if session.canAddInput(newInput) {
            session.addInput(newInput)
            videoInput = newInput
            position = next
        } else if let old = videoInput, session.canAddInput(old) {
            // New lens rejected — restore the previous input so the running
            // session (and the in-flight recording) keeps a video source.
            session.addInput(old)
        }
        applyVideoConnectionGeometry()
        session.commitConfiguration()
        // Reset zoom to 1.0 on the new lens — front/back have different zoom
        // ranges, so a value carried over could be out of range or read wrong.
        // Setting it on the now-active device keeps the published `zoom` (and
        // the recorder's indicator) honest.
        zoom = 1.0
        if let device = videoInput?.device,
           (try? device.lockForConfiguration()) != nil {
            device.videoZoomFactor = 1.0
            device.unlockForConfiguration()
        }
        // Re-sync the torch to the new lens: the back LED follows `torchOn`;
        // the front lens has no LED so the view's screen-flash overlay takes
        // over (it keys off `torchOn` + `torchIsScreenFlash`).
        applyTorch()
    }

    /// Keep the video-data connection upright and mirror the front lens so the
    /// written frames match the preview. Run inside the session's
    /// begin/commit block (config + every flip).
    private func applyVideoConnectionGeometry() {
        guard let connection = videoOutput.connection(with: .video) else { return }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = (position == .front)
        }
        if #available(iOS 17.0, *) {
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        } else if connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }
    }

    private static func cameraInput(position: AVCaptureDevice.Position) -> AVCaptureDeviceInput? {
        guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: cam) else { return nil }
        return input
    }

    /// Toggle the torch. BACK lens → drive the real LED; FRONT lens → the
    /// view paints a near-white screen-flash overlay (copying Telegram's /
    /// iOS Camera's selfie-flash trick — the front sensor has no LED).
    func toggleTorch() {
        torchOn.toggle()
        applyTorch()
    }

    /// Push the current `torchOn` state to the LED hardware when the BACK
    /// lens is active. A no-op for the front lens (handled by the overlay)
    /// and on devices without a torch. Re-run after a flip so the LED state
    /// follows the lens.
    private func applyTorch() {
        guard let device = videoInput?.device, device.hasTorch else { return }
        // Only the back lens has a usable LED. On the front lens the desired
        // hardware state is always OFF (the screen-flash overlay covers it).
        let want: AVCaptureDevice.TorchMode =
            (position == .back && torchOn && device.isTorchAvailable) ? .on : .off
        guard device.torchMode != want else { return }
        guard (try? device.lockForConfiguration()) != nil else { return }
        device.torchMode = want
        device.unlockForConfiguration()
    }

    /// Set the LIVE capture-device zoom (Telegram-style pinch-to-zoom). Clamps
    /// the requested factor to `[1.0, min(activeFormat.videoMaxZoomFactor, 8.0)]`
    /// — never below 1.0, capped at ~8x — and assigns `videoZoomFactor` directly
    /// (NOT a ramp) so a pinch feels instantly live. The active device is locked
    /// for configuration on the session's serial queue so the main thread is
    /// never blocked, and the committed value is mirrored back to `zoom` on the
    /// main actor so the next pinch accumulates from it and the indicator updates.
    /// Works before AND during recording: it only changes the live capture
    /// device, and the `AVAssetWriter` simply records whatever the device emits.
    func setZoom(_ factor: CGFloat) {
        guard available, let device = videoInput?.device else { return }
        sampleQueue.async { [weak self] in
            guard let self else { return }
            let maxZoom = min(device.activeFormat.videoMaxZoomFactor, 8.0)
            let clamped = max(1.0, min(factor, maxZoom))
            guard (try? device.lockForConfiguration()) != nil else { return }
            device.videoZoomFactor = clamped
            device.unlockForConfiguration()
            DispatchQueue.main.async { self.zoom = clamped }
        }
    }

    /// Begin a fresh recording into ONE file. The writer is created lazily on
    /// the first VIDEO sample buffer (we need its dimensions to size the
    /// writer input), and the writer session start time is taken from that
    /// first buffer's PTS — so audio that arrives slightly earlier is dropped
    /// rather than starting the timeline before any video.
    func startRecording() {
        guard available, !isRecording else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp4")
        isRecording = true
        isPaused = false
        sampleQueue.async { [weak self] in
            guard let self else { return }
            self.outputURL = url
            self.writer = nil
            self.writerVideoInput = nil
            self.writerAudioInput = nil
            self.sessionStarted = false
            self.recording = true
            self.paused = false
            self.resuming = false
            self.timeOffset = .zero
            self.lastSourcePTS = .invalid
        }
    }

    /// Finish the in-flight recording and hand back the single continuous
    /// file. Drains the writer on `sampleQueue` so no sample buffer is in
    /// flight when we call `finishWriting`.
    func stopRecording(_ completion: @escaping (URL?) -> Void) {
        guard isRecording else { completion(nil); return }
        isRecording = false
        sampleQueue.async { [weak self] in
            guard let self else { DispatchQueue.main.async { completion(nil) }; return }
            self.recording = false
            guard let writer = self.writer, writer.status == .writing else {
                // Never got a usable frame — nothing to ship.
                self.resetWriterState()
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.writerVideoInput?.markAsFinished()
            self.writerAudioInput?.markAsFinished()
            let url = self.outputURL
            // Drop our handles to this writer NOW (on the same serial queue),
            // so the finishWriting completion never has to reach back and clear
            // shared state — a re-take that started a fresh writer in the
            // meantime is left untouched.
            self.resetWriterState()
            writer.finishWriting {
                let ok = writer.status == .completed
                DispatchQueue.main.async { completion(ok ? url : nil) }
            }
        }
    }

    /// Tear down the writer state. ONLY call on `sampleQueue`.
    nonisolated private func resetWriterState() {
        writer = nil
        writerVideoInput = nil
        writerAudioInput = nil
        sessionStarted = false
        recording = false
        outputURL = nil
        paused = false
        resuming = false
        timeOffset = .zero
        lastSourcePTS = .invalid
    }

    func teardown() {
        // Drop the LED before tearing down so the torch never stays lit after
        // the recorder closes.
        torchOn = false
        applyTorch()
        sampleQueue.async { [weak self] in self?.resetWriterState() }
        if session.isRunning { session.stopRunning() }
    }

    // MARK: Writer creation (on sampleQueue)

    /// Lazily build the writer the first time a VIDEO sample buffer arrives,
    /// sized to that buffer's real dimensions. Returns true once the writer is
    /// ready to take buffers. ONLY call on `sampleQueue`.
    nonisolated private func ensureWriter(forVideo sampleBuffer: CMSampleBuffer) -> Bool {
        if let writer, writer.status == .writing { return true }
        if writer != nil { return false }
        guard let url = outputURL,
              let fmt = CMSampleBufferGetFormatDescription(sampleBuffer) else { return false }
        let dims = CMVideoFormatDescriptionGetDimensions(fmt)
        let w = Int(dims.width), h = Int(dims.height)
        guard w > 0, h > 0 else { return false }
        guard let aw = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 3_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vIn.expectsMediaDataInRealTime = true
        if aw.canAdd(vIn) { aw.add(vIn) }

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 44_100,
            AVEncoderBitRateKey: 64_000,
        ]
        let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        aIn.expectsMediaDataInRealTime = true
        if aw.canAdd(aIn) { aw.add(aIn) }

        guard aw.startWriting() else { return false }
        writer = aw
        writerVideoInput = vIn
        writerAudioInput = aIn
        return true
    }
}

// MARK: - Sample-buffer capture → single continuous writer

extension CircleCameraController: AVCaptureVideoDataOutputSampleBufferDelegate,
                                  AVCaptureAudioDataOutputSampleBufferDelegate {
    /// Append every captured buffer to the SAME writer. Runs on `sampleQueue`.
    /// The first video buffer creates the writer + starts its session clock;
    /// audio that arrives before that is dropped so the timeline always begins
    /// on a video frame. A mid-record camera flip changes which lens produces
    /// the video buffers but the writer (and file) never change, so the clip
    /// stays continuous across flips.
    nonisolated func captureOutput(_ output: AVCaptureOutput,
                                   didOutput sampleBuffer: CMSampleBuffer,
                                   from connection: AVCaptureConnection) {
        guard recording, !paused, CMSampleBufferDataIsReady(sampleBuffer) else { return }
        let isVideo = (output === videoOutput)

        // First buffer after a resume: fold the paused gap into `timeOffset` so
        // the written timeline continues seamlessly from the last frame.
        let srcPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if resuming {
            if lastSourcePTS.isValid {
                timeOffset = CMTimeAdd(timeOffset, CMTimeSubtract(srcPTS, lastSourcePTS))
            }
            resuming = false
        }
        // Shift this buffer's timestamps back by the accumulated paused time.
        let buffer = (timeOffset == .zero) ? sampleBuffer
                                           : Self.adjustTiming(sampleBuffer, by: timeOffset)

        if isVideo {
            guard ensureWriter(forVideo: buffer) else { return }
            if !sessionStarted {
                writer?.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(buffer))
                sessionStarted = true
            }
            if let input = writerVideoInput, input.isReadyForMoreMediaData {
                input.append(buffer)
            }
        } else {
            // Audio: only append once the writer exists AND its clock has been
            // started by a video frame.
            guard sessionStarted, writer?.status == .writing else { return }
            if let input = writerAudioInput, input.isReadyForMoreMediaData {
                input.append(buffer)
            }
        }

        // Track the SOURCE-clock end of the last buffer we took, so a later
        // resume can measure the paused gap against real time.
        let dur = CMSampleBufferGetDuration(sampleBuffer)
        lastSourcePTS = (dur.isValid && dur.isNumeric) ? CMTimeAdd(srcPTS, dur) : srcPTS
    }

    /// Return a copy of `sample` with every timestamp shifted earlier by
    /// `offset` (used to remove paused dead-air from the written timeline).
    nonisolated private static func adjustTiming(_ sample: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return sample }
        var info = [CMSampleTimingInfo](
            repeating: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid),
            count: Int(count))
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &info, entriesNeededOut: &count)
        for i in 0..<Int(count) {
            if info[i].presentationTimeStamp.isValid {
                info[i].presentationTimeStamp = CMTimeSubtract(info[i].presentationTimeStamp, offset)
            }
            if info[i].decodeTimeStamp.isValid {
                info[i].decodeTimeStamp = CMTimeSubtract(info[i].decodeTimeStamp, offset)
            }
        }
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault,
                                              sampleBuffer: sample,
                                              sampleTimingEntryCount: count,
                                              sampleTimingArray: &info,
                                              sampleBufferOut: &out)
        return out ?? sample
    }
}

/// UIKit preview layer bridged into SwiftUI.
struct CircleCameraPreview: UIViewRepresentable {
    let controller: CircleCameraController

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.videoPreviewLayer.session = controller.session
        v.videoPreviewLayer.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
