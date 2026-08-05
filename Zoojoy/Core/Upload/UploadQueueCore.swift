import Foundation

/// The upload queue's brain: which sends are still outstanding, in which
/// order they are prepared, and what each one is doing right now.
///
/// Deliberately free of SwiftUI, UIKit, Photos and URLSession — the app wires
/// the real preparation and transfer sides in through two closures — so the
/// whole state machine can be exercised without a device.
///
/// Two invariants it exists to hold:
///   • ONE item per clientId. `enqueue` adopts an item it already knows
///     instead of starting a second copy of it, so a chat screen that is
///     popped and rebuilt joins the work in progress rather than restarting
///     it at 0%.
///   • The queue outlives every screen. It is owned by an app-lifetime
///     singleton (`UploadCenter`), never by a view model, so leaving a
///     conversation cannot abandon the parts that had not gone out yet.
///
/// Preparation (a Photos export / a video transcode) is SERIAL: it is CPU and
/// disk heavy, only runs while the app is awake, and two exports at once just
/// make both slower and more likely to hit their watchdog. Transfers are NOT
/// serialised here — each prepared part is handed straight to the background
/// session, which owns the scheduling (and keeps running while the app is
/// suspended); it bounds itself to a couple of connections per host.
actor UploadQueueCore {

    /// What one queued send is doing. `uploading` carries the bytes-sent
    /// fraction, so progress is a property of the QUEUED ITEM — not of a view
    /// that may have been torn down and rebuilt.
    enum Phase: Sendable, Equatable {
        case waiting
        case preparing
        case uploading(Double)
        case failed
    }

    /// How a transfer ended.
    enum Outcome: Sendable {
        /// The server accepted it; the payload is the message JSON.
        case landed(Data)
        /// Offline / timeout / 5xx — the send stays pending and goes again.
        case retryLater
        /// A real reject (4xx) or an unusable file — a visible failure.
        case rejected
    }

    enum Event: Sendable {
        case phase(clientId: String, conversationId: Int, phase: Phase)
        /// The upload file now exists — the bubble can repoint at it.
        case prepared(row: PendingMessage, file: URL)
        case landed(clientId: String, conversationId: Int, body: Data, file: URL?)
        case failed(clientId: String, conversationId: Int)
    }

    typealias Prepare = @Sendable (PendingMessage) async -> URL?
    typealias Submit = @Sendable (PendingMessage, URL) async -> Bool
    typealias Emit = @Sendable (Event) -> Void

    private let defaultPrepare: Prepare
    private let submit: Submit
    private let emit: Emit

    /// Every item the queue knows about, keyed by clientId. The key IS the
    /// identity the server de-duplicates on, so "already known" and "the
    /// server would collapse it" are the same statement.
    private var rows: [String: PendingMessage] = [:]
    private var phases: [String: Phase] = [:]
    /// clientIds waiting to be prepared, in enqueue order (pick order).
    private var pending: [String] = []
    /// A transient failure parks here instead of spinning; a timer and the
    /// network-restored hook put it back in `pending`.
    private var deferredIds: Set<String> = []
    private var cancelled: Set<String> = []
    /// Session-scoped file producers (the Photos picker item / PHAsset the
    /// user actually tapped). Absent after a relaunch — then the row's own
    /// asset id is the way back to the bytes.
    private var overrides: [String: Prepare] = [:]
    private var draining = false

    init(prepare: @escaping Prepare, submit: @escaping Submit, emit: @escaping Emit) {
        self.defaultPrepare = prepare
        self.submit = submit
        self.emit = emit
    }

    // MARK: - Admission

    /// Add a send, or ADOPT one already in the queue. Returns true only when
    /// this call actually created work.
    ///
    /// Adoption is the whole point: a rebuilt chat screen replays its outbox
    /// on open, and every one of those rows is already being worked on. Taking
    /// them as-is (rather than re-queuing) is what keeps a part from being
    /// uploaded twice and what keeps its ring where it actually is.
    @discardableResult
    func enqueue(_ row: PendingMessage, prepare: Prepare? = nil) -> Bool {
        let cid = row.clientId
        cancelled.remove(cid)
        if let prepare { overrides[cid] = prepare }
        if let phase = phases[cid], phase != .failed {
            // Keep the newest view of the row (a prepared file path, a caption)
            // but do not restart it.
            rows[cid] = merged(row, over: rows[cid])
            return false
        }
        rows[cid] = merged(row, over: rows[cid])
        phases[cid] = .waiting
        deferredIds.remove(cid)
        if !pending.contains(cid) { pending.append(cid) }
        emit(.phase(clientId: cid, conversationId: row.conversationId, phase: .waiting))
        drain()
        return true
    }

    /// Re-run a send the user asked to retry. Only a FAILED (or forgotten)
    /// item is eligible — one that is already preparing or uploading is left
    /// strictly alone, because queuing it again is exactly the double-send
    /// this queue exists to prevent. The clientId is reused unchanged, so if
    /// an earlier attempt did reach the server the replay collapses onto it.
    @discardableResult
    func retry(_ row: PendingMessage) -> Bool {
        let cid = row.clientId
        if let phase = phases[cid], phase != .failed { return false }
        phases[cid] = nil
        var fresh = row
        fresh.failed = false
        return enqueue(fresh)
    }

    /// The user deleted the unsent bubble. The item is dropped and any later
    /// callback for it is ignored.
    func cancel(_ clientId: String) {
        cancelled.insert(clientId)
        phases.removeValue(forKey: clientId)
        rows.removeValue(forKey: clientId)
        overrides.removeValue(forKey: clientId)
        deferredIds.remove(clientId)
        pending.removeAll { $0 == clientId }
    }

    /// Rejoin transfers the OS carried on with while the app was not running.
    /// Marking them `uploading` is what stops the chat screen, on the launch
    /// that follows, from queuing a second copy of a part that is already on
    /// the wire.
    func adoptInFlight(_ restored: [String: PendingMessage]) {
        for (cid, row) in restored where phases[cid] == nil {
            rows[cid] = row
            phases[cid] = .uploading(0)
            emit(.phase(clientId: cid, conversationId: row.conversationId, phase: .uploading(0)))
        }
    }

    // MARK: - Reporting back

    func progress(clientId: String, fraction: Double) {
        guard let row = rows[clientId], !cancelled.contains(clientId) else { return }
        guard case .uploading = phases[clientId] ?? .waiting else { return }
        let phase = Phase.uploading(min(1, max(0, fraction)))
        phases[clientId] = phase
        emit(.phase(clientId: clientId, conversationId: row.conversationId, phase: phase))
    }

    func complete(clientId: String, outcome: Outcome) {
        guard let row = rows[clientId], !cancelled.contains(clientId) else { return }
        switch outcome {
        case let .landed(body):
            let file = row.localPath.map { URL(fileURLWithPath: $0) }
            phases.removeValue(forKey: clientId)
            rows.removeValue(forKey: clientId)
            overrides.removeValue(forKey: clientId)
            pending.removeAll { $0 == clientId }
            deferredIds.remove(clientId)
            emit(.landed(clientId: clientId, conversationId: row.conversationId, body: body, file: file))
        case .retryLater:
            // Stays pending (the bubble keeps its ring, the outbox row keeps
            // failed=false) and goes again — an internet blink must never end
            // as «Не отправлено».
            phases[clientId] = .waiting
            deferredIds.insert(clientId)
            emit(.phase(clientId: clientId, conversationId: row.conversationId, phase: .waiting))
            scheduleDeferredSweep()
        case .rejected:
            fail(clientId)
        }
    }

    /// Put every parked (transiently failed) item back in line — called when
    /// connectivity returns and on the retry timer.
    func resumeDeferred() {
        guard !deferredIds.isEmpty else { return }
        for cid in deferredIds where !pending.contains(cid) && rows[cid] != nil {
            pending.append(cid)
        }
        deferredIds.removeAll()
        drain()
    }

    func phase(_ clientId: String) -> Phase? { phases[clientId] }

    /// Every clientId the queue is still responsible for — used to answer
    /// "is this part already being handled?" without guessing.
    func activeClientIds() -> Set<String> { Set(phases.keys) }

    // MARK: - Draining

    private func drain() {
        guard !draining, !pending.isEmpty else { return }
        draining = true
        Task { await self.runNext() }
    }

    private func runNext() async {
        defer {
            draining = false
            if !pending.isEmpty { drain() }
        }
        guard !pending.isEmpty else { return }
        let cid = pending.removeFirst()
        guard !cancelled.contains(cid), let row = rows[cid] else { return }

        phases[cid] = .preparing
        emit(.phase(clientId: cid, conversationId: row.conversationId, phase: .preparing))

        let produce = overrides[cid] ?? defaultPrepare
        let file = await produce(row)
        guard !cancelled.contains(cid) else { return }
        guard let file else {
            // Nothing to send and no way to re-derive it — a visible, retryable
            // failure rather than a bubble that quietly never moves.
            fail(cid)
            return
        }

        var ready = row
        ready.localPath = file.path
        ready.needsPrepare = false
        rows[cid] = ready
        emit(.prepared(row: ready, file: file))

        phases[cid] = .uploading(0)
        emit(.phase(clientId: cid, conversationId: ready.conversationId, phase: .uploading(0)))
        let handedOff = await submit(ready, file)
        guard !cancelled.contains(cid) else { return }
        if !handedOff { fail(cid) }
    }

    private func fail(_ clientId: String) {
        guard let row = rows[clientId] else { return }
        phases[clientId] = .failed
        pending.removeAll { $0 == clientId }
        deferredIds.remove(clientId)
        emit(.phase(clientId: clientId, conversationId: row.conversationId, phase: .failed))
        emit(.failed(clientId: clientId, conversationId: row.conversationId))
    }

    private var sweepScheduled = false
    private func scheduleDeferredSweep() {
        guard !sweepScheduled else { return }
        sweepScheduled = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20 * 1_000_000_000)
            await self?.runDeferredSweep()
        }
    }

    private func runDeferredSweep() {
        sweepScheduled = false
        resumeDeferred()
    }

    /// Later knowledge wins, but never by throwing away a file path or an
    /// asset id an earlier version of the row already had.
    private func merged(_ incoming: PendingMessage, over existing: PendingMessage?) -> PendingMessage {
        guard let existing else { return incoming }
        var row = incoming
        if row.localPath == nil { row.localPath = existing.localPath }
        if row.assetLocalId == nil { row.assetLocalId = existing.assetLocalId }
        if row.needsPrepare == nil { row.needsPrepare = existing.needsPrepare }
        if existing.needsPrepare == false { row.needsPrepare = false }
        return row
    }
}
