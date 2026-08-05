import Foundation

/// One not-yet-confirmed outgoing message, persisted so it survives leaving
/// the chat or killing the app — then restored + retried on re-open. Media
/// rides its local file path; text needs nothing extra.
struct PendingMessage: Codable, Sendable {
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
    /// This part's 0-based position in that album. The server can't supply it
    /// (one request per file leaves every part at 0), so the pick order only
    /// survives leaving the chat / killing the app if it is written down here.
    var mediaGroupIndex: Int?
    var createdAt: Date
    var failed: Bool = false
    /// True while `localPath` does not yet point at the finished upload bytes:
    /// the row was written the instant the bubble appeared, before the photo
    /// was fetched out of the library / the clip was transcoded. A replay must
    /// re-derive the file (from `localPath` if it is still readable, else from
    /// `assetLocalId`) before uploading. Cleared once the prepared file exists.
    ///
    /// OPTIONAL on purpose — the synthesized decoder throws on a missing key
    /// even for a property with a default, and `load` swallows that error and
    /// returns [], which would wipe an outbox written by an older build.
    var needsPrepare: Bool?
    /// `PHAsset.localIdentifier` of the picked photo/video, so a replay can
    /// re-export the original bytes when the raw library path is gone (those
    /// URLs are only valid for the session that vended them).
    var assetLocalId: String?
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

    /// Insert a row, or REPLACE an existing one for the same clientId IN PLACE.
    /// In-place matters for albums: a member gets rewritten mid-flight (the
    /// prepared file replaces the raw one), and a remove+append would push it
    /// behind siblings that were picked after it, so a restore would repaint
    /// the mosaic out of pick order.
    func add(_ p: PendingMessage) {
        var list = load(p.conversationId)
        if let i = list.firstIndex(where: { $0.clientId == p.clientId }) {
            list[i] = p
        } else {
            list.append(p)
        }
        save(p.conversationId, list)
    }

    /// Every pending row across every conversation, oldest first. The upload
    /// queue needs this on launch: a background transfer that finished while
    /// the app was dead reports only a clientId, and the conversation it
    /// belongs to has to be looked up rather than assumed.
    func allPending() -> [PendingMessage] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .flatMap { url -> [PendingMessage] in
                guard let data = try? Data(contentsOf: url) else { return [] }
                return (try? JSONDecoder().decode([PendingMessage].self, from: data)) ?? []
            }
            .sorted { $0.createdAt < $1.createdAt }
    }

    /// The row for one clientId, whichever conversation it lives in.
    func find(clientId: String) -> PendingMessage? {
        allPending().first { $0.clientId == clientId }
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

    /// Drop rows there is no longer any point keeping: a send the server
    /// rejected that the user never retried in a week. A failed row is kept
    /// (that's what makes the red bubble survive a relaunch instead of the
    /// message vanishing), so without this they would accumulate forever.
    /// Still-pending rows are never touched — those resend on the next open.
    func pruneStale(_ convo: Int, maxAge: TimeInterval = 7 * 24 * 3600) {
        let list = load(convo)
        let cutoff = Date().addingTimeInterval(-maxAge)
        let kept = list.filter { !($0.failed && $0.createdAt < cutoff) }
        if kept.count != list.count { save(convo, kept) }
    }
}
