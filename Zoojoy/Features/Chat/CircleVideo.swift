import SwiftUI
import AVKit
import AVFoundation

// MARK: - Circle playback bubble

/// Round video-message bubble. Tap to play the looped clip inside a
/// circular mask. Mirrors `components/chat/CircleVideoBubble.tsx`.
struct CircleVideoBubble: View {
    let url: URL?
    let duration: Int

    @State private var player: AVPlayer?
    @State private var playing = false

    private let size: CGFloat = 180

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
                    .disabled(true)
            } else {
                ZStack {
                    Color.black.opacity(0.85)
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.white)
                }
            }
            if duration > 0 && !playing {
                VStack {
                    Spacer()
                    Text(VoiceMessageView.fmt(duration))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(.bottom, 8)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.pink.opacity(0.4), lineWidth: 2))
        .onTapGesture { toggle() }
        .onDisappear { player?.pause() }
    }

    private func toggle() {
        guard let url else { return }
        if player == nil {
            let p = AVPlayer(url: url)
            NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                   object: p.currentItem, queue: .main) { _ in
                p.seek(to: .zero); p.play()
            }
            player = p
        }
        if playing { player?.pause() } else { player?.play() }
        playing.toggle()
    }
}

// MARK: - Circle recorder

/// Front-camera round video recorder. Records ≤60s to an mp4 and hands
/// the bytes to `ChatAPI.sendCircleVideo`. Audio is captured in the same
/// session (unlike the RN app, which split it for the vision-camera /
/// iOS 26 Fig-queue bug — a native AVCaptureMovieFileOutput session
/// doesn't hit that abort, so we keep mic + video in one file).
///
/// If the capture session can't be configured (simulator, no camera,
/// denied permission) the view shows a clear message and a close button
/// instead of crashing.
struct CircleRecorderView: View {
    let conversationId: Int
    /// Called with the new server Message on success.
    let onSent: (Message?) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CircleCameraController()
    @State private var uploading = false
    @State private var elapsed = 0
    @State private var timer: Timer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 24) {
                Spacer()
                if camera.available {
                    CircleCameraPreview(controller: camera)
                        .frame(width: 280, height: 280)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(camera.isRecording ? Color.red : Color.white.opacity(0.3),
                                                 lineWidth: 4))
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "video.slash").font(.system(size: 44)).foregroundStyle(.white)
                        Text("Камера недоступна").foregroundStyle(.white)
                    }
                    .frame(width: 280, height: 280)
                }

                if camera.isRecording {
                    Text(VoiceMessageView.fmt(elapsed))
                        .font(.title3.monospacedDigit()).foregroundStyle(.white)
                }
                Spacer()

                HStack(spacing: 40) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.title2).foregroundStyle(.white)
                            .frame(width: 56, height: 56).background(.white.opacity(0.15), in: Circle())
                    }
                    if camera.available {
                        Button { toggleRecord() } label: {
                            Circle()
                                .fill(camera.isRecording ? Color.white : Color.red)
                                .frame(width: 72, height: 72)
                                .overlay(
                                    Group {
                                        if camera.isRecording {
                                            RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 28, height: 28)
                                        }
                                    }
                                )
                        }
                        .disabled(uploading)
                    }
                    Color.clear.frame(width: 56, height: 56)
                }
                .padding(.bottom, 30)

                if uploading { ProgressView().tint(.white) }
            }
        }
        .task { await camera.configure() }
        .onDisappear { camera.teardown(); timer?.invalidate() }
    }

    private func toggleRecord() {
        if camera.isRecording {
            stopTimer()
            camera.stopRecording { url in
                guard let url, let data = try? Data(contentsOf: url) else { onSent(nil); dismiss(); return }
                uploading = true
                Task {
                    let msg = try? await ChatAPI.sendCircleVideo(conversationId,
                                                                 videoData: data, duration: elapsed)
                    uploading = false
                    onSent(msg)
                    dismiss()
                }
            }
        } else {
            elapsed = 0
            camera.startRecording()
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                elapsed += 1
                if elapsed >= 60 { toggleRecord() } // hard 60s cap
            }
        }
    }

    private func stopTimer() { timer?.invalidate(); timer = nil }
}

// MARK: - Camera plumbing

@MainActor
final class CircleCameraController: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    @Published var available = false
    @Published var isRecording = false

    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private var finishHandler: ((URL?) -> Void)?

    func configure() async {
        let videoOK = await AVCaptureDevice.requestAccess(for: .video)
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        guard videoOK else { available = false; return }

        session.beginConfiguration()
        session.sessionPreset = .high
        // Front camera + mic in one session.
        if let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
           let input = try? AVCaptureDeviceInput(device: cam), session.canAddInput(input) {
            session.addInput(input)
        } else {
            session.commitConfiguration(); available = false; return
        }
        if let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(micInput) {
            session.addInput(micInput)
        }
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()

        let s = session
        await Task.detached { s.startRunning() }.value
        available = true
    }

    func startRecording() {
        guard available, !output.isRecording else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mov")
        output.startRecording(to: url, recordingDelegate: self)
        isRecording = true
    }

    func stopRecording(_ completion: @escaping (URL?) -> Void) {
        guard output.isRecording else { completion(nil); return }
        finishHandler = completion
        output.stopRecording()
        isRecording = false
    }

    func teardown() {
        if session.isRunning { session.stopRunning() }
    }

    nonisolated func fileOutput(_ output: AVCaptureFileOutput,
                                didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection],
                                error: Error?) {
        Task { @MainActor in
            let handler = self.finishHandler
            self.finishHandler = nil
            handler?(error == nil ? outputFileURL : nil)
        }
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
