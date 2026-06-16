import SwiftUI
import PhotosUI

/// Russian plural picker — pass [one, few, many].
/// pluralRu(2, "человек", "человека", "человек").
func pluralRu(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    let mod10 = n % 10, mod100 = n % 100
    if mod10 == 1 && mod100 != 11 { return one }
    if (2...4).contains(mod10) && !(12...14).contains(mod100) { return few }
    return many
}

func rubFormat(_ value: Double) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.groupingSeparator = " "
    f.maximumFractionDigits = 0
    return f.string(from: NSNumber(value: value)) ?? "\(Int(value))"
}

extension Date {
    var ruShort: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM yyyy"
        return f.string(from: self)
    }
    var ruDate: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateStyle = .medium
        return f.string(from: self)
    }
    var ruDateTime: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM, HH:mm"
        return f.string(from: self)
    }
    /// "5 мин назад" / "3 ч назад" / "2 дн назад".
    var ruAgo: String {
        let m = max(1, Int(Date().timeIntervalSince(self) / 60))
        if m < 60 { return "\(m) мин назад" }
        let h = m / 60
        if h < 24 { return "\(h) ч назад" }
        return "\(h / 24) дн назад"
    }
}

/// Pet placeholder square used whenever an image is missing.
struct PetThumbPlaceholder: View {
    var species: Species? = nil
    var body: some View {
        ZStack {
            Color(.secondarySystemBackground)
            Image(systemName: species == .dog ? "dog.fill" : "cat.fill")
                .foregroundStyle(.secondary)
        }
    }
}

/// AsyncImage with the standard pet placeholder.
///
/// `.scaledToFill()` lets the loaded image overflow the frame a call
/// site assigns in whichever axis it doesn't pin; the trailing
/// `.clipped()` keeps those overflow pixels from bleeding past the
/// frame (and pushing siblings), so a portrait photo dropped into a
/// fixed-height hero or a square thumb can never render oversized.
struct PetAsyncImage: View {
    let url: URL?
    var species: Species? = nil
    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            PetThumbPlaceholder(species: species)
        }
        .clipped()
    }
}

/// Inline error + retry block matching the AnimalsListView pattern.
struct LoadFailureView: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label(t("chat.failedLoad", "Не удалось загрузить"), systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button(t("common.retry", "Повторить"), action: retry)
        }
    }
}

/// Loads JPEG/PNG `Data` from `PhotosPickerItem`s for multipart upload.
@MainActor
enum PhotoLoader {
    static func load(_ items: [PhotosPickerItem], limit: Int = 5) async -> [AnimalsAPI.UploadImage] {
        var out: [AnimalsAPI.UploadImage] = []
        for item in items.prefix(limit) {
            if let data = try? await item.loadTransferable(type: Data.self) {
                let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
                out.append(.init(
                    data: data,
                    filename: isPNG ? "photo.png" : "photo.jpg",
                    mime: isPNG ? "image/png" : "image/jpeg"
                ))
            }
        }
        return out
    }
}
