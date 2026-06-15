import SwiftUI
import ImageIO
import QuartzCore

/// Reusable animated-image view. Async-loads the URL's bytes; if the data
/// is an animated image (GIF / animated WebP / APNG — detected via
/// `CGImageSourceGetCount > 1`), plays the frames at their real per-frame
/// delays and loops forever; otherwise renders the single static frame.
/// Resizes to fill its frame via `aspectRatio(contentMode)` (like
/// `AsyncImage` with `.resizable().scaledToFill()` / `.scaledToFit()`), and
/// the caller clips / frames it. While loading or on failure it renders
/// `Color.clear`, so the caller's own fallback shows behind it.
///
///     AnimatedImage(url: avatarURL, contentMode: .fill)            // caller clips to Circle
///     AnimatedImage(url: emojiURL, contentMode: .fit).frame(width: 22, height: 22)
struct AnimatedImage: View {
    private let url: URL?
    private let contentMode: SwiftUI.ContentMode

    init(url: URL?, contentMode: SwiftUI.ContentMode = .fill) {
        self.url = url
        self.contentMode = contentMode
    }

    @StateObject private var animator = AnimatedImageAnimator()

    var body: some View {
        Group {
            if let cg = animator.currentFrame {
                Image(decorative: cg, scale: 1, orientation: .up)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color.clear
            }
        }
        .task(id: url?.absoluteString) { await animator.load(url) }
        .onDisappear { animator.stop() }
    }
}

/// Drives one `AnimatedImage`: holds the decoded frames and the current
/// frame index, and advances the index off the shared main-run-loop ticker
/// at the frames' real delays. A reference type so SwiftUI observes the
/// per-frame index change.
@MainActor
private final class AnimatedImageAnimator: ObservableObject {
    @Published private(set) var currentFrame: CGImage?

    private var frames: [AnimatedImageFrames.Frame] = []
    private var frameIndex = 0
    private var accumulated: Double = 0
    private var loadedKey: String?
    private var subscribed = false

    func load(_ url: URL?) async {
        guard let url else {
            reset()
            return
        }
        let key = url.absoluteString
        if loadedKey == key, !frames.isEmpty { return }
        // A new source: drop any running animation before swapping frames.
        stop()
        let decoded = await AnimatedImageFrames.frames(for: url)
        // Guard against a stale decode resolving after the URL changed.
        guard !decoded.isEmpty else {
            reset()
            return
        }
        frames = decoded
        frameIndex = 0
        accumulated = 0
        loadedKey = key
        currentFrame = decoded[0].image
        if decoded.count > 1 { start() }
    }

    func stop() {
        if subscribed {
            AnimatedImageTicker.shared.unsubscribe(id: ObjectIdentifier(self))
            subscribed = false
        }
    }

    private func reset() {
        stop()
        frames = []
        frameIndex = 0
        accumulated = 0
        loadedKey = nil
        currentFrame = nil
    }

    private func start() {
        guard !subscribed else { return }
        subscribed = true
        AnimatedImageTicker.shared.subscribe(id: ObjectIdentifier(self)) { [weak self] delta in
            self?.advance(by: delta)
        }
    }

    private func advance(by delta: Double) {
        guard frames.count > 1 else { return }
        accumulated += delta
        var idx = frameIndex
        var steps = 0
        while accumulated >= frames[idx].delay, steps < frames.count {
            accumulated -= frames[idx].delay
            idx = (idx + 1) % frames.count
            steps += 1
        }
        if idx != frameIndex {
            frameIndex = idx
            currentFrame = frames[idx].image
        }
    }
}

/// A single main-run-loop timer shared by every `AnimatedImage`: one timer
/// drives all animating images, stepping each subscriber by the elapsed
/// wall-clock delta. Subscribers detach on disappear; the timer stops once
/// the last subscriber leaves.
@MainActor
private final class AnimatedImageTicker {
    static let shared = AnimatedImageTicker()

    private var subscribers: [ObjectIdentifier: (Double) -> Void] = [:]
    private var timer: Timer?
    private var lastTick: CFTimeInterval = 0

    func subscribe(id: ObjectIdentifier, _ step: @escaping (Double) -> Void) {
        subscribers[id] = step
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func unsubscribe(id: ObjectIdentifier) {
        subscribers[id] = nil
        if subscribers.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let delta = max(0, now - lastTick)
        lastTick = now
        for step in subscribers.values { step(delta) }
    }
}

/// Off-main ImageIO frame decode with an in-memory cache keyed by URL
/// string. A non-animated image decodes to a single frame; a decode
/// failure yields an empty array so the caller falls back to `Color.clear`.
enum AnimatedImageFrames {
    struct Frame {
        let image: CGImage
        /// Per-frame display delay in seconds (>= a small floor).
        let delay: Double
    }

    private static let cache = NSCache<NSString, CacheBox>()

    private final class CacheBox {
        let frames: [Frame]
        init(_ frames: [Frame]) { self.frames = frames }
    }

    static func frames(for url: URL) async -> [Frame] {
        let key = url.absoluteString as NSString
        if let box = cache.object(forKey: key) { return box.frames }
        let decoded = await Task.detached(priority: .userInitiated) { () -> [Frame] in
            guard let data = try? Data(contentsOf: url) else { return [] }
            return decode(data)
        }.value
        if !decoded.isEmpty {
            cache.setObject(CacheBox(decoded), forKey: key)
        }
        return decoded
    }

    /// Decode every frame from the data. Reads real per-frame delays from
    /// the GIF / WebP / PNG (APNG) dictionaries, preferring the unclamped
    /// delay; defaults to ~0.1s when absent or implausibly small.
    private static func decode(_ data: Data) -> [Frame] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return [] }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return [] }

        var result: [Frame] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            guard let cg = CGImageSourceCreateImageAtIndex(source, i, nil) else { continue }
            let delay = count > 1 ? frameDelay(source: source, index: i) : 0.1
            result.append(Frame(image: cg, delay: delay))
        }
        return result
    }

    private static func frameDelay(source: CGImageSource, index: Int) -> Double {
        let defaultDelay = 0.1
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return defaultDelay
        }

        func read(_ dictKey: CFString) -> Double? {
            guard let dict = props[dictKey] as? [CFString: Any] else { return nil }
            if let v = dict[kCGImagePropertyGIFUnclampedDelayTime] as? Double, v > 0 { return v }
            if let v = dict[kCGImagePropertyGIFDelayTime] as? Double, v > 0 { return v }
            if let v = dict[kCGImagePropertyAPNGUnclampedDelayTime] as? Double, v > 0 { return v }
            if let v = dict[kCGImagePropertyAPNGDelayTime] as? Double, v > 0 { return v }
            if let v = dict[kCGImagePropertyWebPUnclampedDelayTime] as? Double, v > 0 { return v }
            if let v = dict[kCGImagePropertyWebPDelayTime] as? Double, v > 0 { return v }
            return nil
        }

        let delay = read(kCGImagePropertyGIFDictionary)
            ?? read(kCGImagePropertyPNGDictionary)
            ?? read(kCGImagePropertyWebPDictionary)
            ?? defaultDelay

        // Clamp absurdly small delays the way browsers do (avoids 0fps spin).
        return delay < 0.011 ? defaultDelay : delay
    }
}
