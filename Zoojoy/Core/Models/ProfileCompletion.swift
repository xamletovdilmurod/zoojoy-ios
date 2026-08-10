import Foundation

/// One of the five things a profile is judged on, as `/users/me/` reports it.
/// `key` is the server's stable identifier (`full_name`, `avatar`, `city`,
/// `phone`, `bio`); `label` is the Russian noun that ships with it.
struct ProfileCompletionItem: Decodable, Identifiable, Equatable {
    var key: String = ""
    var label: String = ""
    var done: Bool = false

    var id: String { key }

    /// The item's name in the app's language. The server always sends the
    /// Russian noun, so UZ has to come from the app dictionary, keyed off the
    /// stable `key`; an unknown key falls back to whatever the server sent.
    var localizedLabel: String {
        switch key {
        case "full_name": return t("profileCompletion.fullName", "Имя")
        case "avatar":    return t("profileCompletion.avatar", "Фото")
        case "city":      return t("profileCompletion.city", "Город")
        case "phone":     return t("profileCompletion.phone", "Телефон")
        case "bio":       return t("profileCompletion.bio", "О себе")
        default:          return label
        }
    }

    /// Glyph for the missing-item chips, so the list reads at a glance.
    var symbol: String {
        switch key {
        case "full_name": return "person.text.rectangle.fill"
        case "avatar":    return "camera.fill"
        case "city":      return "mappin.and.ellipse"
        case "phone":     return "phone.fill"
        case "bio":       return "text.alignleft"
        default:          return "circle.dashed"
        }
    }

    private enum CodingKeys: String, CodingKey { case key, label, done }

    init(key: String, label: String = "", done: Bool = false) {
        self.key = key
        self.label = label
        self.done = done
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = ((try? c.decodeIfPresent(String.self, forKey: .key)) ?? nil) ?? ""
        label = ((try? c.decodeIfPresent(String.self, forKey: .label)) ?? nil) ?? ""
        done = ((try? c.decodeIfPresent(Bool.self, forKey: .done)) ?? nil) ?? false
    }
}

/// How much of the profile is filled in, exactly as `/users/me/` computes it
/// (`accounts/profile_completion.py` is the single source of truth — the
/// client never re-derives the percentage). Five items, twenty points each,
/// so `percent` is only ever 0/20/40/60/80/100.
///
/// Every field defaults, and decoding swallows a wrong type per key, so a
/// server that predates the payload — or one that grows a new key — can
/// never fail the surrounding `/users/me/` decode.
struct ProfileCompletion: Decodable, Equatable {
    var percent: Int = 0
    var doneCount: Int = 0
    var total: Int = 5
    var isComplete: Bool = false
    var items: [ProfileCompletionItem] = []
    var missing: [String] = []
    var missingLabels: [String] = []

    /// 0…1 for the progress ring.
    var fraction: Double { min(1, max(0, Double(percent) / 100)) }

    /// The still-empty items in the backend's fixed order. Prefers `items`
    /// (it carries the labels); falls back to the parallel `missing` /
    /// `missing_labels` arrays if a payload ships only those.
    var missingItems: [ProfileCompletionItem] {
        let pending = items.filter { !$0.done }
        if !pending.isEmpty { return pending }
        return missing.enumerated().map { index, key in
            ProfileCompletionItem(key: key,
                                  label: index < missingLabels.count ? missingLabels[index] : "")
        }
    }

    private enum CodingKeys: String, CodingKey {
        // The decoder runs .convertFromSnakeCase, so done_count arrives as
        // doneCount, missing_labels as missingLabels, and so on.
        case percent, doneCount, total, isComplete, items, missing, missingLabels
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        percent = ((try? c.decodeIfPresent(Int.self, forKey: .percent)) ?? nil) ?? 0
        doneCount = ((try? c.decodeIfPresent(Int.self, forKey: .doneCount)) ?? nil) ?? 0
        total = ((try? c.decodeIfPresent(Int.self, forKey: .total)) ?? nil) ?? 5
        items = ((try? c.decodeIfPresent([ProfileCompletionItem].self, forKey: .items)) ?? nil) ?? []
        missing = ((try? c.decodeIfPresent([String].self, forKey: .missing)) ?? nil) ?? []
        missingLabels = ((try? c.decodeIfPresent([String].self, forKey: .missingLabels)) ?? nil) ?? []
        // Trust the server's flag when it sends one; otherwise derive it, so a
        // payload missing `is_complete` can't read as "0% forever".
        isComplete = ((try? c.decodeIfPresent(Bool.self, forKey: .isComplete)) ?? nil)
            ?? (percent >= 100)
    }
}
