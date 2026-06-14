import SwiftUI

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
    @Published var messages: [Message] = []
    @Published var conversation: Conversation?
    @Published var presence: Presence?
    @Published var loading = false
    @Published var error: String?
    @Published var draft: String = ""
    @Published var replyTarget: Message?
    @Published var editTarget: Message?

    let conversationId: Int
    /// The signed-in user's id, used to right-align my own bubbles and to
    /// seed optimistic senders.
    var meId: Int?
    var meUser: ChatUser?

    private var socket: ChatSocket?
    private var pollTask: Task<Void, Never>?
    private var presenceTask: Task<Void, Never>?
    private var socketTask: Task<Void, Never>?
    private var optimisticCounter = 0
    /// real server id → clientId, so a polled refetch can re-attach the
    /// stable key to a row we first saw as an optimistic send.
    private var clientIdByServerId: [Int: String] = [:]
    private var lastTypingSent = Date.distantPast

    /// Per-thread cache keys (discriminated by conversation id) for the
    /// cache-then-fresh paint.
    private var messagesCacheKey: String { "chat.messages.\(conversationId)" }
    private var conversationCacheKey: String { "chat.conversation.\(conversationId)" }

    init(conversationId: Int) {
        self.conversationId = conversationId
    }

    // MARK: - Lifecycle

    func start(meId: Int?, meUser: ChatUser?) {
        self.meId = meId
        self.meUser = meUser
        // Cache-then-fresh: paint the cached thread + header synchronously
        // so a cold open shows real bubbles (no skeleton) when we've opened
        // this chat before. The network fetch right after overwrites them.
        if conversation == nil,
           let cached: Conversation = ResponseCache.shared.object(for: conversationCacheKey) {
            conversation = cached
        }
        if messages.isEmpty,
           let cached: [Message] = ResponseCache.shared.list(for: messagesCacheKey) {
            merge(serverMessages: cached)
        }
        Task {
            await loadConversation()
            await loadMessages()
            startSocket()
            startPolling()
            startPresencePolling()
        }
    }

    func stop() {
        pollTask?.cancel(); pollTask = nil
        presenceTask?.cancel(); presenceTask = nil
        socketTask?.cancel(); socketTask = nil
        socket?.disconnect(); socket = nil
    }

    // MARK: - Loading

    func loadConversation() async {
        if let fresh = try? await ChatAPI.fetchConversation(conversationId, cacheKey: conversationCacheKey) {
            conversation = fresh
        }
    }

    func loadMessages() async {
        if messages.isEmpty { loading = true }
        error = nil
        do {
            let fresh = try await ChatAPI.getMessages(conversationId, cacheKey: messagesCacheKey)
            merge(serverMessages: fresh)
        } catch {
            if messages.isEmpty {
                self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
        loading = false
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                // 800ms belt-and-suspenders poll behind the socket.
                try? await Task.sleep(nanoseconds: 800_000_000)
                if Task.isCancelled { break }
                await self?.loadMessages()
            }
        }
    }

    private func startPresencePolling() {
        guard conversation?.isGroup != true else { return }
        presenceTask?.cancel()
        presenceTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                self.presence = try? await ChatAPI.getPresence(self.conversationId)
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
                case let .deleted(id):    self.messages.removeAll { $0.id == id }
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
            preserveLocalMedia(&incoming, from: messages[i])
            incoming.sendState = .sent
            messages[i] = incoming
            clientIdByServerId[incoming.id] = cid
            return
        }
        insertSorted(incoming)
    }

    private func applyPatch(_ patch: ChatSocket.MessagePatch) {
        guard let i = messages.firstIndex(where: { $0.id == patch.id }) else { return }
        var m = messages[i]
        if let v = patch.text { m.text = v }
        if let v = patch.reactions { m.reactions = v }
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
                preserveLocalMedia(&srv, from: existing)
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

        result.sort { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
        // De-dupe by stable key (clientId/srv-id) as a final guard.
        var seenKeys = Set<String>()
        messages = result.filter { seenKeys.insert($0.stableKey).inserted }
    }

    private func preserveLocalMedia(_ target: inout Message, from existing: Message) {
        if target.localMediaURL == nil { target.localMediaURL = existing.localMediaURL }
    }

    private func insertSorted(_ msg: Message) {
        messages.append(msg)
        messages.sort { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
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
        replyTarget = nil

        let cid = mintClientId()
        var opt = optimisticBase(clientId: cid)
        opt.text = text
        opt.replyTo = reply
        insertSorted(opt)

        Task {
            do {
                let real = try await ChatAPI.sendMessage(conversationId, text: text, replyTo: reply)
                confirm(clientId: cid, with: real)
            } catch {
                markFailed(clientId: cid)
            }
        }
    }

    func sendImage(data: Data, localURL: URL?, mime: String, filename: String) {
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        var opt = optimisticBase(clientId: cid)
        opt.localMediaURL = localURL
        opt.imageUploadUrl = localURL?.absoluteString
        opt.replyTo = reply
        insertSorted(opt)
        Task {
            do {
                let real = try await ChatAPI.sendImage(conversationId, imageData: data,
                                                        filename: filename, mime: mime, replyTo: reply)
                confirm(clientId: cid, with: real)
            } catch { markFailed(clientId: cid) }
        }
    }

    func sendVoice(data: Data, localURL: URL?, duration: Int) {
        let reply = replyTarget?.id
        replyTarget = nil
        let cid = mintClientId()
        var opt = optimisticBase(clientId: cid)
        opt.voiceUrl = localURL?.absoluteString
        opt.voiceDuration = duration
        opt.localMediaURL = localURL
        opt.replyTo = reply
        insertSorted(opt)
        Task {
            do {
                let real = try await ChatAPI.sendVoice(conversationId, audioData: data, duration: duration, replyTo: reply)
                confirm(clientId: cid, with: real)
            } catch { markFailed(clientId: cid) }
        }
    }

    private func confirm(clientId: String, with real: Message) {
        guard let i = messages.firstIndex(where: { $0.clientId == clientId }) else {
            insertSorted(real)
            return
        }
        var real = real
        real.clientId = clientId
        preserveLocalMedia(&real, from: messages[i])
        real.sendState = .sent
        messages[i] = real
        clientIdByServerId[real.id] = clientId
    }

    private func markFailed(clientId: String) {
        guard let i = messages.firstIndex(where: { $0.clientId == clientId }) else { return }
        messages[i].sendState = .failed
    }

    func retry(_ msg: Message) {
        guard msg.sendState == .failed, let cid = msg.clientId else { return }
        messages.removeAll { $0.clientId == cid }
        if msg.displayImageURLString == nil && msg.voiceUrl == nil {
            draft = msg.text
            replyTarget = msg.replyTo.flatMap { id in messages.first { $0.id == id } }
            sendText()
        }
    }

    // MARK: - Reactions

    func toggleReaction(_ msg: Message, emoji: String) {
        guard msg.id > 0 else { return }
        // Optimistic toggle.
        if let i = messages.firstIndex(where: { $0.id == msg.id }) {
            var rs = messages[i].reactions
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
        }
        Task {
            if let result = try? await ChatAPI.reactToMessage(msg.id, emoji: emoji),
               let i = messages.firstIndex(where: { $0.id == result.messageId }) {
                messages[i].reactions = result.reactions
            }
        }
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
        guard msg.id > 0 else { messages.removeAll { $0.clientId == msg.clientId }; return }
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
        guard !requestBusy else { return }
        requestBusy = true
        Task {
            defer { requestBusy = false }
            do {
                try await ChatAPI.acceptRequest(conversationId)
                await loadConversation()
                await loadMessages()
            } catch { /* the banner stays; user can retry */ }
        }
    }

    /// Declines the request. On success the conversation is gone for me;
    /// the caller pops the screen.
    func declineRequest() async -> Bool {
        guard !requestBusy else { return false }
        requestBusy = true
        defer { requestBusy = false }
        do {
            try await ChatAPI.declineRequest(conversationId)
            return true
        } catch { return false }
    }

    // MARK: - Typing

    func noteTyping() {
        let now = Date()
        guard now.timeIntervalSince(lastTypingSent) > 1.5 else { return }
        lastTypingSent = now
        Task { await ChatAPI.postTyping(conversationId) }
    }

    // MARK: - Header helpers

    var headerTitle: String {
        if let p = presence, let n = p.displayName, !n.isEmpty { return n }
        return conversation?.displayTitle ?? "Чат"
    }

    var headerSubtitle: String? {
        guard let p = presence, conversation?.isGroup != true else {
            if let c = conversation, c.isGroup {
                return "\(c.participants.count) участник(ов)"
            }
            return nil
        }
        if p.isTyping { return "\(p.displayName ?? "") печатает" }
        if p.isOnline { return "в сети" }
        return "был(а) недавно"
    }

    func replyPreview(for msg: Message) -> Message? {
        guard let id = msg.replyTo else { return nil }
        return messages.first { $0.id == id }
    }

    func isMine(_ msg: Message) -> Bool {
        guard let sid = msg.sender?.id else { return false }
        return sid == meId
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

    var daySections: [DaySection] {
        let visible = messages.filter { $0.isDeleted != true }
        let cal = Calendar.current
        var sections: [DaySection] = []
        var bucket: [Message] = []
        var currentDay: DateComponents?

        func flush() {
            guard let day = currentDay, let first = bucket.first else { return }
            let key = "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
            sections.append(DaySection(id: key, label: Self.dayLabel(first.createdAt), messages: bucket))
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

    static func dayLabel(_ date: Date?) -> String {
        guard let date else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Сегодня" }
        if cal.isDateInYesterday(date) { return "Вчера" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM"
        return f.string(from: date)
    }
}
