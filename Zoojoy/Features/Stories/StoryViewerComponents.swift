import SwiftUI
import AVKit
import Combine
import ImageIO

// MARK: - Media

/// Renders the current story's media: video, multi-photo carousel, or a
/// single photo. Sizes with `contain` so portraits never crop.
struct StoryMedia: View {
    let story: Story
    let paused: Bool
    let onDurationKnown: (Double) -> Void
    let onProgress: (Double, Double) -> Void
    /// Fired once the current frame's media is actually on screen. The
    /// video branch reports readiness via the first onProgress callback,
    /// so only the photo branches wire this up.
    var onLoaded: (() -> Void)? = nil

    var body: some View {
        if story.isVideo, let url = story.videoURL {
            StoryVideoPlayer(url: url, paused: paused,
                             onDurationKnown: onDurationKnown, onProgress: onProgress)
        } else {
            let frames = story.frameURLs
            if frames.count > 1 {
                StoryPhotoCarousel(frames: frames, paused: paused, onFirstFrameLoaded: onLoaded)
            } else if let url = frames.first {
                StoryContainImage(url: url, onLoaded: onLoaded)
            } else {
                // No media at all — proceed so the story doesn't hang.
                Color(white: 0.1).onAppear { onLoaded?() }
            }
        }
    }
}

/// Disk + memory cache and downsampling loader for story frames. A bare
/// `AsyncImage(url:)` was the cause of the "story photo loads very slowly"
/// report on three counts, all fixed here:
///   • It decodes the FULL-RES original — a multi-megapixel camera photo —
///     even though the frame only ever paints screen-sized. `downsample`
///     uses ImageIO to decode straight to a screen-sized bitmap, a fraction
///     of the CPU and memory.
///   • The shared `URLCache` refuses to persist any single response larger
///     than a slice of its capacity, so multi-megabyte story JPEGs were
///     re-fetched on every view. Raw bytes are cached on disk here, keyed by
///     a query-stripped stable key, so a second view (or a relaunch) skips
///     the network entirely.
///   • The decoded, downsized image is memoised in an `NSCache`, so
///     re-entering a story paints instantly with no decode at all.
final class StoryImageCache: @unchecked Sendable {
    static let shared = StoryImageCache()

    private let memory = NSCache<NSString, UIImage>()
    private let dir: URL

    private init() {
        memory.countLimit = 80
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("zoojoy-story-media", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// Query-stripped key: story media URLs are stable media paths, so a
    /// `?v=` cache-bust hint must not fork the slot.
    private func key(_ url: URL) -> NSString {
        let s = url.absoluteString
        if let q = s.firstIndex(of: "?") { return String(s[..<q]) as NSString }
        return s as NSString
    }

    private func diskURL(_ url: URL) -> URL {
        var h: UInt64 = 1469598103934665603
        for b in (key(url) as String).utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return dir.appendingPathComponent(String(format: "img-%016llx.jpg", h))
    }

    /// Synchronous in-memory hit for an instant first paint on re-entry.
    func cachedImage(for url: URL) -> UIImage? { memory.object(forKey: key(url)) }

    /// Memory → disk → network, decoding straight to a bitmap no larger than
    /// `maxPixel` on its longest edge. Never throws; nil on failure.
    func image(for url: URL, maxPixel: CGFloat) async -> UIImage? {
        let k = key(url)
        if let img = memory.object(forKey: k) { return img }
        let disk = diskURL(url)
        if let img = await Self.decodeFile(disk, maxPixel: maxPixel) {
            memory.setObject(img, forKey: k)
            return img
        }
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let img = await Self.decodeData(data, maxPixel: maxPixel) else {
            return nil
        }
        try? data.write(to: disk, options: .atomic)
        memory.setObject(img, forKey: k)
        return img
    }

    /// Warm the cache for a frame that's about to be shown.
    func prefetch(_ url: URL, maxPixel: CGFloat) {
        if memory.object(forKey: key(url)) != nil { return }
        Task.detached(priority: .utility) { _ = await self.image(for: url, maxPixel: maxPixel) }
    }

    private static func decodeFile(_ url: URL, maxPixel: CGFloat) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return downsample(data, maxPixel: maxPixel)
        }.value
    }

    private static func decodeData(_ data: Data, maxPixel: CGFloat) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { downsample(data, maxPixel: maxPixel) }.value
    }

    /// Decode `data` straight to a bitmap no larger than `maxPixel` on its
    /// longest edge — ImageIO never inflates the full original into memory.
    private static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard maxPixel > 0,
              let src = CGImageSourceCreateWithData(data as CFData,
                                                    [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return UIImage(data: data)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }
}

/// Fits (contain) a story frame on a black canvas, loading through
/// `StoryImageCache` (downsample + disk/memory cache) instead of a bare
/// `AsyncImage` so the photo paints fast and re-entry is instant. Reports
/// `onLoaded` the moment the frame (or a failure fallback) resolves, so the
/// viewer's progress timer only starts on a real frame and never hangs.
struct StoryContainImage: View {
    let url: URL
    var onLoaded: (() -> Void)? = nil

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if failed {
                // Don't hang the story on a broken image — let it proceed.
                Color(white: 0.1)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .task(id: url) { await load() }
    }

    private func load() async {
        // Instant repaint when the decoded frame is already resident — a
        // re-entered story never spins or re-decodes.
        if let cached = StoryImageCache.shared.cachedImage(for: url) {
            image = cached
            onLoaded?()
            return
        }
        let b = UIScreen.main.bounds
        let target = max(b.width, b.height) * UIScreen.main.scale
        let loaded = await StoryImageCache.shared.image(for: url, maxPixel: target)
        if Task.isCancelled { return }
        if let loaded { image = loaded } else { failed = true }
        // Success or failure, the frame is resolved — release the story timer.
        onLoaded?()
    }
}

/// Multi-photo carousel — rotates frames within the current story.
/// The parent's progress bar handles advancing to the next story; this
/// only manages which frame is visible, splitting the story duration
/// evenly. Crossfades and pauses with `paused`.
struct StoryPhotoCarousel: View {
    let frames: [URL]
    let paused: Bool
    /// Fired once when the first frame is on screen — the viewer starts
    /// its progress timer off this, not the moment the carousel mounts.
    var onFirstFrameLoaded: (() -> Void)? = nil

    @State private var index = 0
    @State private var timer: AnyCancellable?
    /// True once frame 0 has actually loaded; gates frame rotation.
    @State private var firstLoaded = false

    var body: some View {
        ZStack {
            ForEach(Array(frames.enumerated()), id: \.offset) { i, url in
                StoryContainImage(url: url, onLoaded: i == 0 ? {
                    guard !firstLoaded else { return }
                    firstLoaded = true
                    onFirstFrameLoaded?()
                    restartTimer()
                } : nil)
                    .opacity(i == index ? 1 : 0)
                    .animation(.easeInOut(duration: 0.25), value: index)
            }
            VStack {
                Spacer()
                HStack(spacing: 4) {
                    ForEach(frames.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == index ? Color.white : Color.white.opacity(0.45))
                            .frame(width: i == index ? 14 : 5, height: 5)
                    }
                }
                .padding(.bottom, 220)
            }
            .allowsHitTesting(false)
        }
        .onAppear {
            index = 0
            restartTimer()
            let b = UIScreen.main.bounds
            let target = max(b.width, b.height) * UIScreen.main.scale
            for f in frames.dropFirst() { StoryImageCache.shared.prefetch(f, maxPixel: target) }
        }
        .onChange(of: paused) { restartTimer() }
        .onDisappear { timer?.cancel() }
    }

    private func restartTimer() {
        timer?.cancel()
        guard firstLoaded, !paused, frames.count > 1 else { return }
        // 7 s total split evenly across frames, min 0.8 s each.
        let perFrame = max(0.8, 7.0 / Double(frames.count))
        timer = Timer.publish(every: perFrame, on: .main, in: .common)
            .autoconnect()
            .sink { _ in
                if index < frames.count - 1 { index += 1 }
                else { timer?.cancel() }
            }
    }
}

/// AVPlayer-backed video with progress + duration callbacks and
/// pause/resume mirroring the parent's `paused`.
struct StoryVideoPlayer: UIViewControllerRepresentable {
    let url: URL
    let paused: Bool
    let onDurationKnown: (Double) -> Void
    let onProgress: (Double, Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        let player = AVPlayer(url: url)
        player.actionAtItemEnd = .pause
        controller.player = player
        controller.showsPlaybackControls = false
        controller.videoGravity = .resizeAspect
        controller.view.backgroundColor = .black
        context.coordinator.attach(player)
        player.play()
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        guard let player = controller.player else { return }
        if paused { player.pause() } else { player.play() }
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.detach()
        controller.player?.pause()
        controller.player = nil
    }

    final class Coordinator {
        private let parent: StoryVideoPlayer
        private weak var player: AVPlayer?
        private var timeObserver: Any?
        private var reportedDuration = false

        init(_ parent: StoryVideoPlayer) { self.parent = parent }

        func attach(_ player: AVPlayer) {
            self.player = player
            let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
            timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                guard let self, let item = player.currentItem else { return }
                let dur = item.duration.seconds
                guard dur.isFinite, dur > 0 else { return }
                if !self.reportedDuration {
                    self.reportedDuration = true
                    self.parent.onDurationKnown(dur)
                }
                self.parent.onProgress(time.seconds, dur)
            }
        }

        func detach() {
            if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
            timeObserver = nil
        }
    }
}

// MARK: - Tap zone

/// One third-width touch zone. A short tap fires `onTap`; a press held
/// past ~0.22 s pauses the story (`onHoldChange(true)`) and resumes on
/// release (`onHoldChange(false)`), mirroring the RN hold-to-pause.
struct StoryTapZone: View {
    let width: CGFloat
    let onTap: (() -> Void)?
    let onHoldChange: (Bool) -> Void

    @State private var pressing = false
    @State private var becameHold = false
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        Color.clear
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressing else { return }
                        pressing = true
                        becameHold = false
                        holdTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            if !Task.isCancelled {
                                becameHold = true
                                onHoldChange(true)
                            }
                        }
                    }
                    .onEnded { _ in
                        holdTask?.cancel()
                        pressing = false
                        if becameHold { onHoldChange(false) }
                        else { onTap?() }
                        becameHold = false
                    }
            )
    }
}

// MARK: - Progress segment

/// One slim segment of the top progress row. `fill` is 0…1.
struct StorySegmentBar: View {
    let fill: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white)
                    .frame(width: geo.size.width * min(1, max(0, fill)))
            }
        }
        .frame(height: 2.5)
        .clipShape(Capsule())
    }
}

// MARK: - Reactions

/// Non-owner emoji reaction row. Optimistically highlights the tapped
/// emoji for a beat, then reflects whatever the server returns.
struct StoryReactRow: View {
    let story: Story
    let onReact: (String) -> Void

    @State private var optimistic: String?

    var body: some View {
        HStack {
            ForEach(storyQuickReacts, id: \.self) { emoji in
                let mine = optimistic == emoji
                    || story.reactions.contains { $0.emoji == emoji && $0.mine }
                Button {
                    optimistic = emoji
                    onReact(emoji)
                    Task {
                        try? await Task.sleep(nanoseconds: 800_000_000)
                        if optimistic == emoji { optimistic = nil }
                    }
                } label: {
                    Text(emoji)
                        .font(.system(size: 22))
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(mine ? storyCoral.opacity(0.4) : .clear))
                }
                .buttonStyle(.plain)
                if emoji != storyQuickReacts.last { Spacer() }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .background(Capsule().fill(.black.opacity(0.45)))
    }
}

// MARK: - Poll

/// Glass poll card. Author sees read-only results; others vote (and
/// can change their vote). Bar width is proportional to share.
struct StoryPollCard: View {
    let poll: StoryPoll
    let isMyStory: Bool
    let onVote: (Int) -> Void

    private var total: Int { max(1, poll.totalVotes) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(poll.question)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .padding(.bottom, 4)

            ForEach(poll.options) { opt in
                StoryPollOptionRow(
                    option: opt,
                    percent: Int((Double(opt.count) / Double(total) * 100).rounded()),
                    mine: poll.myVote == opt.index,
                    isMyStory: isMyStory,
                    onVote: onVote
                )
            }

            Text(storyVotesLabel(poll.totalVotes))
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.65))
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.10)))
    }
}

/// One tappable poll option row with its proportional fill bar.
private struct StoryPollOptionRow: View {
    let option: StoryPoll.Option
    let percent: Int
    let mine: Bool
    let isMyStory: Bool
    let onVote: (Int) -> Void

    private var fillColor: Color {
        mine ? storyCoral.opacity(0.45) : Color.white.opacity(0.18)
    }

    private var borderColor: Color {
        mine ? storyCoral : .white.opacity(0.15)
    }

    private var bar: some View {
        GeometryReader { geo in
            fillColor.frame(width: geo.size.width * Double(percent) / 100)
        }
    }

    private var label: some View {
        HStack {
            Text(option.label)
                .font(.system(size: 13, weight: mine ? .bold : .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer()
            Text("\(percent)%")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    var body: some View {
        Button {
            if !isMyStory { onVote(option.index) }
        } label: {
            label
                .background(alignment: .leading) { bar }
                .background(Color.white.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(borderColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(isMyStory)
    }
}
