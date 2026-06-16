import SwiftUI

/// Nonisolated translation store: holds the loaded RU/UZ dictionaries and
/// the current language so the global `t(...)` can be called from ANY
/// context (view bodies, static lets, models). The language string is set
/// on the main actor (rarely — only when the user switches) and read
/// elsewhere; for a single read-mostly String this is benign.
private final class LocData: @unchecked Sendable {
    static let shared = LocData()
    private var tables: [String: [String: String]] = [:]
    var lang: String

    private init() {
        lang = UserDefaults.standard.string(forKey: "pref.lang") ?? "ru"
        load("ru")
        load("uz")
    }

    private func load(_ code: String) {
        guard let url = Bundle.main.url(forResource: code, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        var table: [String: String] = [:]
        for (k, v) in obj where v is String { table[k] = v as? String }
        tables[code] = table
    }

    func string(_ key: String) -> String? {
        tables[lang]?[key] ?? tables["ru"]?[key]
    }
}

/// Global translation accessor used throughout the UI: `t("settings.title")`.
/// Returns the current-language (RU/UZ) string, else `fallback`, else the
/// key. Nonisolated so it works in static initializers / models too.
/// Reactivity comes from the root `.id(LocStore.lang)` rebuild on switch.
func t(_ key: String, _ fallback: String? = nil) -> String {
    LocData.shared.string(key) ?? fallback ?? key
}

/// Observable language selection for SwiftUI. The picker binds to `lang`;
/// `ZoojoyApp` keys its root on it so a switch rebuilds the tree and every
/// `t(...)` re-resolves.
@MainActor
final class LocStore: ObservableObject {
    static let shared = LocStore()

    @Published var lang: String {
        didSet {
            guard lang != oldValue else { return }
            LocData.shared.lang = lang
            UserDefaults.standard.set(lang, forKey: "pref.lang")
        }
    }

    private init() { lang = LocData.shared.lang }
}
