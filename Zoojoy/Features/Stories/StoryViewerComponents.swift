import SwiftUI
import AVKit
import Combine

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

/// AsyncImage that fits (contain) on a black canvas. Reports `onLoaded`
/// the moment the decoded image (or a failure fallback) is on screen so
/// the viewer's progress timer only starts on a real frame.
struct StoryContainImage: View {
    let url: URL
    var onLoaded: (() -> Void)? = nil
    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFit()
                    .onAppear { onLoaded?() }
            case .failure:
                // Don't hang the story on a broken image — let it proceed.
                Color(white: 0.1).onAppear { onLoaded?() }
            case .empty:
                ProgressView().tint(.white)
            @unknown default:
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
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
        .onAppear { index = 0; restartTimer() }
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
            ZStack(alignment: .leading) {
                bar
                label
            }
            .background(Color.white.opacity(0.08))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(borderColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(isMyStory)
    }
}
