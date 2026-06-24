import Foundation

/// Tiny on-disk cache of raw API responses — the Swift counterpart to the
/// RN app's React-Query AsyncStorage persister. The cache-then-fresh
/// pattern: a screen reads the cached bytes synchronously on appear (so it
/// renders instantly, no spinner), then fetches fresh in the background and
/// overwrites. Stores raw JSON `Data` (our models are decode-only), so any
/// screen can decode it with `APIClient.decodeList` / `decodeObject`.
final class ResponseCache: @unchecked Sendable {
    static let shared = ResponseCache()

    private let dir: URL
    /// Entries older than this are swept on launch; reads still return
    /// slightly-stale data (we refresh right after) but never ancient data.
    private let maxAge: TimeInterval = 24 * 60 * 60
    private let io = DispatchQueue(label: "uz.zoojoy.responsecache", qos: .utility)

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("zoojoy-api-cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        sweep()
    }

    private func fileURL(for key: String) -> URL {
        let safe = Data(key.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
        return dir.appendingPathComponent(safe)
    }

    /// Cached bytes for a key, or nil if absent / older than maxAge.
    func data(for key: String) -> Data? {
        let url = fileURL(for: key)
        guard let mod = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              Date().timeIntervalSince(mod) < maxAge else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Persist raw response bytes for a key (off the main thread).
    func store(_ data: Data, for key: String) {
        let url = fileURL(for: key)
        io.async { try? data.write(to: url, options: .atomic) }
    }

    /// Convenience: cached decoded list for a key (array or DRF envelope).
    func list<T: Decodable>(for key: String) -> [T]? {
        guard let data = data(for: key) else { return nil }
        let items: [T] = APIClient.decodeList(data)
        return items.isEmpty ? nil : items
    }

    /// Convenience: cached decoded object for a key.
    func object<T: Decodable>(for key: String) -> T? {
        guard let data = data(for: key) else { return nil }
        return APIClient.decodeObject(data)
    }

    func clear() {
        io.async { [dir] in try? FileManager.default.removeItem(at: dir) }
    }

    /// Drop a single cached entry — e.g. a deleted chat's thread, so a re-open
    /// doesn't repaint the just-cleared messages from the cache-then-fresh cache.
    func remove(_ key: String) {
        let url = fileURL(for: key)
        io.async { try? FileManager.default.removeItem(at: url) }
    }

    private func sweep() {
        io.async { [dir, maxAge] in
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
            let cutoff = Date().addingTimeInterval(-maxAge)
            for url in urls {
                if let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   mod < cutoff {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }
}
