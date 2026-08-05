import SwiftUI
import CoreLocation
import Combine
import Photos
import os

/// Cache-slot instrumentation for the circle send→re-enter path (subsystem
/// com.zoojoy.circle, category cache): records the persistent copy on send
/// and the pre-cache write on confirm, paired with `MediaDownload`'s bind
/// hit/miss so a re-entry that re-downloads is greppable in `idevicesyslog`.
private let circleCacheLog = Logger(subsystem: "com.zoojoy.circle", category: "cache")

/// Drives a single conversation: loads + polls messages, merges the
/// realtime socket stream, runs optimistic sends, and handles
/// reactions / edit / delete.
///
/// Invariants ported from the RN screen:
///   • The `messages` array is OLDEST-FIRST (the view renders it
///     top→bottom so the newest sits at the visual bottom).
///   • Optimistic rows carry a stable `clientId` (`opt-<ts>-<n>`); the
///     server echo (HTTP response OR socket `message.new`) is matched
///     back by clientId so the bubble never duplicates.
///   • Fetching messages is itself the read signal — every GET marks the
///     peer's messages read server-side. (No separate mark-read call.)
@MainActor
final class ConversationViewModel: ObservableObject {
    @Published var messages: [Message] = [] {
        didSet { daySections = computeDaySections() }
    }
    /// Pre-bucketed day sections the view renders. Recomputed only when
    /// `messages` / `visibleWindow` change — never during a plain body eval.
    @Published private(set) var daySections: [DaySection] = []
    @Published var conversation: Conversation?
    @Published var presence: Presence?
    @Published var loading = false
    /// True until the first presence response lands — drives the header
    /// "загрузка…" subtitle so a 1:1 chat never shows a blank status line.
    @Published var presenceFetched = false
    @Published var error: String?
    /// Surfaced after an optimistic mutation (accept/decline request) is
    /// rolled back on a network failure — distinct from the cold-load `error`.
    @Published var actionError: String?
    @Published var draft: String = ""
    @Published var replyTarget: Message?
    @Published var editTarget: Message?

    /// The pinned message the banner is currently showing (index into the
    /// newest-first pinned list). Tapping the banner cycles to the next.
    @Published var pinCycleIdx = 0
    /// Set when a tap on the pinned banner / search / reply-quote asks the
    /// list to scroll to a server message id; the view consumes + clears it.
    @Published var scrollTarget: Int?
    /// The message id to flash after a scroll-to (cleared ~1.4s later).
    @Published var highlightedId: Int?
    /// True when the user has scrolled UP away from the newest message —
    /// shows the floating scroll-to-bottom button (matches RN `scrolledUp`).
    @Published var scrolledUp = false

    /// Telegram-style windowed pagination: the full thread (server caps it
    /// at the last 100) lives in `messages`, but only the most recent
    /// `visibleWindow` rows render. Scrolling to the top reveals the
    /// previous page from the already-loaded array WITHOUT a network call
    /// or a scroll jump. The backend's messages endpoint has no
    /// older-than cursor (it returns the last 100 + `after_id` for newer),
    /// so paging older is a reveal over the in-hand list.
    @Published private(set) var visibleWindow = 40 {
        didSet { if visibleWindow != oldValue { daySections = computeDaySections() } }
    }
    private let windowPage = 30
    /// The message id at the top of the current visible window — the view
    /// pins the scroll to this row when a page is prepended so the content
    /// doesn't jump.
    @Published var anchorOnPrepend: Int?

    /// Whether the server likely holds messages OLDER than the oldest one we
    /// hold. The backend caps a full fetch at the last 100, so a full load is
    /// "maybe more older" iff it returned 100. Network older-paging
    /// (`before_id`) then fills in the rest.
    @Published private(set) var hasMoreOlderServer = true
    @Published private(set) var loadingOlder = false
    /// True after a calendar jump: the tail of `messages` is NOT the live
    /// newest message, so the scroll-to-bottom button reloads the present
    /// instead of just scrolling to the window's bottom.
    @Published private(set) var jumpedAway = false

    /// Whether more (older) rows exist — already in-hand above the window, or
    /// still on the server.
    var hasMoreAbove: Bool {
        renderableMessages.count > visibleWindow || hasMoreOlderServer
    }

    /// Non-deleted messages, oldest-first — the source for the day
    /// sections and the window.
    private var renderableMessages: [Message] {
        messages.filter { $0.isDeleted != true }
    }

    /// The smallest real (server) id we hold — the cursor for `before_id`.
    private var oldestServerId: Int? {
        messages.compactMap { $0.id > 0 ? $0.id : nil }.min()
    }

    /// Reveal the previous (older) page. First from the in-hand list (no
    /// network, no jump); once that's exhausted, page older from the server.
    func revealOlderPage() {
        let all = renderableMessages
        if all.count > visibleWindow {
            let firstVisibleIdx = max(0, all.count - visibleWindow)
            // Pin to the row currently at the top of the window.
            anchorOnPrepend = all[safe: firstVisibleIdx]?.id
            visibleWindow = min(all.count, visibleWindow + windowPage)
        } else if hasMoreOlderServer {
            Task { await loadOlderFromServer() }
        }
    }

    func consumedPrependAnchor() { anchorOnPrepend = nil }

    /// Fetch the page of messages older than the oldest we hold and prepend
    /// it, keeping the scroll pinned to the current top row (Telegram-style
    /// position preservation). Stops when the server returns a short/empty
    /// page.
    func loadOlderFromServer() async {
        guard !loadingOlder, hasMoreOlderServer, let oldest = oldestServerId else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        guard let older = try? await ChatAPI.getMessagesBefore(conversationId, beforeId: oldest) else { return }
        if older.isEmpty { hasMoreOlderServer = false; return }
        // Pin the scroll to the row currently at the window's top.
        let all = renderableMessages
        let firstVisibleIdx = max(0, all.count - visibleWindow)
        let pin = all[safe: firstVisibleIdx]?.id

        let existingIds = Set(messages.compactMap { $0.id > 0 ? $0.id : nil })
        var arr = messages
        var added = 0
        for var m in older where !existingIds.contains(m.id) {
            m.sendState = .sent
            if let cid = m.clientId { clientIdByServerId[m.id] = cid }
            arr.append(m)
            added += 1
        }
        if older.count < 100 { hasMoreOlderServer = false }
        guard added > 0 else { return }
        arr.sort { Self.chatOrderAsc($0, $1) }
        messages = arr
        visibleWindow = min(renderableMessages.count, visibleWindow + added)
        anchorOnPrepend = pin
        persistMessagesCache()
    }

    /// Jump to a date (Telegram calendar): replace the thread with a window
    /// around the first message on/after `dateString`, scroll to + flash the
    /// target. The thread is now mid-history (`jumpedAway`), so older paging
    /// works upward and the scroll-to-bottom button returns to the present.
    func jump(toDate dateString: String) async {
        guard let result = try? await ChatAPI.jumpToDate(conversationId, date: dateString),
              let target = result.targetId else { return }
        var window = result.results
        for i in window.indices {
            window[i].sendState = .sent
            if let cid = window[i].clientId { clientIdByServerId[window[i].id] = cid }
        }
        window.sort { Self.chatOrderAsc($0, $1) }
        var seen = Set<String>()
        let deduped = window.filter { seen.insert($0.stableKey).inserted }
        // Enter the jumped-away state BEFORE replacing the thread, so the
        // messages-didSet recompute renders the whole window (no suffix trim)
        // and the count-change auto-scroll is suppressed — only the explicit
        // requestScroll(to:) below drives the landing position.
        jumpedAway = true
        scrolledUp = true
        hasMoreOlderServer = true
        messages = deduped
        visibleWindow = max(40, renderableMessages.count)   // render the whole window
        // Let the freshly-replaced window lay out before asking the list to
        // scroll to the target row, so the scroll lands reliably.
        try? await Task.sleep(nanoseconds: 60_000_000)
        requestScroll(to: target)
    }

    /// Return to the live present after a jump: reload the latest page and
    /// drop the jumped-away state. The view then scrolls to the bottom.
    func reloadLatest() async {
        jumpedAway = false
        await loadMessages()
        visibleWindow = 40
    }

    // MARK: - In-chat search

    @Published var searchOpen = false
    @Published var searchQuery = "" { didSet { searchIdx = 0 } }
    @Published var searchScope: SearchScope = .all { didSet { searchIdx = 0 } }
    @Published var searchIdx = 0

    enum SearchScope: String, CaseIterable, Identifiable {
        case all, mine, media, links
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all:   return "Все сообщения"
            case .mine:  return "Только мои"
            case .media: return "Медиа"
            case .links: return "Ссылки"
            }
        }
        var icon: String {
            switch self {
            case .all:   return "magnifyingglass"
            case .mine:  return "person.fill"
            case .media: return "photo.fill"
            case .links: return "link"
            }
        }
    }

    let conversationId: Int
    /// The signed-in user's id, used to right-align my own bubbles and to
    /// seed optimistic senders.
    var meId: Int?
    var meUser: ChatUser?

    private var socket: ChatSocket?
    /// Resends pending uploads when connectivity is restored.
    private var networkCancellable: AnyCancellable?
    private var pollTask: Task<Void, Never>?
    private var presenceTask: Task<Void, Never>?
    private var socketTask: Task<Void, Never>?

    // MARK: Live-location sharing

    /// The message id whose live location I'm currently broadcasting (nil
    /// when I'm not sharing). Drives the in-chat "stop sharing" affordance.
    @Published var liveLocationMessageId: Int?
    private var liveLocationTask: Task<Void, Never>?
    private let liveLocator = LiveLocator()
    private var optimisticCounter = 0
    /// real server id → clientId, so a polled refetch can re-attach the
    /// stable key to a row we first saw as an optimistic send.
    private var clientIdByServerId: [Int: String] = [:]
    /// clientIds whose local media file is the COMPLETE clip (so it can be
    /// pre-cached under the server url for instant re-entry). Circles record as
    /// ONE continuous file (the writer keeps appending across flips), so a
    /// circle's local file is always the full clip and is always pre-cached.
    private var fullLocalClientIds: Set<String> = []
    private var lastTypingSent = Date.distantPast

    /// Per-thread cache keys (discriminated by conversation id) for the
    /// cache-then-fresh paint.
    private var messagesCacheKey: String { "chat.messages.\(conversationId)" }
    private var conversationCacheKey: String { "chat.conversation.\(conversationId)" }

    /// Per-conversation composer draft key (Telegram-style unsent text). The
    /// draft survives leaving + re-opening the chat; it's cleared on a
    /// successful send or when the field becomes empty. Never written while
    /// editing an existing message.
    private var draftKey: String { "chat.draft.\(conversationId)" }

    init(conversationId: Int) {
        self.conversationId = conversationId
    }

    // MARK: - Lifecycle

    func start(meId: Int?, meUser: ChatUser?, seed: Conversation? = nil) {
        self.meId = meId
        self.meUser = meUser
        // INSTANT HEADER: prefer the conversation the chat list already had
        // in hand (passed straight through), so the name + avatar paint with
        // zero blank frame. Fall back to the per-thread cache, then network.
        if conversation == nil, let seed { conversation = seed }
        // Cache-then-fresh: paint the cached thread + header synchronously
        // so a cold open shows real bubbles (no skeleton) when we've opened
        // this chat before. The network fetch right after overwrites them.
        if conversation == nil,
           let cached: Conversation = ResponseCache.shared.object(for: conversationCacheKey) {
            conversation = cached
        }
        if messages.isEmpty,
           let cached: [Message] = ResponseCache.shared.list(for: messagesCacheKey) {
            // The cached bytes can be a raw server page, where a multi-file
            // send is one folded object — expand it so the album paints whole.
            merge(serverMessages: cached.albumsExpanded)
        }
        // Restore the per-chat composer draft (Telegram-style). Skipped when
        // a draft is already in hand (e.g. the field was just typed into
        // before `start` ran) so we never clobber freshly-entered text.
        if draft.isEmpty, editTarget == nil {
            if let saved = UserDefaults.standard.string(forKey: draftKey), !saved.isEmpty {
                draft = saved
            }
        }
        // Sweep failures the user walked away from a week ago, then paint every
        // remaining pending send from a previous session immediately — so a
        // message that was still uploading (or that the server rejected) is
        // right there on re-enter instead of having vanished.
        PendingOutbox.shared.pruneStale(conversationId)
        restorePendingBubbles()
        Task {
            await loadConversation()
            await loadMessages()
            // Now that we have server truth, drop outbox entries that landed
            // and retry the ones that genuinely never sent (no duplicates).
            reconcileOutbox()
            startSocket()
            startPolling()
            startPresencePolling()
        }
        // When the internet comes back, resend every pending (not-failed)
        // upload and kick the queue — so a send that paused on an offline blip
        // completes itself with no "Не отправлено".
        networkCancellable = NetworkMonitor.shared.restored.sink { [weak self] in
            self?.reconcileOutbox()
            self?.drainUploads()
        }
    }

    func stop() {
        networkCancellable?.cancel(); networkCancellable = nil
        pollTask?.cancel(); pollTask = nil
        presenceTask?.cancel(); presenceTask = nil
        socketTask?.cancel(); socketTask = nil
        socket?.disconnect(); socket = nil
        // Keep the live-location heartbeat running even if the view goes
        // away briefly? No — Telegram stops sharing when you leave; tear it
        // down so we never PATCH a stale fix from a backgrounded screen.
        liveLocationTask?.cancel(); liveLocationTask = nil
        liveLocator.stop()
    }

    // MARK: - Live-location heartbeat

    /// Begin broadcasting my moving location for this message. Starts a
    /// continuous CoreLocation fix and PATCHes `/messages/{id}/location/`
    /// every ~10 s until `until` passes (the server returns 410 after that;
    /// we also stop on the timer). Best-effort — any failure just ends the
    /// loop without surfacing an error.
    func startLiveLocation(messageId: Int, until: Date) {
        liveLocationTask?.cancel()
        liveLocationMessageId = messageId
        liveLocator.start()
        liveLocationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if Date() >= until { break }
                if let c = self.liveLocator.coordinate {
                    _ = try? await ChatAPI.updateMessageLocation(messageId, lat: c.latitude, lon: c.longitude)
                }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
            // Already on the main actor (the VM is @MainActor and an
            // unstructured Task inherits its context), so this is safe.
            self?.liveLocator.stop()
            self?.liveLocationMessageId = nil
        }
    }

    /// Stop sharing early (the in-chat «Остановить трансляцию» button).
    func stopLiveLocation() {
        let id = liveLocationMessageId
        liveLocationTask?.cancel(); liveLocationTask = nil
        liveLocator.stop()
        liveLocationMessageId = nil
        guard let id else { return }
        Task { try? await ChatAPI.stopLiveLocation(id) }
    }

    // MARK: - Loading

    func loadConversation() async {
        if let fresh = try? await ChatAPI.fetchConversation(conversationId, cacheKey: conversationCacheKey) {
            conversation = fresh
        }
    }

    /// Highest server message id we've seen — drives the incremental
    /// `after_id` poll so the belt-and-suspenders refresh behind the
    /// socket fetches only NEW messages instead of re-pulling the last
    /// 100 every 800ms (matches the RN poll).
    private var lastSeenServerId: Int {
        messages.compactMap { $0.id > 0 ? $0.id : nil }.max() ?? 0
    }

    func loadMessages() async {
        if messages.isEmpty { loading = true }
        error = nil
        do {
            let fresh = try await ChatAPI.getMessages(conversationId, cacheKey: messagesCacheKey)
            merge(serverMessages: fresh)
            // The backend caps a full load at the last 100, so a full page
            // means older history likely exists (network `before_id` paging
            // fills it in); a short page means we hold the whole thread.
            hasMoreOlderServer = fresh.count >= 100
        } catch {
            if messages.isEmpty {
                self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
        loading = false
    }

    /// Incremental fetch: pull only messages newer than the highest id we
    /// hold (or fall back to a full reload when the thread is still cold).
    private func pollNewMessages() async {
        // While browsing history after a calendar jump the tail of `messages`
        // is NOT the live newest, so an after_id poll would glue the present
        // onto a mid-history window (a confusing gap). The present is
        // re-fetched wholesale by reloadLatest() when the user returns.
        guard !jumpedAway else { return }
        let after = lastSeenServerId
        guard after > 0 else { await loadMessages(); return }
        guard let fresh = try? await ChatAPI.getMessages(conversationId, afterId: after),
              !fresh.isEmpty else { return }
        for m in fresh { applyIncomingNew(m) }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                // Belt-and-suspenders poll BEHIND the websocket (which now
                // delivers messages in real time). 800ms was flooding the
                // shared HTTP/2 connection and queuing sends behind it; 4s is
                // plenty as a fallback and keeps the connection free for sends.
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if Task.isCancelled { break }
                await self?.pollNewMessages()
            }
        }
    }

    private func startPresencePolling() {
        guard conversation?.isGroup != true else { return }
        presenceTask?.cancel()
        presenceTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let p = try? await ChatAPI.getPresence(self.conversationId)
                self.presence = p
                self.presenceFetched = true
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    // MARK: - Realtime socket

    private func startSocket() {
        let socket = ChatSocket(conversationId: conversationId)
        self.socket = socket
        socket.connect()
        socketTask = Task { [weak self] in
            for await event in socket.events {
                guard let self else { break }
                switch event {
                case let .new(msg):       self.applyIncomingNew(msg)
                case let .updated(patch): self.applyPatch(patch)
                case let .deleted(id):    self.messages.removeAll { $0.id == id }; self.persistMessagesCache()
                }
            }
        }
    }

    private func applyIncomingNew(_ incoming: Message) {
        if messages.contains(where: { $0.id == incoming.id && incoming.id > 0 }) { return }
        var incoming = incoming
        // Re-attach the stable clientId the server echoes (or that we
        // recorded for this server id), so it collapses onto its
        // optimistic twin instead of appending a duplicate.
        if incoming.clientId == nil { incoming.clientId = clientIdByServerId[incoming.id] }
        if let cid = incoming.clientId,
           let i = messages.firstIndex(where: { $0.clientId == cid }) {
            preserveLocalState(&incoming, from: messages[i])
            incoming.sendState = .sent
            messages[i] = incoming
            clientIdByServerId[incoming.id] = cid
            persistMessagesCache()
            return
        }
        // A brand-new live message while jumped away to history would append
        // below the window with a gap (and could trim the target). Drop it —
        // the live present is re-fetched on return-to-present. (Optimistic
        // twins still collapse via the clientId branch above.)
        if jumpedAway { return }
        insertSorted(incoming)
        persistMessagesCache()
    }

    /// Message ids whose reactions changed in the last live update — the
    /// view reads this to bounce the new reaction in (cleared shortly
    /// after). Keyed by id so a row animates only its own reaction change.
    @Published var reactionBumpId: Int?

    private func applyPatch(_ patch: ChatSocket.MessagePatch) {
        guard let i = messages.firstIndex(where: { $0.id == patch.id }) else { return }
        var m = messages[i]
        if let v = patch.text { m.text = v }
        if let v = patch.reactions {
            // The WS payload is the FULL combined summary of ALL users, so we
            // always apply it — merged into the existing capsule order so the
            // row never reorders/flips. Bounce only when it actually changed
            // (our own just-applied optimistic state merges to a no-op, so no
            // double-bounce; another user's reaction bounces once).
            let merged = Self.mergeReactions(m.reactions, server: v)
            if merged != m.reactions { bumpReaction(patch.id) }
            m.reactions = merged
        }
        if let v = patch.editedAt { m.editedAt = v }
        if let v = patch.isRead { m.isRead = v }
        if let v = patch.readAt { m.readAt = v }
        if let v = patch.isDeleted { m.isDeleted = v }
        if let v = patch.locationLat { m.locationLat = v }
        if let v = patch.locationLon { m.locationLon = v }
        if let v = patch.locationUpdatedAt { m.locationUpdatedAt = v }
        if let v = patch.locationLiveUntil { m.locationLiveUntil = v }
        messages[i] = m
    }

    /// Flash the reaction-bounce flag for a message id, clearing it after
    /// the spring settles so the same reaction can animate again later.
    func bumpReaction(_ id: Int) {
        reactionBumpId = id
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if reactionBumpId == id { reactionBumpId = nil }
        }
    }

    // MARK: - Merge (full-reload poll)

    /// Reconcile a freshly fetched oldest-first server list with the
    /// current array while preserving in-flight optimistic rows and the
    /// stable clientId keys.
    private func merge(serverMessages: [Message]) {
        var result: [Message] = []
        var seenServerIds = Set<Int>()

        for var srv in serverMessages {
            if seenServerIds.contains(srv.id) { continue }
            seenServerIds.insert(srv.id)
            // Re-attach a clientId we already know for this server id.
            if srv.clientId == nil { srv.clientId = clientIdByServerId[srv.id] }
            // Carry forward the user's local media + any clientId match.
            if let existing = messages.first(where: { $0.id == srv.id || ($0.clientId != nil && $0.clientId == srv.clientId) }) {
                preserveLocalState(&srv, from: existing)
                if srv.clientId == nil { srv.clientId = existing.clientId }
            }
            srv.sendState = .sent
            if let cid = srv.clientId { clientIdByServerId[srv.id] = cid }
            result.append(srv)
        }

        // Keep optimistic rows the server hasn't acknowledged yet.
        let pending = messages.filter { $0.sendState != .sent && $0.id <= 0 }
        for p in pending where !result.contains(where: { $0.clientId == p.clientId }) {
            result.append(p)
        }

        result.sort { Self.chatOrderAsc($0, $1) }
        // De-dupe by stable key (clientId/srv-id) as a final guard.
        var seenKeys = Set<String>()
        messages = result.filter { seenKeys.insert($0.stableKey).inserted }
    }

    /// Carry the parts of a row the server does not know about onto its
    /// freshly-fetched twin: the local file being uploaded, and the album tile
    /// index. The index matters because the server stamps 0 on every part a
    /// phone sends (one request per file), so taking its value at face value
    /// would drop the pick order the moment a part confirmed and re-tile the
    /// mosaic in upload-completion order.
    private func preserveLocalState(_ target: inout Message, from existing: Message) {
        // Only a file that ACTUALLY exists: a deferred send reserves a path
        // before its bytes are produced, and carrying that reservation onto a
        // confirmed row would peg the bubble to a file that never appears
        // instead of letting it fall back to the server's media.
        if target.localMediaURL == nil, let local = existing.localMediaURL,
           !local.isFileURL || FileManager.default.fileExists(atPath: local.path) {
            target.localMediaURL = local
        }
        if (target.mediaGroupIndex ?? 0) == 0, let local = existing.mediaGroupIndex {
            target.mediaGroupIndex = local
        }
    }

    /// Encoder that writes the SAME wire shape `APIClient.decoder` reads back
    /// (snake_case keys + ISO8601-with-fractional-seconds dates), so the
    /// disk-cache round-trip is lossless and dates don't collapse to
    /// distantPast (which would scramble the recency sort).
    private static let messageCacheEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(iso.string(from: date))
        }
        return e
    }()

    /// Persist the confirmed thread to disk on every change, so a message you
    /// JUST sent (or received) is in the cache immediately. Re-entering the
    /// chat then paints it straight from cache instead of briefly dropping it
    /// until the next server fetch — the "messages disappear then reappear"
    /// fix. Pending (id<=0) rows live in PendingOutbox and are restored
    /// separately, so they're excluded here to avoid a double-insert.
    private func persistMessagesCache() {
        // Never persist a mid-history jump window as the cold-start snapshot —
        // it lacks the live tail and would paint stale on next open.
        guard !jumpedAway else { return }
        let confirmed = messages.filter { $0.id > 0 && $0.isDeleted != true }
        guard let data = try? Self.messageCacheEncoder.encode(confirmed) else { return }
        ResponseCache.shared.store(data, for: messagesCacheKey)
    }

    private func insertSorted(_ msg: Message) {
        // Build + assign once so the messages didSet (which rebuilds
        // daySections) fires a single time per insert, not twice.
        var arr = messages
        arr.append(msg)
        arr.sort { Self.chatOrderAsc($0, $1) }
        messages = arr
    }

    // MARK: - Send (optimistic)

    private func mintClientId() -> String {
        optimisticCounter += 1
        return "opt-\(Int(Date().timeIntervalSince1970 * 1000))-\(optimisticCounter)"
    }

    private func optimisticBase(clientId: String) -> Message {
        optimisticCounter += 1
        return Message(
            id: -Int(Date().timeIntervalSince1970 * 1000) - optimisticCounter,
            sender: meUser ?? meId.map { ChatUser(id: $0) },
            createdAt: Date(),
            clientId: clientId,
            sendState: .sending
        )
    }

    func sendText() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        // Edit mode short-circuits a fresh send.
        if let editing = editTarget {
            draft = ""
            editTarget = nil
            applyEdit(messageId: editing.id, text: text)
            return
        }

        let reply = replyTarget?.id
        draft = ""
        clearDraft()
        replyTarget = nil

        let cid = mintClientId()
        var opt = optimisticBase(clientId: cid)
        opt.text = text
        opt.replyTo = reply
        insertSorted(opt)
        PendingOutbox.shared.add(PendingMessage(
            clientId: cid, conversationId: conversationId, kind: "text",
            text: text, replyTo: reply, createdAt: Date()))

        Task {
            do {
                let real = try await ChatAPI.sendMessage(conversationId, text: text, replyTo: reply, clientId: cid)
                confirm(clientId: cid, with: real)
            } catch {
                if !isTransient(error) { markFailed(clientId: cid) }
            }
        }
    }

    // MARK: - Serial upload queue

    // Media uploads run ONE AT A TIME (FIFO). Optimistic bubbles still appear
    // instantly; only the network upload is serialized — so picking an album
    // uploads step-by-step (one finishes, the next starts) instead of firing
    // N concurrent multipart POSTs that saturate the connection and trip the
    // request timeout (the "Не отправлено" storm). Text/location sends are
    // tiny and stay un-queued.
    private var uploadQueue: [(clientId: String, run: () async -> Void)] = []
    private var uploadRunning = false
    /// clientIds currently queued or uploading — so a network-restore resend
    /// (reconcileOutbox) can't re-enqueue an item already in flight.
    private var inFlightUploads: Set<String> = []

    private func enqueueUpload(clientId: String, _ run: @escaping () async -> Void) {
        guard !inFlightUploads.contains(clientId) else { return }
        inFlightUploads.insert(clientId)
        uploadQueue.append((clientId, run))
        drainUploads()
    }

    private func drainUploads() {
        guard !uploadRunning, !uploadQueue.isEmpty else { return }
        uploadRunning = true
        let job = uploadQueue.removeFirst()
        Task { [weak self] in
            await job.run()                   // the job owns confirm()/markFailed()
            guard let self else { return }
            self.inFlightUploads.remove(job.clientId)
            self.uploadRunning = false
            self.drainUploads()
        }
    }

    /// A TRANSIENT error (offline / timeout / connection lost / 5xx) — the send
    /// should stay PENDING (bubble keeps its sending ring, outbox row keeps
    /// failed=false) and resend itself when the network returns, NOT flip to
    /// the red "Не отправлено". Only a real server REJECT (4xx, except 408) is
    /// a hard failure. This is what makes uploads survive an internet drop.
    /// Stable chat ordering: by createdAt, breaking ties on id so album
    /// members created in the same instant keep a deterministic order
    /// (matches the backend's created_at,id ordering).
    static func chatOrderAsc(_ a: Message, _ b: Message) -> Bool {
        let ca = a.createdAt ?? .distantPast, cb = b.createdAt ?? .distantPast
        return ca != cb ? ca < cb : a.id < b.id
    }

    func isTransient(_ error: Error) -> Bool {
        switch error as? APIError {
        case .transport:           return true           // offline / timeout / lost link
        case let .server(status, _): return status == 408 || status >= 500
        case .none:                return error is URLError
        default:                   return false          // 4xx reject, decode, auth
        }
    }

    func sendImage(data: Data, localURL: URL?, mime: String, filename: String,
                   mediaGroupId: String? = nil, mediaGroupIndex: Int? = nil, caption: String? = nil) {
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        if localURL != nil { fullLocalClientIds.insert(cid) }
        var opt = optimisticBase(clientId: cid)
        opt.text = caption ?? ""
        opt.attachmentSize = data.count
        opt.localMediaURL = localURL
        opt.imageUploadUrl = localURL?.absoluteString
        opt.replyTo = reply
        opt.mediaGroupId = mediaGroupId
        opt.mediaGroupIndex = mediaGroupIndex
        opt.uploadProgress = 0
        insertSorted(opt)
        PendingOutbox.shared.add(PendingMessage(
            clientId: cid, conversationId: conversationId, kind: "image", text: caption, replyTo: reply,
            localPath: localURL?.path, filename: filename, mime: mime,
            mediaGroupId: mediaGroupId, mediaGroupIndex: mediaGroupIndex, createdAt: Date()))
        let sink = progressSink(for: cid)
        enqueueUpload(clientId: cid) { [weak self] in
            guard let self else { return }
            guard !self.isCancelled(cid) else { return }
            do {
                let real = try await ChatAPI.sendImage(self.conversationId, imageData: data,
                                                        filename: filename, mime: mime, text: caption, replyTo: reply,
                                                        mediaGroupId: mediaGroupId,
                                                        mediaGroupIndex: mediaGroupIndex,
                                                        clientId: cid, onProgress: sink)
                self.confirm(clientId: cid, with: real)
            } catch { if !self.isTransient(error) { self.markFailed(clientId: cid) } }
        }
    }

    /// Optimistic photo send whose BYTES are produced lazily, after the bubble
    /// and its durable outbox row already exist — the photo twin of
    /// `sendVideoDeferred`, and the reason a picked album can no longer lose
    /// members. Picking N photos used to load each one (an iCloud pull, for a
    /// photo not on the device) BEFORE anything durable was written, so leaving
    /// the chat or killing the app mid-batch dropped every part that hadn't got
    /// that far, and a load that simply returned nil dropped its part with
    /// nothing but a toast. Now the row exists from frame one and a `prepare`
    /// that yields nothing fails VISIBLY, with a retry.
    ///
    /// `prepare` returns the file to upload (a JPEG in the outbox dir), or nil
    /// to fail that bubble.
    @discardableResult
    func sendImageDeferred(filename: String, mime: String,
                           mediaGroupId: String?, mediaGroupIndex: Int? = nil,
                           caption: String? = nil, assetLocalId: String? = nil,
                           prepare: @escaping () async -> URL?) -> String {
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        var opt = optimisticBase(clientId: cid)
        opt.text = caption ?? ""
        opt.replyTo = reply
        opt.mediaGroupId = mediaGroupId
        opt.mediaGroupIndex = mediaGroupIndex
        opt.uploadProgress = 0
        // A photo bubble is recognised BY ITS URL, so a row with none would
        // render as an empty text bubble until the bytes arrive. Point it at a
        // reserved (never written) path instead: the cell reads as a photo,
        // paints its placeholder + upload ring, and repoints to the real file
        // the moment `prepare` yields one.
        let reserved = Self.reservedMediaURL(clientId: cid, ext: "jpg")
        opt.localMediaURL = reserved
        opt.imageUploadUrl = reserved.absoluteString
        insertSorted(opt)
        let stamp = opt.createdAt ?? Date()
        PendingOutbox.shared.add(PendingMessage(
            clientId: cid, conversationId: conversationId, kind: "image", text: caption, replyTo: reply,
            filename: filename, mime: mime,
            mediaGroupId: mediaGroupId, mediaGroupIndex: mediaGroupIndex, createdAt: stamp,
            needsPrepare: true, assetLocalId: assetLocalId))
        let sink = progressSink(for: cid)
        enqueueUpload(clientId: cid) { [weak self] in
            guard let self else { return }
            guard !self.isCancelled(cid) else { return }
            guard let fileURL = await prepare(),
                  let data = try? await Task.detached(priority: .userInitiated, operation: {
                      try Data(contentsOf: fileURL)
                  }).value, !data.isEmpty else {
                self.markFailed(clientId: cid)
                return
            }
            guard !self.isCancelled(cid) else { return }
            self.fullLocalClientIds.insert(cid)
            if let i = self.messages.firstIndex(where: { $0.clientId == cid }) {
                self.messages[i].localMediaURL = fileURL
                self.messages[i].imageUploadUrl = fileURL.absoluteString
                self.messages[i].attachmentSize = data.count
            }
            PendingOutbox.shared.add(PendingMessage(
                clientId: cid, conversationId: self.conversationId, kind: "image", text: caption, replyTo: reply,
                localPath: fileURL.path, filename: filename, mime: mime,
                mediaGroupId: mediaGroupId, mediaGroupIndex: mediaGroupIndex, createdAt: stamp,
                needsPrepare: false, assetLocalId: assetLocalId))
            do {
                let real = try await ChatAPI.sendImage(self.conversationId, imageData: data,
                                                       filename: filename, mime: mime, text: caption, replyTo: reply,
                                                       mediaGroupId: mediaGroupId,
                                                       mediaGroupIndex: mediaGroupIndex,
                                                       clientId: cid, onProgress: sink)
                self.confirm(clientId: cid, with: real)
            } catch { if !self.isTransient(error) { self.markFailed(clientId: cid) } }
        }
        return cid
    }

    /// A reserved (deliberately non-existent) file path for a send whose bytes
    /// haven't been produced yet. Derived from the clientId so the same bubble
    /// resolves to the same path across a restore, and never collides with a
    /// real outbox file (which is UUID-named).
    static func reservedMediaURL(clientId: String, ext: String) -> URL {
        VideoPrep.outboxDir.appendingPathComponent("reserved-\(clientId).\(ext)")
    }

    func sendFile(data: Data, localURL: URL?, filename: String, mime: String) {
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        if localURL != nil { fullLocalClientIds.insert(cid) }
        var opt = optimisticBase(clientId: cid)
        opt.attachmentName = filename
        opt.attachmentSize = data.count
        opt.attachmentUrl = localURL?.absoluteString
        opt.localMediaURL = localURL
        opt.replyTo = reply
        opt.uploadProgress = 0
        insertSorted(opt)
        PendingOutbox.shared.add(PendingMessage(
            clientId: cid, conversationId: conversationId, kind: "file", replyTo: reply,
            localPath: localURL?.path, filename: filename, mime: mime, createdAt: Date()))
        let sink = progressSink(for: cid)
        enqueueUpload(clientId: cid) { [weak self] in
            guard let self else { return }
            do {
                let real = try await ChatAPI.sendAttachment(self.conversationId, fileData: data,
                                                            filename: filename, mime: mime, replyTo: reply,
                                                            clientId: cid, onProgress: sink)
                self.confirm(clientId: cid, with: real)
            } catch { if !self.isTransient(error) { self.markFailed(clientId: cid) } }
        }
    }

    /// Optimistic video send. Inserts a video bubble carrying the LOCAL file
    /// URL (so it plays inline immediately) and uploads on the attachment
    /// field with a live progress ring — distinct from the round circle.
    func sendVideo(data: Data, localURL: URL?, filename: String, mime: String,
                   mediaGroupId: String? = nil, mediaGroupIndex: Int? = nil) {
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        if localURL != nil { fullLocalClientIds.insert(cid) }
        var opt = optimisticBase(clientId: cid)
        opt.attachmentName = filename
        opt.attachmentSize = data.count
        opt.attachmentUrl = localURL?.absoluteString
        opt.localMediaURL = localURL
        opt.replyTo = reply
        opt.mediaGroupId = mediaGroupId
        opt.mediaGroupIndex = mediaGroupIndex
        opt.uploadProgress = 0
        insertSorted(opt)
        PendingOutbox.shared.add(PendingMessage(
            clientId: cid, conversationId: conversationId, kind: "video", replyTo: reply,
            localPath: localURL?.path, filename: filename, mime: mime,
            mediaGroupId: mediaGroupId, mediaGroupIndex: mediaGroupIndex, createdAt: Date()))
        let sink = progressSink(for: cid)
        enqueueUpload(clientId: cid) { [weak self] in
            guard let self else { return }
            guard !self.isCancelled(cid) else { return }
            do {
                let real = try await ChatAPI.sendVideo(self.conversationId, videoData: data,
                                                       filename: filename, mime: mime,
                                                       replyTo: reply, mediaGroupId: mediaGroupId,
                                                       mediaGroupIndex: mediaGroupIndex,
                                                       clientId: cid, onProgress: sink)
                self.confirm(clientId: cid, with: real)
            } catch { if !self.isTransient(error) { self.markFailed(clientId: cid) } }
        }
    }

    /// Optimistic video send where the upload bytes are produced LAZILY (a
    /// transcode) AFTER the bubble appears. Picking several videos can then
    /// show them all as an album instantly — each with an upload ring — instead
    /// of one-by-one as each finishes transcoding. `prepare` returns the final
    /// upload file URL (e.g. the transcoded MP4), or nil to fail that bubble
    /// (shown as a retryable failed message, so a bad video never silently
    /// vanishes from the batch). `posterURL` is an immediately-available local
    /// file used only for the first-frame poster while it sends.
    @discardableResult
    func sendVideoDeferred(posterURL: URL?, filename: String, mime: String,
                           mediaGroupId: String?, mediaGroupIndex: Int? = nil,
                           caption: String? = nil,
                           assetLocalId: String? = nil,
                           prepare: @escaping () async -> URL?) -> String {
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        if posterURL != nil { fullLocalClientIds.insert(cid) }
        var opt = optimisticBase(clientId: cid)
        opt.text = caption ?? ""
        opt.attachmentName = filename
        // Same reservation as the deferred photo: with no poster yet, an empty
        // attachment url would make the row read as TEXT and the album cell
        // would be blank. A reserved .mp4 path keeps it a video bubble until
        // `attachPreview` / the transcode repoints it at real bytes.
        let placeholder = posterURL ?? Self.reservedMediaURL(clientId: cid, ext: "mp4")
        opt.attachmentUrl = placeholder.absoluteString
        // The reservation is used as the LOCAL url too: a bubble pointed at a
        // local file resolves instantly to "nothing to download", where a
        // reserved REMOTE url would send the media layer chasing a file:// it
        // can never fetch.
        opt.localMediaURL = placeholder
        opt.replyTo = reply
        opt.mediaGroupId = mediaGroupId
        opt.mediaGroupIndex = mediaGroupIndex
        opt.uploadProgress = 0
        insertSorted(opt)
        // Durable from frame ONE, before the job is even queued. Uploads are
        // serialized, so picking N videos leaves N-1 of them waiting behind
        // the first one's transcode — and both the queue and the optimistic
        // bubble are view-model state that dies with the screen. The outbox
        // row is the only thing that survives leaving the chat, so it has to
        // exist from the moment the bubble does, not from when the transcode
        // finishes. It is repointed at the prepared file below.
        let stamp = opt.createdAt ?? Date()
        PendingOutbox.shared.add(PendingMessage(
            clientId: cid, conversationId: conversationId, kind: "video", text: caption, replyTo: reply,
            localPath: posterURL?.path, filename: filename, mime: mime,
            mediaGroupId: mediaGroupId, mediaGroupIndex: mediaGroupIndex, createdAt: stamp,
            needsPrepare: true, assetLocalId: assetLocalId))
        let sink = progressSink(for: cid)
        // The whole transcode + upload runs as ONE queued job, so several
        // picked videos transcode + upload one at a time (the bubbles already
        // appeared above) instead of all transcoding/uploading at once.
        enqueueUpload(clientId: cid) { [weak self] in
            guard let self else { return }
            guard !self.isCancelled(cid) else { return }
            // Read the (possibly large) transcoded file OFF the main actor so
            // the UI doesn't freeze (mirrors sendCircle).
            guard let uploadURL = await prepare(),
                  let data = try? await Task.detached(priority: .userInitiated, operation: {
                      try Data(contentsOf: uploadURL)
                  }).value else {
                self.markFailed(clientId: cid)
                return
            }
            guard !self.isCancelled(cid) else { return }
            // Repoint the bubble at the transcoded file now that it exists, so
            // the poster, a retry, and the pre-cache all use the actual uploaded
            // bytes — the original library file can be security-scoped/short-lived.
            self.fullLocalClientIds.insert(cid)
            if let i = self.messages.firstIndex(where: { $0.clientId == cid }) {
                self.messages[i].localMediaURL = uploadURL
                self.messages[i].attachmentUrl = uploadURL.absoluteString
                self.messages[i].attachmentSize = data.count
            }
            // Repoint the (already durable) row at the transcoded file, so a
            // retry re-sends the prepared bytes instead of redoing the export.
            // Same clientId + same createdAt, so it replaces itself in place
            // and the album keeps its send order on a restore.
            PendingOutbox.shared.add(PendingMessage(
                clientId: cid, conversationId: self.conversationId, kind: "video", text: caption, replyTo: reply,
                localPath: uploadURL.path, filename: filename, mime: mime,
                mediaGroupId: mediaGroupId, mediaGroupIndex: mediaGroupIndex, createdAt: stamp,
                needsPrepare: false, assetLocalId: assetLocalId))
            do {
                let real = try await ChatAPI.sendVideo(self.conversationId, videoData: data,
                                                       filename: filename, mime: mime, text: caption,
                                                       replyTo: reply, mediaGroupId: mediaGroupId,
                                                       mediaGroupIndex: mediaGroupIndex,
                                                       clientId: cid, onProgress: sink)
                self.confirm(clientId: cid, with: real)
            } catch { if !self.isTransient(error) { self.markFailed(clientId: cid) } }
        }
        return cid
    }

    /// Repoint a still-sending bubble at a locally-available preview file (a
    /// picked clip's first-frame source). Lets the picker hand the poster over
    /// asynchronously WITHOUT holding up the album: every bubble + outbox row
    /// is created synchronously in pick order first, and each poster drops in
    /// whenever its own fetch resolves. Ignored once the send has moved on, so
    /// it can never overwrite the prepared upload file.
    func attachPreview(clientId: String, localURL: URL?) {
        guard let localURL, localURL.isFileURL,
              FileManager.default.fileExists(atPath: localURL.path),
              let i = messages.firstIndex(where: { $0.clientId == clientId }),
              messages[i].sendState == .sending else { return }
        // Only fills an EMPTY slot (nothing, or a reservation whose bytes were
        // never produced) — never overwrites a real file the send already has.
        if let current = messages[i].localMediaURL,
           FileManager.default.fileExists(atPath: current.path) { return }
        messages[i].localMediaURL = localURL
        if messages[i].kind == .image {
            messages[i].imageUploadUrl = localURL.absoluteString
        } else {
            messages[i].attachmentUrl = localURL.absoluteString
        }
    }

    /// Optimistic location send (static or live). Inserts a location bubble
    /// immediately, then posts the coords. When `liveMinutes > 0` the server
    /// stamps `location_live_until`; once the real message lands we begin the
    /// heartbeat that PATCHes our moving coordinate every ~10 s until it
    /// expires (Telegram live-location), best-effort.
    func sendLocation(lat: Double, lon: Double, label: String?, liveMinutes: Int) {
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        var opt = optimisticBase(clientId: cid)
        opt.locationLat = FlexibleDouble(lat)
        opt.locationLon = FlexibleDouble(lon)
        opt.locationLabel = label
        if liveMinutes > 0 {
            opt.locationLiveUntil = Date().addingTimeInterval(TimeInterval(liveMinutes * 60))
        }
        opt.replyTo = reply
        insertSorted(opt)
        Task {
            do {
                let real = try await ChatAPI.sendLocation(conversationId, lat: lat, lon: lon,
                                                          label: label,
                                                          liveMinutes: liveMinutes > 0 ? liveMinutes : nil,
                                                          replyTo: reply)
                confirm(clientId: cid, with: real)
                if liveMinutes > 0, real.id > 0 {
                    startLiveLocation(messageId: real.id, until: real.locationLiveUntil
                        ?? Date().addingTimeInterval(TimeInterval(liveMinutes * 60)))
                }
            } catch { markFailed(clientId: cid) }
        }
    }

    /// Send a picked contact as a plaintext contact card (the backend has no
    /// contact field — see ChatAPI.sendVideo note). Optimistic like text.
    func sendContact(card: String) {
        let trimmed = card.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        var opt = optimisticBase(clientId: cid)
        opt.text = trimmed
        opt.replyTo = reply
        insertSorted(opt)
        Task {
            do {
                let real = try await ChatAPI.sendMessage(conversationId, text: trimmed, replyTo: reply)
                confirm(clientId: cid, with: real)
            } catch { markFailed(clientId: cid) }
        }
    }

    func sendVoice(data: Data, localURL: URL?, duration: Int) {
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        if localURL != nil { fullLocalClientIds.insert(cid) }
        var opt = optimisticBase(clientId: cid)
        opt.voiceUrl = localURL?.absoluteString
        opt.voiceDuration = duration
        opt.localMediaURL = localURL
        opt.replyTo = reply
        opt.uploadProgress = 0
        insertSorted(opt)
        PendingOutbox.shared.add(PendingMessage(
            clientId: cid, conversationId: conversationId, kind: "voice", replyTo: reply,
            localPath: localURL?.path, duration: duration, createdAt: Date()))
        let sink = progressSink(for: cid)
        enqueueUpload(clientId: cid) { [weak self] in
            guard let self else { return }
            do {
                let real = try await ChatAPI.sendVoice(self.conversationId, audioData: data, duration: duration,
                                                        replyTo: reply, clientId: cid, onProgress: sink)
                self.confirm(clientId: cid, with: real)
            } catch { if !self.isTransient(error) { self.markFailed(clientId: cid) } }
        }
    }

    /// Optimistic circle send — one continuous clip, one multipart upload.
    /// The recorder produces a SINGLE mp4 (mic + both lenses, the writer kept
    /// appending across any mid-record flip), so the send is a straight
    /// `circle_video` POST: no segments, no group token, no server concat, no
    /// upload race. The instant the user taps send we insert the circle
    /// Message carrying the LOCAL file URL (so the bubble shows its captured
    /// frame immediately, before bytes finish), upload the file with a live
    /// progress ring, then pre-cache the exact same file under the server URL
    /// the echo returns so re-entering the chat re-mounts straight to the
    /// merged clip with no re-download. On the server echo (matched by the
    /// stable clientId) the optimistic round collapses onto the real one.
    func sendCircle(localURL: URL, duration: Int) {
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        // The recorder hands us a clip in a VOLATILE temp dir
        // (NSTemporaryDirectory) that the OS can reap before `confirm()`
        // runs `preCacheLocal`. Copy it ONCE into a persistent app-cache
        // location keyed by the clientId so it survives until the server
        // echo lands, and drive the optimistic bubble off that copy. If the
        // copy fails we fall back to the temp url (still better than nothing).
        let persistent = persistCircleClip(from: localURL, clientId: cid) ?? localURL
        var opt = optimisticBase(clientId: cid)
        opt.circleVideoUrl = persistent.absoluteString
        opt.circleDuration = duration
        opt.localMediaURL = persistent
        opt.replyTo = reply
        opt.uploadProgress = 0
        // The local file IS the whole clip now (Option A: one continuous
        // file), so it's always safe to pre-cache for instant re-entry.
        fullLocalClientIds.insert(cid)
        insertSorted(opt)
        PendingOutbox.shared.add(PendingMessage(
            clientId: cid, conversationId: conversationId, kind: "circle", replyTo: reply,
            localPath: persistent.path, duration: duration, createdAt: Date()))
        let sink = progressSink(for: cid)
        let convoId = conversationId
        enqueueUpload(clientId: cid) { [weak self] in
            guard let self else { return }
            do {
                // Read off the main actor so the UI stays smooth while the
                // multi-MB clip loads. Read from the PERSISTENT copy so the
                // upload bytes match exactly what we'll pre-cache.
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: persistent)
                }.value
                let real = try await ChatAPI.sendCircleVideo(
                    convoId, videoData: data, duration: duration, replyTo: reply,
                    clientId: cid, onProgress: { f in sink(f) })
                self.confirm(clientId: cid, with: real)
            } catch { if !self.isTransient(error) { self.markFailed(clientId: cid) } }
        }
    }

    /// Persistent staging dir for just-recorded circle clips — a child of
    /// Caches (NOT NSTemporaryDirectory, which the OS can reap mid-flight),
    /// so the optimistic file is guaranteed to still exist when `confirm()`
    /// copies it into the deterministic media slot. Created lazily.
    private static let circleSendStage: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("zoojoy-circle-outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// Copy a freshly-recorded circle clip into the persistent outbox under a
    /// clientId-keyed name. Returns the persistent URL (or nil if the source
    /// is missing / the copy fails). Idempotent — overwrites a prior copy for
    /// the same clientId (a retry re-sends the same row).
    private func persistCircleClip(from src: URL, clientId: String) -> URL? {
        guard src.isFileURL,
              FileManager.default.fileExists(atPath: src.path) else {
            circleCacheLog.error("persist MISS-SOURCE cid=\(clientId, privacy: .public) src=\(src.path, privacy: .public)")
            return nil
        }
        let ext = src.pathExtension.isEmpty ? "mp4" : src.pathExtension
        let dest = Self.circleSendStage.appendingPathComponent("\(clientId).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.copyItem(at: src, to: dest)
            let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
            let size = (attrs?[.size] as? Int) ?? -1
            circleCacheLog.info("persist WROTE cid=\(clientId, privacy: .public) dest=\(dest.lastPathComponent, privacy: .public) bytes=\(size, privacy: .public)")
            return dest
        } catch {
            circleCacheLog.error("persist COPY-FAIL cid=\(clientId, privacy: .public) err=\(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Builds an off-main upload-progress callback that writes the
    /// bytes-sent fraction back onto the optimistic row (keyed by clientId)
    /// so the bubble fills its ring in real time. `APIClient` invokes it on
    /// a background queue, so we hop to the main actor before mutating the
    /// `@Published` array.
    private func progressSink(for clientId: String) -> @Sendable (Double) -> Void {
        { [weak self] fraction in
            Task { @MainActor in
                guard let self,
                      let i = self.messages.firstIndex(where: { $0.clientId == clientId }),
                      self.messages[i].sendState == .sending else { return }
                self.messages[i].uploadProgress = min(1, fraction)
            }
        }
    }

    private func confirm(clientId: String, with response: Message) {
        // An idempotent replay of an album member answers with the whole group
        // folded onto its head, so bind to THIS member's part — not the head.
        var real = response.albumPart(matching: clientId)
        // Cancelled while the bytes were already on the wire: the send landed,
        // but the user asked for it gone. Reap the row and drop the echo rather
        // than resurrecting a bubble they deleted.
        if isCancelled(clientId) {
            fullLocalClientIds.remove(clientId)
            PendingOutbox.shared.remove(clientId: clientId, conversationId: conversationId)
            if real.id > 0 { Task { try? await ChatAPI.deleteMessage(real.id) } }
            return
        }
        guard let i = messages.firstIndex(where: { $0.clientId == clientId }) else {
            insertSorted(real)
            return
        }
        real.clientId = clientId
        preserveLocalState(&real, from: messages[i])
        // Pre-seed the media cache: copy the just-sent local file into the
        // deterministic slot keyed by the SERVER url the send returned. On a
        // later re-entry a fresh bubble has no `localMediaURL` (the temp file
        // is gone) and would otherwise show a black circle behind a download
        // ring — this keeps the sent circle / voice / photo / video visible
        // with no re-download (RN `preCacheLocal` parity). The "circle
        // disappears on re-enter" fix. Only when the local file is the
        // COMPLETE clip (see `fullLocalClientIds`).
        if fullLocalClientIds.contains(clientId) {
            // Repoint the row's local file at the deterministic cache slot
            // (which now holds the same bytes) so the current session keeps a
            // VALID local file even after the outbox copy is reaped — and so
            // it's the identical slot `bind()` reads on re-entry.
            if let slot = preCacheSentMedia(local: messages[i].localMediaURL, server: real) {
                real.localMediaURL = slot
            }
        }
        fullLocalClientIds.remove(clientId)
        real.sendState = .sent
        real.uploadProgress = nil
        messages[i] = real
        clientIdByServerId[real.id] = clientId
        // Confirmed by the server — drop it from the persisted outbox.
        PendingOutbox.shared.remove(clientId: clientId, conversationId: conversationId)
        // Cache the now-confirmed thread so a re-enter shows this message
        // straight from disk (never disappears waiting for a fetch).
        persistMessagesCache()
    }

    /// Copy a freshly-sent local file into the disk cache under the server
    /// url the echo carries, so re-entering the chat re-mounts the bubble
    /// straight into `.ready` instead of re-downloading (or, for a circle,
    /// flashing a black download ring where the round used to be). Returns
    /// the verified cache-slot URL (so `confirm()` can repoint the live row
    /// at it) or nil when nothing was cached.
    @discardableResult
    private func preCacheSentMedia(local: URL?, server: Message) -> URL? {
        guard let local, local.isFileURL else { return nil }
        switch server.kind {
        case .circle:
            guard let u = server.circleVideoURL else { return nil }
            // Write the persistent copy into the deterministic media slot and
            // VERIFY it landed in EXACTLY the slot `bind()` reads on re-entry
            // via `cached(for:)` — same `path(for:kind:)` → `stableKey` for
            // both, so a hit here is a guaranteed hit there regardless of the
            // rotating signed token. If the slot is empty afterward the
            // re-enter would re-download (the bug), so we log loudly rather
            // than silently relying on it.
            let wrote = ChatMediaCache.preCacheLocal(localFile: local, serverURL: u, kind: .circle)
            let expected = ChatMediaCache.path(for: u, kind: .circle)
            let hit = ChatMediaCache.cached(for: u, kind: .circle)
            let verified = (hit?.path == expected.path && wrote?.path == expected.path)
            if verified {
                circleCacheLog.info("preCache VERIFIED circle slot=\(expected.lastPathComponent, privacy: .public) key=\(ChatMediaCache.stableKey(u), privacy: .public)")
            } else {
                circleCacheLog.error("preCache UNVERIFIED circle wrote=\(wrote?.lastPathComponent ?? "nil", privacy: .public) expected=\(expected.lastPathComponent, privacy: .public) cached=\(hit?.lastPathComponent ?? "nil", privacy: .public) key=\(ChatMediaCache.stableKey(u), privacy: .public)")
            }
            // The outbox copy has served its purpose (the bytes are now in
            // the read slot); drop it so the staging dir doesn't grow.
            if verified, local.path.hasPrefix(Self.circleSendStage.path) {
                try? FileManager.default.removeItem(at: local)
            }
            return verified ? expected : nil
        case .voice:
            if let u = server.voiceURL {
                return ChatMediaCache.preCacheLocal(localFile: local, serverURL: u, kind: .voice)
            }
        case .image:
            if let u = server.displayImageURL {
                return ChatMediaCache.preCacheLocal(localFile: local, serverURL: u, kind: .photo)
            }
        case .video, .file:
            if let u = server.attachmentURL {
                return ChatMediaCache.preCacheLocal(localFile: local, serverURL: u, kind: .file)
            }
        default:
            break
        }
        return nil
    }

    private func markFailed(clientId: String) {
        fullLocalClientIds.remove(clientId)
        guard !isCancelled(clientId) else {
            PendingOutbox.shared.remove(clientId: clientId, conversationId: conversationId)
            return
        }
        // FLAG the durable row rather than deleting it. A rejected send has to
        // outlive the screen: an album member that fails while its siblings go
        // through must still be sitting there, red and retryable, after you
        // leave the chat or the app is force-quit — vanishing silently is the
        // whole complaint. It can't become the old "ghost" (a failed card that
        // came back forever) because retry now reuses this exact row and its
        // clientId, so a success reaps it; `pruneStale` sweeps rows the user
        // abandoned. Transient/offline errors never reach here — those stay
        // pending and resend on reconnect.
        PendingOutbox.shared.markFailed(clientId: clientId, conversationId: conversationId)
        guard let i = messages.firstIndex(where: { $0.clientId == clientId }) else { return }
        messages[i].sendState = .failed
        messages[i].uploadProgress = nil
    }

    /// Sends the user cancelled (deleted the unsent bubble) this session. A
    /// queued job checks this before each network step, so a cancel can't be
    /// undone by an upload that was already in flight re-inserting the row.
    private var cancelledClientIds: Set<String> = []

    private func isCancelled(_ clientId: String) -> Bool {
        cancelledClientIds.contains(clientId)
    }

    // MARK: - Outbox (pending-send persistence)

    /// Paint the persisted pending sends as bubbles immediately on open, so a
    /// message that was still "sending" when you left the chat (or killed the
    /// app) is right there instead of vanishing. Reconciliation/retry happens
    /// after the server fetch (`reconcileOutbox`).
    private func restorePendingBubbles() {
        // Sort by the ORIGINAL send time: `add` rewrites a row by removing and
        // re-appending it, so on-disk order stops tracking send order once an
        // album member has been repointed at its prepared file.
        let rows = PendingOutbox.shared.load(conversationId)
            .sorted { $0.createdAt < $1.createdAt }
        // Unsent bubbles belong at the BOTTOM of the thread (their eventual
        // server created_at is the upload time, not the pick time), so they're
        // stamped from now — spaced 1ms apart so `chatOrderAsc` keeps them in
        // send order. Without the spacing equal timestamps tie and the
        // tiebreak falls to id, which is minted descending here and would
        // reverse the mosaic.
        let base = Date()
        var slot = 0
        for p in rows {
            if messages.contains(where: { $0.clientId == p.clientId }) { continue }
            var opt = optimisticBase(clientId: p.clientId)
            opt.text = p.text ?? ""
            opt.replyTo = p.replyTo
            // A row flagged failed comes back RED and retryable, not gone. This
            // is what stops an album member the server rejected from silently
            // disappearing the moment the chat (or the app) is re-opened.
            opt.sendState = p.failed ? .failed : .sending
            opt.uploadProgress = p.failed ? nil : 0
            opt.createdAt = base.addingTimeInterval(Double(slot) * 0.001)
            slot += 1
            // Carry the album group id + tile position onto the restored bubble
            // so a still-uploading album left mid-send re-groups into ONE album
            // bubble, in pick order, instead of splitting back into one-by-one
            // media in whatever order the uploads happened to finish.
            opt.mediaGroupId = p.mediaGroupId
            opt.mediaGroupIndex = p.mediaGroupIndex
            // A deferred send whose bytes were never produced has no file yet;
            // it still has to read as a photo/video rather than an empty text
            // bubble, so fall back to the same reserved path the live send uses.
            let url = p.localPath.map { URL(fileURLWithPath: $0) }
            func placeholder(_ ext: String) -> URL {
                url ?? Self.reservedMediaURL(clientId: p.clientId, ext: ext)
            }
            switch p.kind {
            case "image":  opt.localMediaURL = placeholder("jpg"); opt.imageUploadUrl = placeholder("jpg").absoluteString
            case "file":   opt.localMediaURL = url; opt.attachmentUrl = url?.absoluteString; opt.attachmentName = p.filename
            case "video":  opt.localMediaURL = placeholder("mp4"); opt.attachmentUrl = placeholder("mp4").absoluteString; opt.attachmentName = p.filename
            case "voice":  opt.localMediaURL = url; opt.voiceUrl = url?.absoluteString; opt.voiceDuration = p.duration
            case "circle": opt.localMediaURL = url; opt.circleVideoUrl = url?.absoluteString; opt.circleDuration = p.duration
                           if url != nil { fullLocalClientIds.insert(p.clientId) }
            default: break
            }
            insertSorted(opt)
        }
    }

    /// After the server fetch: anything in the outbox that DID reach the server
    /// (its clientId now maps to a real row) is dropped; the rest genuinely
    /// never sent, so retry it. Avoids duplicates from re-sending a message the
    /// server already has.
    private func reconcileOutbox() {
        // Oldest first, so a resumed album re-queues in PICK order — the upload
        // queue is FIFO, and disk order can predate the in-place rewrite that
        // keeps a repointed member in its original slot.
        for p in PendingOutbox.shared.load(conversationId).sorted(by: { $0.createdAt < $1.createdAt }) {
            let landed = messages.contains { $0.clientId == p.clientId && $0.id > 0 }
            if landed {
                PendingOutbox.shared.remove(clientId: p.clientId, conversationId: conversationId)
            } else if p.failed {
                // A rejected send is NOT auto-retried (that's what made the old
                // failure storm) and NOT reaped — its red bubble stays put with
                // its retry until the user acts or `pruneStale` sweeps it.
                continue
            } else {
                resendPending(p)
            }
        }
    }

    private func resendPending(_ p: PendingMessage) {
        let cid = p.clientId, reply = p.replyTo
        // Route through the SAME serial queue (with the in-flight guard) so a
        // batch of pending items resends one-at-a-time and never doubles an
        // item that's already uploading.
        enqueueUpload(clientId: cid) { [weak self] in
            guard let self else { return }
            guard !self.isCancelled(cid) else { return }
            var p = p
            do {
                if p.kind == "text" {
                    let real = try await ChatAPI.sendMessage(self.conversationId, text: p.text ?? "", replyTo: reply, clientId: cid)
                    self.confirm(clientId: cid, with: real); return
                }
                // The row does NOT yet point at usable upload bytes when either
                // the library fetch / transcode was still queued behind a
                // sibling when the chat closed (`needsPrepare`), or the file it
                // was written with is gone — the outbox lives in Caches, which
                // iOS reaps under pressure, and that used to turn a days-old
                // pending album into a wall of permanent failures. Only photos
                // and videos can be re-derived (they carry the library asset
                // id); a voice note or a document has one copy and no source.
                let bytesReady = p.localPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
                let derivable = p.kind == "image" || p.kind == "video"
                if derivable, p.needsPrepare == true || !bytesReady {
                    guard let prepared = await Self.prepareRestoredMedia(p) else {
                        self.markFailed(clientId: cid); return
                    }
                    guard !self.isCancelled(cid) else { return }
                    p.localPath = prepared.path
                    p.needsPrepare = false
                    PendingOutbox.shared.add(p)
                    self.fullLocalClientIds.insert(cid)
                    if let i = self.messages.firstIndex(where: { $0.clientId == cid }) {
                        self.messages[i].localMediaURL = prepared
                        if p.kind == "image" {
                            self.messages[i].imageUploadUrl = prepared.absoluteString
                        } else {
                            self.messages[i].attachmentUrl = prepared.absoluteString
                        }
                    }
                }
                guard let path = p.localPath, FileManager.default.fileExists(atPath: path) else { self.markFailed(clientId: cid); return }
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: URL(fileURLWithPath: path))
                }.value
                guard !self.isCancelled(cid) else { return }
                let sink = self.progressSink(for: cid)
                let convoId = self.conversationId
                let real: Message
                switch p.kind {
                case "image":  real = try await ChatAPI.sendImage(convoId, imageData: data, filename: p.filename ?? "photo.jpg", mime: p.mime ?? "image/jpeg", text: p.text, replyTo: reply, mediaGroupId: p.mediaGroupId, mediaGroupIndex: p.mediaGroupIndex, clientId: cid, onProgress: sink)
                case "file":   real = try await ChatAPI.sendAttachment(convoId, fileData: data, filename: p.filename ?? "file", mime: p.mime ?? "application/octet-stream", replyTo: reply, clientId: cid, onProgress: sink)
                case "video":  real = try await ChatAPI.sendVideo(convoId, videoData: data, filename: p.filename ?? "video.mp4", mime: p.mime ?? "video/mp4", text: p.text, replyTo: reply, mediaGroupId: p.mediaGroupId, mediaGroupIndex: p.mediaGroupIndex, clientId: cid, onProgress: sink)
                case "voice":  real = try await ChatAPI.sendVoice(convoId, audioData: data, duration: p.duration ?? 0, replyTo: reply, clientId: cid, onProgress: sink)
                case "circle": real = try await ChatAPI.sendCircleVideo(convoId, videoData: data, duration: p.duration ?? 0, replyTo: reply, clientId: cid, onProgress: sink)
                default: self.markFailed(clientId: cid); return
                }
                self.confirm(clientId: cid, with: real)
            } catch { if !self.isTransient(error) { self.markFailed(clientId: cid) } }
        }
    }

    /// Re-derive the upload file for a restored send whose bytes were never
    /// produced. Prefers the path the row was written with; when that file is
    /// gone (a Photos-library URL is only valid for the session that vended it,
    /// and the outbox lives in Caches, which the OS may reap) it re-exports the
    /// original from the asset id. nil means the send genuinely cannot be
    /// completed — the caller turns that into a visible, retryable failure.
    private static func prepareRestoredMedia(_ p: PendingMessage) async -> URL? {
        let onDisk: URL? = p.localPath
            .map { URL(fileURLWithPath: $0) }
            .flatMap { FileManager.default.isReadableFile(atPath: $0.path) ? $0 : nil }
        let asset = p.assetLocalId.flatMap {
            PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject
        }
        if p.kind == "image" {
            if let onDisk, VideoPrep.fileSize(onDisk) > 0 { return onDisk }
            guard let asset else { return nil }
            return await PhotoPrep.exportJPEG(asset)
        }
        var original = onDisk
        if original == nil, let asset {
            original = await VideoPrep.exportOriginal(asset)
        }
        guard original != nil else { return nil }
        return await VideoPrep.prepareUpload(original: original)
    }

    /// Retry a failed send by REUSING the same clientId + the existing outbox
    /// row (never minting a new id). This is the fix for the "ghost" bug: the
    /// old retry re-sent via send* helpers that minted a fresh clientId, so the
    /// original failed PendingMessage was orphaned in the outbox and re-painted
    /// every re-open forever. One identity end-to-end means confirm() reaps the
    /// one true row and no ghost can exist.
    func retry(_ msg: Message) {
        guard msg.sendState == .failed, let cid = msg.clientId else { return }
        guard var p = PendingOutbox.shared.load(conversationId).first(where: { $0.clientId == cid })
                ?? pendingMessage(from: msg, clientId: cid) else {
            // No durable row and nothing to rebuild from — drop the dead bubble.
            messages.removeAll { $0.clientId == cid }
            return
        }
        p.failed = false
        // A retry can be raised on a bubble the user cancelled earlier in the
        // session (the row is gone, but a stale copy of the Message may still
        // be held by a menu); clear the tombstone so this attempt is allowed.
        cancelledClientIds.remove(cid)
        if let i = messages.firstIndex(where: { $0.clientId == cid }) {
            messages[i].sendState = .sending
            messages[i].uploadProgress = p.kind == "text" ? nil : 0
        }
        if p.kind != "text", let path = p.localPath,
           FileManager.default.fileExists(atPath: path) { fullLocalClientIds.insert(cid) }
        PendingOutbox.shared.add(p)          // overwrite the same-cid row, failed:false
        resendPending(p)
    }

    /// Retry every failed member of one album in tile order, so a group that
    /// came out half-sent can be completed in one action instead of tapping
    /// each red tile. Untouched members keep going / stay sent.
    func retryAlbum(_ group: [Message]) {
        for m in group.albumOrdered where m.sendState == .failed { retry(m) }
    }

    /// True when at least one member of this group failed — drives the album's
    /// «Отправить снова» affordance.
    func hasFailedMember(_ group: [Message]) -> Bool {
        group.contains { $0.sendState == .failed }
    }

    /// Rebuild a `PendingMessage` from a failed optimistic bubble when its
    /// outbox row is missing (legacy orphan), so retry still reuses its
    /// clientId rather than dropping the message.
    private func pendingMessage(from msg: Message, clientId: String) -> PendingMessage? {
        let kindStr: String
        switch msg.kind {
        case .image:  kindStr = "image"
        case .video:  kindStr = "video"
        case .file:   kindStr = "file"
        case .voice:  kindStr = "voice"
        case .circle: kindStr = "circle"
        default:      kindStr = "text"
        }
        if kindStr == "text" {
            guard !msg.text.isEmpty else { return nil }
            return PendingMessage(clientId: clientId, conversationId: conversationId, kind: "text",
                                  text: msg.text, replyTo: msg.replyTo, createdAt: msg.createdAt ?? Date())
        }
        guard let local = msg.localMediaURL, local.isFileURL,
              FileManager.default.fileExists(atPath: local.path) else { return nil }
        return PendingMessage(clientId: clientId, conversationId: conversationId, kind: kindStr,
                              text: msg.text.isEmpty ? nil : msg.text, replyTo: msg.replyTo,
                              localPath: local.path, filename: msg.attachmentName, mime: nil,
                              duration: msg.voiceDuration ?? msg.circleDuration,
                              mediaGroupId: msg.mediaGroupId, mediaGroupIndex: msg.mediaGroupIndex,
                              createdAt: msg.createdAt ?? Date())
    }

    // MARK: - Forward

    /// Re-send an existing message into another conversation (Telegram
    /// «Переслать»). Reuses the EXISTING send endpoints — no new backend.
    ///
    /// • text / contact / location-as-text → the message text is re-sent as
    ///   plain text (a forward into a DIFFERENT thread, so there's no
    ///   optimistic bubble in THIS view to manage).
    /// • image / video / file / voice / circle → the caption text is
    ///   forwarded as plain text. The send endpoints only accept freshly
    ///   uploaded bytes (no "re-send an existing remote URL" path), so the
    ///   media itself is NOT re-uploaded — only its caption travels.
    ///   When a media message carries no caption, a short kind label
    ///   (the same one the chat list shows) is forwarded instead so the
    ///   forward is never silently empty.
    /// Transient "Переслано" confirmation shown after a successful forward
    /// (the target is a different thread, so there's no bubble here to flip).
    @Published var forwardToast: String?

    func forward(message: Message, toConversationId targetId: Int) {
        // Real server-side forward: the backend copies the source message's
        // text AND media (circle video, image, voice, file, location) into
        // the target by file reference, so a circle forwards as a circle —
        // not as the «🎥 Кружок» placeholder text. Needs a server id; an
        // optimistic/not-yet-sent bubble has none, so fall back to text.
        let cid = mintClientId()
        let fallback: String? = message.id > 0 ? nil : {
            let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = (trimmed.isEmpty ? message.previewText : trimmed)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return body.isEmpty ? nil : body
        }()
        // Was fire-and-forget with `try?`, so a failed forward (e.g. target
        // was a hidden/blocked thread) vanished silently and looked like it
        // "disappeared after reopen". Now we await the result and surface
        // success (toast) or failure (error alert) so the outcome is real.
        Task {
            do {
                if message.id > 0 {
                    _ = try await ChatAPI.forwardMessage(targetId, sourceMessageId: message.id, clientId: cid)
                } else if let fallback {
                    _ = try await ChatAPI.sendMessage(targetId, text: fallback, clientId: cid)
                } else {
                    return
                }
                showForwardToast(t("chat.forwarded", "Переслано"))
            } catch {
                actionError = zjErrorMessage(error)
            }
        }
    }

    private func showForwardToast(_ text: String) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { forwardToast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_700_000_000)
            withAnimation(.easeOut(duration: 0.25)) {
                if forwardToast == text { forwardToast = nil }
            }
        }
    }

    // MARK: - Reactions

    func toggleReaction(_ msg: Message, emoji: String) {
        guard msg.id > 0 else { return }
        guard let i = messages.firstIndex(where: { $0.id == msg.id }) else { return }
        // Snapshot for rollback if the server rejects the toggle.
        let snapshot = messages[i].reactions
        // Optimistic toggle — instant. The server is authoritative for the
        // distinct-emoji cap (per tier); rather than guess it locally (and
        // risk removing the wrong capsule), we let the HTTP response reconcile.
        var rs = snapshot
        if let ri = rs.firstIndex(where: { $0.emoji == emoji }) {
            if rs[ri].mine {
                rs[ri].count -= 1
                rs[ri].mine = false
                if rs[ri].count <= 0 { rs.remove(at: ri) }
            } else {
                rs[ri].count += 1
                rs[ri].mine = true
            }
        } else {
            rs.append(Reaction(emoji: emoji, count: 1, mine: true))
        }
        messages[i].reactions = rs
        bumpReaction(msg.id)
        Task {
            do {
                // Reconcile against server truth, merged into the existing
                // capsule order so nothing reorders/flips after the tap.
                let result = try await ChatAPI.reactToMessage(msg.id, emoji: emoji)
                if let j = messages.firstIndex(where: { $0.id == result.messageId }) {
                    messages[j].reactions = Self.mergeReactions(messages[j].reactions, server: result.reactions)
                }
            } catch {
                // Roll back so a failed reaction doesn't linger unconfirmed.
                if let j = messages.firstIndex(where: { $0.id == msg.id }) {
                    messages[j].reactions = snapshot
                }
            }
        }
    }

    /// Merge a server reaction summary into the current capsule order: keep
    /// the on-screen order of emojis already shown (updating their count/mine),
    /// drop any the server no longer reports, then append server-only emojis.
    /// Keeps the row visually stable across the optimistic→confirmed handoff.
    private static func mergeReactions(_ current: [Reaction], server: [Reaction]) -> [Reaction] {
        let byEmoji = Dictionary(server.map { ($0.emoji, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Reaction] = []
        var seen = Set<String>()
        for r in current {
            if let s = byEmoji[r.emoji] { out.append(s); seen.insert(r.emoji) }
        }
        for s in server where !seen.contains(s.emoji) { out.append(s) }
        return out
    }

    // MARK: - Edit / delete

    func beginEdit(_ msg: Message) {
        editTarget = msg
        replyTarget = nil
        draft = msg.text
    }

    func cancelEdit() {
        editTarget = nil
        draft = ""
    }

    private func applyEdit(messageId: Int, text: String) {
        if let i = messages.firstIndex(where: { $0.id == messageId }) {
            messages[i].text = text
            messages[i].editedAt = Date()
        }
        Task {
            if let real = try? await ChatAPI.editMessage(messageId, text: text),
               let i = messages.firstIndex(where: { $0.id == real.id }) {
                var real = real
                real.clientId = messages[i].clientId
                real.sendState = .sent
                messages[i] = real
            }
        }
    }

    func delete(_ msg: Message) {
        // Deleting a bubble the server has never seen is a CANCEL. Reaping the
        // durable row is the whole point: without it the send came back as a
        // ghost on the next open and re-uploaded itself — the orphan the album
        // path is most exposed to, since cancelling one member of a mosaic
        // leaves nine siblings behind that must be untouched.
        guard msg.id > 0 else {
            if let cid = msg.clientId {
                cancelledClientIds.insert(cid)
                fullLocalClientIds.remove(cid)
                PendingOutbox.shared.remove(clientId: cid, conversationId: conversationId)
            }
            messages.removeAll { $0.clientId == msg.clientId }
            return
        }
        let snapshot = messages
        messages.removeAll { $0.id == msg.id }
        Task {
            do { try await ChatAPI.deleteMessage(msg.id) }
            catch { messages = snapshot }
        }
    }

    // MARK: - Message requests (accept / decline)

    @Published var requestBusy = false

    /// True when this conversation is a pending request and I'm the one who
    /// must accept or decline it (i.e. I did NOT initiate it).
    var isIncomingRequest: Bool {
        guard let c = conversation, c.isRequest else { return false }
        return c.requestInitiator != meId
    }

    /// True when this is a pending request I sent and I'm waiting on the
    /// other side to accept.
    var isOutgoingRequest: Bool {
        guard let c = conversation, c.isRequest else { return false }
        return c.requestInitiator == meId
    }

    func acceptRequest() {
        guard let c = conversation, c.isRequest else { return }
        let snapshot = c
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            conversation?.isRequest = false
        }
        Task {
            do {
                try await ChatAPI.acceptRequest(conversationId)
                await loadConversation()
                await loadMessages()
            } catch {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { conversation = snapshot }
                actionError = zjErrorMessage(error)
            }
        }
    }

    // MARK: - Forwarding restriction (Telegram "restrict saving")

    /// Whether forwarding this chat's messages is currently disabled. Drives
    /// the More-menu toggle label and hides the per-message Forward action.
    var forwardingDisabled: Bool { conversation?.forwardingDisabled ?? false }

    /// Toggle Telegram "restrict saving" for this chat. Optimistic: the flag
    /// flips at once (so the Forward action hides instantly and the menu
    /// label updates); rolls back + surfaces an error on failure.
    func toggleForwarding() {
        guard let c = conversation else { return }
        let snapshot = c
        let next = !c.forwardingDisabled
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            conversation?.forwardingDisabled = next
        }
        Task {
            do {
                let saved = try await ChatAPI.setForwarding(conversationId, disabled: next)
                if conversation?.forwardingDisabled != saved {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        conversation?.forwardingDisabled = saved
                    }
                }
            } catch {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { conversation = snapshot }
                actionError = zjErrorMessage(error)
            }
        }
    }

    /// Declines the request. The screen pops instantly (returns true at
    /// once) while the decline fires in the background; on a network failure
    /// the conversation state is restored and the error surfaced.
    func declineRequest() async -> Bool {
        guard let c = conversation, c.isRequest else { return false }
        let snapshot = c
        Task {
            do { try await ChatAPI.declineRequest(conversationId) }
            catch {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { conversation = snapshot }
                actionError = zjErrorMessage(error)
            }
        }
        return true
    }

    // MARK: - Typing

    func noteTyping() {
        let now = Date()
        guard now.timeIntervalSince(lastTypingSent) > 1.5 else { return }
        lastTypingSent = now
        Task { await ChatAPI.postTyping(conversationId) }
    }

    // MARK: - Composer draft (per-chat, Telegram-style)

    /// Persist (or clear) the composer's unsent text for this conversation.
    /// Called on every text change. NEVER saves while editing an existing
    /// message (an edit's text isn't a draft), and clears the stored draft
    /// once the field becomes empty so a sent/cancelled chat reopens clean.
    func noteDraftChanged() {
        guard editTarget == nil else { return }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            clearDraft()
        } else {
            UserDefaults.standard.set(draft, forKey: draftKey)
        }
    }

    /// Drop the stored draft (on a successful send or when the field empties).
    private func clearDraft() {
        UserDefaults.standard.removeObject(forKey: draftKey)
    }

    // MARK: - Header helpers

    var headerTitle: String {
        if let c = conversation, c.isSavedMessages { return t("chat.savedTitleShort", "Сохранённые") }
        if let c = conversation, c.isGroup { return c.displayTitle }
        if let p = presence, let n = p.displayName, !n.isEmpty { return n }
        return conversation?.displayTitle ?? t("tabs.chat", "Чат")
    }

    /// The header avatar URL — seeded from the conversation so it paints
    /// instantly, upgraded to the (fresher) presence avatar once it lands.
    var headerAvatarURL: URL? {
        if conversation?.isGroup == true { return conversation?.avatarURL }
        if let a = presence?.avatarUrl, let u = URL(string: a) { return u }
        return conversation?.avatarURL
    }

    var headerIsGroup: Bool { conversation?.isGroup ?? false }

    /// Self-chat — drives the header's bookmark glyph + the "no profile on
    /// tap" guard.
    var headerIsSavedMessages: Bool { conversation?.isSavedMessages ?? false }

    /// Subtitle resolution mirrors the RN header exactly:
    /// group → member count; typing → "печатает…"; online → "в сети";
    /// presence loaded → last-seen; still loading → "загрузка…"; else "".
    var headerSubtitle: String {
        if let c = conversation, c.isSavedMessages { return t("chatDetail.savedNotesSub", "Заметки только для вас") }
        if let c = conversation, c.isGroup {
            let n = c.participants.count
            return n > 0 ? "\(n) \(pluralRu(n, "участник", "участника", "участников"))" : t("chatDetail.groupFallback", "Группа")
        }
        if let p = presence {
            if p.isTyping { return "\(p.displayName ?? "") \(t("chatDetail.typing", "печатает…"))" }
            if p.isOnline { return t("publicProfile.online", "в сети") }
            return t("chat.recentlySeen", "был(а) недавно")
        }
        if !presenceFetched { return t("chatDetail.loadingStatus", "загрузка…") }
        if let u = conversation?.otherUser?.username, !u.isEmpty { return "@\(u)" }
        return ""
    }

    /// True only when the live "печатает…" state is active — lets the view
    /// tint the subtitle and/or show the typing dots row.
    var isTyping: Bool { presence?.isTyping == true && conversation?.isGroup != true }

    var headerIsOnline: Bool { presence?.isOnline == true && conversation?.isGroup != true }

    func replyPreview(for msg: Message) -> Message? {
        guard let id = msg.replyTo else { return nil }
        return messages.first { $0.id == id }
    }

    func isMine(_ msg: Message) -> Bool {
        guard let sid = msg.sender?.id else { return false }
        return sid == meId
    }

    // MARK: - Pinned messages

    /// Newest-first pin list (multi-pin), falling back to the legacy single
    /// `pinnedMessage` pointer when the array isn't populated — mirrors RN.
    var pins: [Message] {
        if let c = conversation, !c.pinnedMessages.isEmpty { return c.pinnedMessages }
        if let single = conversation?.pinnedMessage { return [single] }
        return []
    }

    /// The pin the banner currently shows (clamped into range).
    var currentPin: Message? {
        let p = pins
        guard !p.isEmpty else { return nil }
        return p[min(pinCycleIdx, p.count - 1)]
    }

    func isMessagePinned(_ msg: Message) -> Bool {
        pins.contains { $0.id == msg.id }
    }

    /// Tap the pinned banner: scroll to the current pin, then advance the
    /// cycle to the next-older pin (matching RN's banner behaviour).
    func tapPinnedBanner() {
        guard let cur = currentPin else { return }
        requestScroll(to: cur.id)
        let total = pins.count
        if total > 1 { pinCycleIdx = (min(pinCycleIdx, total - 1) + 1) % total }
    }

    /// Pin a message (optimistic: prepend to the local list so the banner
    /// updates instantly), then round-trip. Reloads the conversation on
    /// failure to restore server truth.
    func pin(_ msg: Message) {
        guard msg.id > 0 else { return }
        if conversation != nil, !isMessagePinned(msg) {
            conversation?.pinnedMessages.insert(msg, at: 0)
            conversation?.pinnedMessage = msg
            pinCycleIdx = 0
        }
        Task {
            do { _ = try await ChatAPI.pinChatMessage(conversationId, messageId: msg.id) }
            catch { await loadConversation() }
        }
    }

    /// Unpin a single message, leaving the rest of the pin list intact.
    func unpin(_ msg: Message) {
        guard msg.id > 0 else { return }
        if conversation != nil {
            conversation?.pinnedMessages.removeAll { $0.id == msg.id }
            if conversation?.pinnedMessage?.id == msg.id {
                conversation?.pinnedMessage = conversation?.pinnedMessages.first
            }
            pinCycleIdx = 0
        }
        Task {
            do { _ = try await ChatAPI.unpinChatMessage(conversationId, messageId: msg.id) }
            catch { await loadConversation() }
        }
    }

    // MARK: - Scroll target / highlight

    /// Ask the list to scroll to + flash a server message id. The view
    /// observes `scrollTarget`, performs the scroll, then calls
    /// `consumedScrollTarget()`.
    func requestScroll(to messageId: Int) {
        highlightedId = messageId
        scrollTarget = messageId
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            if highlightedId == messageId { highlightedId = nil }
        }
    }

    func consumedScrollTarget() { scrollTarget = nil }

    /// The SwiftUI row id (`stableKey`) for a server message id, so the view
    /// can scroll to it even when the row is keyed by an optimistic
    /// clientId rather than `srv-<id>`. Falls back to the `srv-` form.
    func rowKey(forMessageId id: Int) -> String {
        messages.first { $0.id == id }?.stableKey ?? "srv-\(id)"
    }

    // MARK: - In-chat search

    private static let urlRegex = try? NSRegularExpression(
        pattern: "(https?://|www\\.)\\S+", options: [.caseInsensitive])

    private func isMedia(_ m: Message) -> Bool {
        m.displayImageURLString != nil || m.attachmentUrl != nil
            || m.circleVideoUrl != nil || m.voiceUrl != nil
    }

    private func hasLink(_ m: Message) -> Bool {
        guard let re = Self.urlRegex else { return false }
        let r = NSRange(m.text.startIndex..., in: m.text)
        return re.firstMatch(in: m.text, range: r) != nil
    }

    /// Newest-first match ids for the current query + scope (chat reads
    /// bottom-up). Mirrors `ChatSearchBar`'s filter logic.
    var searchMatches: [Int] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hits = messages.filter { m in
            if m.isSystem == true || m.isDeleted == true { return false }
            switch searchScope {
            case .all:   break
            case .mine:  if !isMine(m) { return false }
            case .media: if !isMedia(m) { return false }
            case .links: if !hasLink(m) { return false }
            }
            if q.isEmpty { return searchScope == .media || searchScope == .links }
            return m.text.lowercased().contains(q)
        }
        return hits
            .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
            .map(\.id)
    }

    /// Step the search cursor and scroll to the match.
    func stepSearch(_ dir: Int) {
        let m = searchMatches
        guard !m.isEmpty else { return }
        let total = m.count
        searchIdx = ((searchIdx + dir) % total + total) % total
        requestScroll(to: m[searchIdx])
    }

    func closeSearch() {
        searchOpen = false
        searchQuery = ""
        searchScope = .all
        searchIdx = 0
    }
}

// MARK: - Day grouping

extension ConversationViewModel {
    /// Visible (non-deleted) messages grouped into day sections, oldest
    /// first within and across sections.
    struct DaySection: Identifiable {
        let id: String
        let label: String
        let messages: [Message]
    }

    /// Rebuilt only when `messages` or `visibleWindow` change (via their
    /// didSet), then cached in the published `daySections`. Keeping it out of
    /// view-body evaluation means a reaction bounce / typing / presence tick
    /// no longer re-buckets the whole thread (two full layout passes per tap).
    private func computeDaySections() -> [DaySection] {
        // Only the most recent `visibleWindow` rows render; scrolling to
        // the top reveals the previous page (see `revealOlderPage`).
        let all = messages.filter { $0.isDeleted != true }
        // While jumped away, render the WHOLE in-hand window so an appended
        // row can never trim the jump target off the top via suffix().
        var visible = (jumpedAway || all.count <= visibleWindow) ? all : Array(all.suffix(visibleWindow))
        // Never let the window boundary slice an album: if the first visible row
        // is a mid-album member (shares its media_group_id with the row just
        // above the cut), extend backward to the album's earliest member. Without
        // this the suffix drops an album's leading photos on re-enter, so the
        // mosaic loses members and un-groups into stray single bubbles.
        if !jumpedAway, all.count > visible.count,
           let g = visible.first?.mediaGroupId, !g.isEmpty {
            var start = all.count - visible.count
            while start > 0, all[start - 1].mediaGroupId == g { start -= 1 }
            if start < all.count - visible.count { visible = Array(all[start...]) }
        }
        let cal = Calendar.current
        var sections: [DaySection] = []
        var bucket: [Message] = []
        var currentDay: DateComponents?

        func flush() {
            guard let day = currentDay, let first = bucket.first else { return }
            let key = "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
            sections.append(DaySection(id: key, label: dayLabel(first.createdAt), messages: bucket))
            bucket = []
        }

        for m in visible {
            let day = cal.dateComponents([.year, .month, .day], from: m.createdAt ?? Date())
            if day != currentDay {
                flush()
                currentDay = day
            }
            bucket.append(m)
        }
        flush()
        return sections
    }

    /// Shared formatter — building a DateFormatter is ~1ms; the old code made
    /// a fresh one per day-section on every message mutation, which janked the
    /// optimistic insert and the scroll. One reused instance fixes that.
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM"
        return f
    }()

    func dayLabel(_ date: Date?) -> String {
        guard let date else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return t("chatDetail.today", "Сегодня") }
        if cal.isDateInYesterday(date) { return t("chatDetail.yesterday", "Вчера") }
        return Self.dayFormatter.string(from: date)
    }
}

// MARK: - Safe indexing

extension Array {
    /// Bounds-checked subscript — returns nil instead of trapping, so the
    /// window-anchor lookup never crashes during a mid-flight refetch.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Continuous locator (live-location heartbeat source)

/// Continuous CoreLocation wrapper feeding the live-location heartbeat.
/// Unlike `OneShotLocator` (picker's initial fix) this keeps updating while
/// a share is active, and stops the moment the share ends so we never hold
/// the GPS on. `coordinate` is read on the main actor from the VM loop.
final class LiveLocator: NSObject, CLLocationManagerDelegate {
    private(set) var coordinate: CLLocationCoordinate2D?
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 10
    }

    func start() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        manager.startUpdatingLocation()
    }

    func stop() { manager.stopUpdatingLocation() }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        coordinate = locations.last?.coordinate
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        if s == .authorizedWhenInUse || s == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }
}
