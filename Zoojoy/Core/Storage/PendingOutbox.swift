import Foundation

/// One not-yet-confirmed outgoing message, persisted so it survives leaving
/// the chat or killing the app — then restored + retried on re-open. Media
/// rides its local file path; text needs nothing extra.
struct PendingMessage: Codable {
    var clientId: String
    var conversationId: Int
    var kind: String            // text | image | video | voice | circle | file
    var text: String?
    var replyTo: Int?
    var localPath: String?      // file:// path for media kinds
    var filename: String?
    var mime: String?
    var duration: Int?
    /// Shared across the N items of one Telegram-style photo/video album so
    /// the group survives an outbox replay/retry.
    var mediaGroupId: String?
    var createdAt: Date
    var failed: Bool = false
}

/// Disk-backed outbox of pending sends, keyed by conversation. This is the
/// local-first piece that stops a "sending" bubble from vanishing when you
/// re-enter the chat (a new view model) or relaunch the app: the message is
/// written here BEFORE the upload, restored on open, and only removed once
/// the server confirms it.
@MainActor
final class PendingOutbox {
    static let shared = PendingOutbox()

    private let dir: URL
    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("zoojoy-outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func url(_ convo: Int) -> URL { dir.appendingPathComponent("\(convo).json") }

    func load(_ convo: Int) -> [PendingMessage] {
        guard let d = try? Data(contentsOf: url(convo)) else { return [] }
        return (try? JSONDecoder().decode([PendingMessage].self, from: d)) ?? []
    }

    private func save(_ convo: Int, _ list: [PendingMessage]) {
        if list.isEmpty { try? FileManager.default.removeItem(at: url(convo)); return }
        guard let d = try? JSONEncoder().encode(list) else { return }
        try? d.write(to: url(convo), options: .atomic)
    }

    func add(_ p: PendingMessage) {
        var list = load(p.conversationId).filter { $0.clientId != p.clientId }
        list.append(p)
        save(p.conversationId, list)
    }

    func remove(clientId: String, conversationId: Int) {
        let list = load(conversationId).filter { $0.clientId != clientId }
        save(conversationId, list)
    }

    func markFailed(clientId: String, conversationId: Int) {
        var list = load(conversationId)
        guard let i = list.firstIndex(where: { $0.clientId == clientId }) else { return }
        list[i].failed = true
        save(conversationId, list)
    }
}
