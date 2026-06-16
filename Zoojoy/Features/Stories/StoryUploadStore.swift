import SwiftUI
import UIKit

/// Shared owner of in-flight story uploads. The composer hands a built
/// `NewStory` payload here and dismisses; this store drives the multipart
/// POST in the background and publishes per-upload progress so the rail can
/// paint an animated "uploading" ring (Telegram-style) until the real story
/// lands in the feed on the next refetch.
@MainActor
final class StoryUploadStore: ObservableObject {
    static let shared = StoryUploadStore()
    private init() {}

    /// One optimistic uploading cell on the rail.
    struct Upload: Identifiable {
        let id = UUID()
        var author: StoryAuthor
        var preview: UIImage?
        var kind: StoryKind
        var progress: Double = 0   // 0…1 bytes-sent fraction
        var failed = false
    }

    @Published private(set) var uploads: [Upload] = []
    /// Incremented each time an upload SUCCEEDS so the rail can refetch the
    /// real story from the feed and drop the optimistic cell.
    @Published private(set) var completedTick = 0

    // Payloads kept out of @Published state (they hold image bytes) so a
    // failed upload can be retried without rebuilding from the composer.
    private var payloads: [UUID: StoriesAPI.NewStory] = [:]

    /// Add an upload and start it. The optimistic cell appears immediately;
    /// the POST streams in the background.
    func enqueue(payload: StoriesAPI.NewStory, author: StoryAuthor, preview: UIImage?) {
        let upload = Upload(author: author, preview: preview, kind: payload.kind)
        payloads[upload.id] = payload
        uploads.append(upload)
        Task { await run(upload.id) }
    }

    /// Re-fire a previously failed upload from its retained payload.
    func retry(_ id: UUID) {
        guard payloads[id] != nil, let i = idx(id) else { return }
        uploads[i].failed = false
        uploads[i].progress = 0
        Task { await run(id) }
    }

    /// Drop an upload + its payload (user dismissed the failed cell).
    func cancel(_ id: UUID) {
        payloads[id] = nil
        uploads.removeAll { $0.id == id }
    }

    private func run(_ id: UUID) async {
        guard let payload = payloads[id] else { return }
        do {
            _ = try await StoriesAPI.postStory(payload) { [weak self] p in
                Task { @MainActor in self?.setProgress(id, p) }
            }
            payloads[id] = nil
            uploads.removeAll { $0.id == id }
            completedTick &+= 1
        } catch {
            if let i = idx(id) { uploads[i].failed = true }
        }
    }

    private func setProgress(_ id: UUID, _ p: Double) {
        guard let i = idx(id) else { return }
        uploads[i].progress = min(1, max(0, p))
    }

    private func idx(_ id: UUID) -> Int? { uploads.firstIndex { $0.id == id } }
}
