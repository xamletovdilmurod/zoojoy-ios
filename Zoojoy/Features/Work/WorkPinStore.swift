import Foundation

/// Pinned tasks — a tiny "always in front of me" shelf. Stores up to 5 task ids
/// (newest first) in UserDefaults; the hub resolves them against loaded tasks.
@MainActor
final class WorkPinStore: ObservableObject {
    static let shared = WorkPinStore()

    @Published private(set) var ids: [Int] = []
    private let key = "work.pinned.ids"
    private let cap = 5

    init() { ids = (UserDefaults.standard.array(forKey: key) as? [Int]) ?? [] }

    func isPinned(_ id: Int) -> Bool { ids.contains(id) }

    func toggle(_ id: Int) {
        if let i = ids.firstIndex(of: id) {
            ids.remove(at: i)
        } else {
            ids.insert(id, at: 0)
            if ids.count > cap { ids = Array(ids.prefix(cap)) }
        }
        UserDefaults.standard.set(ids, forKey: key)
    }
}
