import Foundation
import Combine
import Photos

/// App-lifetime owner of every outgoing chat upload.
///
/// The queue lives ABOVE every screen. A conversation view is an OBSERVER: it
/// renders what this reports for its thread and never owns the work, so
/// leaving a conversation cannot abandon parts that have not gone out and
/// re-opening it cannot restart parts that are already moving.
///
/// Composition:
///   • `UploadQueueCore` — the state machine (one item per clientId, serial
///     preparation, adoption instead of restart).
///   • `BackgroundUploader` — a background URLSession, so the bytes keep
///     moving with the app off screen or terminated.
///   • `PendingOutbox` — the durable record; this is the only thing that
///     removes a row on success or flags it on a real reject.
@MainActor
final class UploadCenter: ObservableObject {
    static let shared = UploadCenter()

    enum Event {
        case progress(clientId: String, conversationId: Int, fraction: Double)
        /// The upload file exists now — repoint the optimistic bubble at it.
        case prepared(clientId: String, conversationId: Int, file: URL)
        /// Confirmed by the server. `cachedLocal` is the media-cache slot the
        /// sent bytes were copied into, so the bubble stays painted on re-entry.
        case landed(clientId: String, conversationId: Int, message: Message, cachedLocal: URL?)
        case failed(clientId: String, conversationId: Int)
    }

    /// Live phase per clientId. A screen being rebuilt reads this to paint an
    /// upload where it actually IS, instead of starting its ring over.
    @Published private(set) var phases: [String: UploadQueueCore.Phase] = [:]

    let events = PassthroughSubject<Event, Never>()

    private var core: UploadQueueCore!
    private var wired = false
    /// clientIds whose 401 we have already answered with a token refresh, so a
    /// genuinely revoked session fails instead of looping.
    private var refreshedOnce: Set<String> = []
    /// When a retry started, so a re-failure that happens instantly is still
    /// visible as a state change rather than as "the button did nothing".
    private var retryStartedAt: [String: Date] = [:]
    private var networkCancellable: AnyCancellable?

    private init() {}

    // MARK: - Wiring

    /// Idempotent. Every entry point calls it, so there is no ordering trap
    /// between app launch, a push wake-up, and the first send.
    func activate() {
        guard !wired else { return }
        wired = true

        core = UploadQueueCore(
            prepare: { row in await RestoredMediaPrep.file(for: row) },
            submit: { row, file in await UploadCenter.handOff(row, file) },
            emit: { event in
                // Buffered SYNCHRONOUSLY, in the order the queue produced it,
                // then drained on the main actor. Wrapping each event in its
                // own Task would leave the order to the scheduler, and
                // `prepared` arriving after `landed` (or `failed` before the
                // phase change it belongs to) silently loses state.
                Self.inbox.push(event)
                Task { @MainActor in UploadCenter.shared.drainInbox() }
            }
        )

        BackgroundUploader.shared.onProgress = { clientId, fraction in
            Task { @MainActor in
                await UploadCenter.shared.core.progress(clientId: clientId, fraction: fraction)
            }
        }
        BackgroundUploader.shared.onFinished = { clientId, status, body in
            Task { @MainActor in
                await UploadCenter.shared.finish(clientId: clientId, status: status, body: body)
            }
        }
        BackgroundUploader.shared.activate()

        networkCancellable = NetworkMonitor.shared.restored.sink { [weak self] in
            guard let core = self?.core else { return }
            Task { await core.resumeDeferred() }
        }

        Task { await rejoinRestoredTransfers() }
    }

    /// Transfers the OS carried while the app was suspended or dead. Adopting
    /// them means the chat screen, when it next opens, joins them instead of
    /// starting a second copy of the same part.
    private func rejoinRestoredTransfers() async {
        let ids = await BackgroundUploader.shared.restoredClientIds()
        let pending = PendingOutbox.shared.allPending()
        // Staged bodies whose send is neither pending nor in flight are debris
        // from a process that died between writing the body and finishing the
        // transfer; without this sweep Application Support grows forever.
        BackgroundUploader.shared.sweepBodies(keeping: Set(pending.map(\.clientId)).union(ids))
        var restored: [String: PendingMessage] = [:]
        for row in pending where ids.contains(row.clientId) {
            restored[row.clientId] = row
        }
        // Adopt FIRST: a part the OS is still carrying must be recognised
        // before the resume below could queue a second copy of it.
        if !restored.isEmpty { await core.adoptInFlight(restored) }

        // Then pick up everything that never reached the wire — the app was
        // killed while a part was still waiting its turn to be prepared.
        // Without this an album only resumes when you happen to re-open that
        // one conversation, which is not what "it keeps uploading" means.
        // Bounded to the last day so a long-abandoned row can't kick off a
        // Photos export on a cold launch weeks later.
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        for row in pending where !row.failed && row.kind != "text" && row.createdAt > cutoff {
            enqueue(row)
        }
    }

    // MARK: - Public surface

    /// Queue a send (or adopt it if this send is already in the queue).
    /// `prepare` is the session-scoped way to the bytes — the PhotosPicker
    /// item or PHAsset the user actually tapped. After a relaunch it is gone
    /// and the row's own `assetLocalId` is used instead.
    func enqueue(_ row: PendingMessage, prepare: (@Sendable () async -> URL?)? = nil) {
        activate()
        let wrapped: UploadQueueCore.Prepare? = prepare.map { produce in
            { @Sendable row in await RestoredMediaPrep.file(for: row, using: produce) }
        }
        handoffs.append(.add(row, wrapped))
        pumpHandoffs()
    }

    /// «Повторить». Reuses the ORIGINAL clientId, so if an earlier attempt did
    /// reach the server the replay collapses onto the existing row instead of
    /// duplicating it.
    func retry(_ row: PendingMessage) {
        activate()
        retryStartedAt[row.clientId] = Date()
        refreshedOnce.remove(row.clientId)
        var fresh = row
        fresh.failed = false
        PendingOutbox.shared.add(fresh)
        handoffs.append(.retry(fresh))
        pumpHandoffs()
    }

    /// Admission is staged on the main actor and drained by ONE task, in the
    /// order the calls arrived. Firing an unstructured `Task` per call would
    /// leave the order to the scheduler — and for an album that order IS the
    /// tile order the user picked.
    private enum Handoff {
        case add(PendingMessage, UploadQueueCore.Prepare?)
        case retry(PendingMessage)
    }
    private var handoffs: [Handoff] = []
    private var pumping = false

    private func pumpHandoffs() {
        guard !pumping, !handoffs.isEmpty, let core else { return }
        pumping = true
        Task { @MainActor in
            while !self.handoffs.isEmpty {
                switch self.handoffs.removeFirst() {
                case let .add(row, prepare): await core.enqueue(row, prepare: prepare)
                case let .retry(row): await core.retry(row)
                }
            }
            self.pumping = false
        }
    }

    /// The user deleted the unsent bubble.
    func cancel(clientId: String) {
        activate()
        guard let core else { return }
        phases.removeValue(forKey: clientId)
        BackgroundUploader.shared.cancel(clientId: clientId)
        Task { await core.cancel(clientId) }
    }

    /// True while this send is being prepared or uploaded — the retry
    /// affordance is disabled for it.
    func isWorking(_ clientId: String) -> Bool {
        switch phases[clientId] {
        case .preparing, .uploading, .waiting: return true
        default: return false
        }
    }

    /// The ring fraction to paint for a restored bubble: where the upload
    /// actually is, not zero.
    func progressFraction(_ clientId: String) -> Double? {
        switch phases[clientId] {
        case let .uploading(fraction): return fraction
        case .waiting, .preparing: return 0
        default: return nil
        }
    }

    // MARK: - Core callbacks

    /// Ordered hand-off from the queue actor to the main actor. Deliberately
    /// nonisolated: the producing side is the queue actor, not the main actor.
    nonisolated fileprivate static let inbox = EventInbox()

    final class EventInbox: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [UploadQueueCore.Event] = []
        func push(_ event: UploadQueueCore.Event) { lock.withLock { events.append(event) } }
        func drain() -> [UploadQueueCore.Event] {
            lock.withLock { defer { events.removeAll() }; return events }
        }
    }

    private func drainInbox() {
        for event in Self.inbox.drain() { apply(event) }
    }

    private func apply(_ event: UploadQueueCore.Event) {
        switch event {
        case let .phase(clientId, conversationId, phase):
            phases[clientId] = phase
            if case let .uploading(fraction) = phase {
                events.send(.progress(clientId: clientId, conversationId: conversationId, fraction: fraction))
            }
        case let .prepared(row, file):
            // The row now points at real bytes — persist that before the
            // transfer, so a relaunch replays the prepared file instead of
            // redoing an export.
            PendingOutbox.shared.add(row)
            events.send(.prepared(clientId: row.clientId, conversationId: row.conversationId, file: file))
        case let .landed(clientId, conversationId, body, file):
            handleLanded(clientId: clientId, conversationId: conversationId, body: body, file: file)
        case let .failed(clientId, conversationId):
            handleFailed(clientId: clientId, conversationId: conversationId)
        }
    }

    private func handleLanded(clientId: String, conversationId: Int, body: Data, file: URL?) {
        BackgroundUploader.shared.discardBody(clientId: clientId)
        retryStartedAt.removeValue(forKey: clientId)
        refreshedOnce.remove(clientId)
        phases.removeValue(forKey: clientId)
        guard let message = try? APIClient.decoder.decode(Message.self, from: body) else {
            // The bytes are on the server but the reply was unreadable. Keep
            // the row so the next open reconciles it against the thread rather
            // than showing a red bubble for a message that actually landed.
            return
        }
        let part = message.albumPart(matching: clientId)
        // Copy the sent file into the media-cache slot keyed by the SERVER url
        // before dropping the outbox row, so re-entering the chat paints from
        // disk instead of re-downloading. Done here, not in the chat screen,
        // because the screen may not exist when a background transfer lands.
        let cached = file.flatMap { SentMediaCache.store(local: $0, server: part) }
        PendingOutbox.shared.remove(clientId: clientId, conversationId: conversationId)
        events.send(.landed(clientId: clientId, conversationId: conversationId,
                            message: message, cachedLocal: cached))
    }

    private func handleFailed(clientId: String, conversationId: Int) {
        BackgroundUploader.shared.discardBody(clientId: clientId)
        phases[clientId] = .failed
        PendingOutbox.shared.markFailed(clientId: clientId, conversationId: conversationId)
        // A retry that re-fails in the same runloop reads as "the button did
        // nothing". Hold the failure back just long enough for the tile to
        // have visibly gone back to sending first.
        let started = retryStartedAt.removeValue(forKey: clientId)
        let elapsed = started.map { Date().timeIntervalSince($0) } ?? .greatestFiniteMagnitude
        guard elapsed < 0.5 else {
            events.send(.failed(clientId: clientId, conversationId: conversationId))
            return
        }
        let delay = 0.5 - elapsed
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard case .failed = self.phases[clientId] else { return }
            self.events.send(.failed(clientId: clientId, conversationId: conversationId))
        }
    }

    // MARK: - Transfer

    /// Build the request for one part and hand it to the background session.
    ///
    /// Deliberately NOT main-actor work: staging the multipart body copies the
    /// whole media file, and doing that on the main actor would freeze the UI
    /// for the length of a 90 MB video.
    nonisolated private static func handOff(_ row: PendingMessage, _ file: URL) async -> Bool {
        await APIClient.shared.ensureValidAccessToken()
        guard let spec = UploadRequestSpec(row: row, file: file) else { return false }
        let auth = TokenStore.shared.bearerHeader()
        let clientId = row.clientId
        return await Task.detached(priority: .userInitiated) { () -> Bool in
            do {
                try BackgroundUploader.shared.submit(clientId: clientId,
                                                     url: spec.url,
                                                     authorization: auth,
                                                     fields: spec.fields,
                                                     part: spec.part)
                return true
            } catch {
                return false
            }
        }.value
    }

    private func finish(clientId: String, status: Int, body: Data) async {
        guard let core else { return }
        // 401 once: refresh the access token and resubmit the SAME body file
        // under the same clientId. Only a second 401 is a real auth failure.
        if status == 401, !refreshedOnce.contains(clientId) {
            refreshedOnce.insert(clientId)
            if await APIClient.shared.refreshAccessTokenNow(),
               let row = PendingOutbox.shared.find(clientId: clientId),
               let path = row.localPath {
                let file = URL(fileURLWithPath: path)
                if await Self.handOff(row, file) { return }
            }
        }
        await core.complete(clientId: clientId, outcome: Self.outcome(status: status, body: body))
    }

    /// Transport failure, timeout and 5xx keep the send PENDING (it goes again
    /// by itself); only a real reject turns the bubble red. Same rule the chat
    /// screen used, moved to where the network actually is.
    static func outcome(status: Int, body: Data) -> UploadQueueCore.Outcome {
        if (200...299).contains(status) { return .landed(body) }
        if status < 0 || status == 408 || status >= 500 { return .retryLater }
        return .rejected
    }
}

// MARK: - What to POST for one pending row

/// Turns a durable outbox row into the exact multipart request the chat
/// endpoint expects — the same field names `ChatAPI` uses, so the server sees
/// no difference between a foreground send and a background one.
struct UploadRequestSpec: Sendable {
    let url: URL
    let fields: [String: String]
    let part: BackgroundUploader.Part

    init?(row: PendingMessage, file: URL) {
        guard let endpoint = URL(string: APIClient.uploadBaseURL.absoluteString
                                 + "/chat/conversations/\(row.conversationId)/messages/") else { return nil }
        url = endpoint

        var fields: [String: String] = ["client_id": row.clientId]
        if let text = row.text, !text.isEmpty { fields["text"] = text }
        if let reply = row.replyTo { fields["reply_to"] = String(reply) }
        if let group = row.mediaGroupId { fields["media_group_id"] = group }
        if let index = row.mediaGroupIndex { fields["media_group_index"] = String(index) }

        switch row.kind {
        case "image":
            part = .init(field: "image", filename: row.filename ?? "photo.jpg",
                         mime: row.mime ?? "image/jpeg", fileURL: file)
        case "video":
            part = .init(field: "attachment", filename: row.filename ?? "video.mp4",
                         mime: row.mime ?? "video/mp4", fileURL: file)
        case "file":
            part = .init(field: "attachment", filename: row.filename ?? "file",
                         mime: row.mime ?? "application/octet-stream", fileURL: file)
        case "voice":
            fields["voice_duration"] = String(row.duration ?? 0)
            part = .init(field: "voice", filename: "voice.m4a", mime: "audio/m4a", fileURL: file)
        case "circle":
            fields["circle_duration"] = String(row.duration ?? 0)
            part = .init(field: "circle_video", filename: "circle.mp4", mime: "video/mp4", fileURL: file)
        default:
            return nil
        }
        self.fields = fields
    }
}

// MARK: - Producing the bytes

/// Resolves an outbox row to the file that should actually be uploaded.
///
/// Preference order: the prepared file the row already points at, then the
/// session-scoped producer (the picker item the user tapped), then a
/// re-export from the Photos asset id. The last one is what lets a send
/// picked days ago still complete after a relaunch, when the picker item is
/// long gone and the Caches copy may have been reaped.
enum RestoredMediaPrep {

    /// Guard rails: a Photos export or a transcode that never returns would
    /// otherwise wedge the (serial) preparation lane for every later send.
    private static let prepareTimeout: UInt64 = 240 * 1_000_000_000

    static func file(for row: PendingMessage,
                     using produce: (@Sendable () async -> URL?)? = nil) async -> URL? {
        if row.needsPrepare != true, let path = row.localPath, usable(path) {
            return URL(fileURLWithPath: path)
        }
        if let produce, let made = await withTimeout(produce), usable(made.path) {
            return made
        }
        if let made = await withTimeout({ await rederive(row) }), usable(made.path) {
            return made
        }
        // Last resort: whatever the row was written with, even if it was never
        // flagged prepared — better a send than a failure.
        if let path = row.localPath, usable(path) { return URL(fileURLWithPath: path) }
        return nil
    }

    private static func usable(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.isReadableFile(atPath: path) else { return false }
        return VideoPrep.fileSize(url) > 0
    }

    /// Re-derive the bytes from the library asset the row remembers.
    private static func rederive(_ row: PendingMessage) async -> URL? {
        let onDisk = row.localPath
            .map { URL(fileURLWithPath: $0) }
            .flatMap { FileManager.default.isReadableFile(atPath: $0.path) ? $0 : nil }
        let asset = row.assetLocalId.flatMap {
            PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject
        }
        if row.kind == "image" {
            if let onDisk, VideoPrep.fileSize(onDisk) > 0 { return onDisk }
            guard let asset else { return nil }
            return await PhotoPrep.exportJPEG(asset)
        }
        if row.kind == "video" {
            var original = onDisk
            if original == nil, let asset { original = await VideoPrep.exportOriginal(asset) }
            guard original != nil else { return nil }
            return await VideoPrep.prepareUpload(original: original)
        }
        // A voice note or a document has exactly one copy and no source to
        // re-derive it from.
        return onDisk
    }

    private static func withTimeout(_ work: @escaping @Sendable () async -> URL?) async -> URL? {
        await withTaskGroup(of: URL?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(nanoseconds: prepareTimeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

// MARK: - Keeping sent media painted

/// Copies just-sent bytes into the chat media cache under the SERVER url, so
/// re-entering the conversation shows the photo/video/circle straight from
/// disk. Lives outside the chat screen because a background transfer can land
/// when no screen exists.
enum SentMediaCache {

    /// Persistent staging for a recorded circle clip, keyed by clientId.
    static let circleStage: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("zoojoy-circle-outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    @discardableResult
    static func store(local: URL, server: Message) -> URL? {
        guard local.isFileURL, FileManager.default.fileExists(atPath: local.path) else { return nil }
        switch server.kind {
        case .circle:
            guard let remote = server.circleVideoURL else { return nil }
            let wrote = ChatMediaCache.preCacheLocal(localFile: local, serverURL: remote, kind: .circle)
            if wrote != nil, local.path.hasPrefix(circleStage.path) {
                try? FileManager.default.removeItem(at: local)
            }
            return wrote
        case .voice:
            guard let remote = server.voiceURL else { return nil }
            return ChatMediaCache.preCacheLocal(localFile: local, serverURL: remote, kind: .voice)
        case .image:
            guard let remote = server.displayImageURL else { return nil }
            return ChatMediaCache.preCacheLocal(localFile: local, serverURL: remote, kind: .photo)
        case .video, .file:
            guard let remote = server.attachmentURL else { return nil }
            return ChatMediaCache.preCacheLocal(localFile: local, serverURL: remote, kind: .file)
        default:
            return nil
        }
    }
}
