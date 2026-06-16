import SwiftUI

/// App localization (RU + UZ). Loads the bundled `ru.json` / `uz.json`
/// flat dot-key dictionaries (ported from the React Native app's locales)
/// and resolves a key for the current language, falling back to Russian
/// then the key itself.
///
/// Reactivity: `ZoojoyApp` keys its root content on `LocStore.lang`, so a
/// language switch rebuilds the view tree and every `t(...)` re-evaluates —
/// no per-view wiring needed.
@MainActor
final class LocStore: ObservableObject {
    static let shared = LocStore()

    @Published var lang: String {
        didSet {
            guard lang != oldValue else { return }
            UserDefaults.standard.set(lang, forKey: "pref.lang")
        }
    }

    private var tables: [String: [String: String]] = [:]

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
/// Returns the current-language string, else the optional `fallback`, else
/// the key. Cheap (dictionary lookup); reactivity comes from the root
/// `.id(LocStore.lang)` rebuild on language change.
@MainActor
func t(_ key: String, _ fallback: String? = nil) -> String {
    LocStore.shared.string(key) ?? fallback ?? key
}
