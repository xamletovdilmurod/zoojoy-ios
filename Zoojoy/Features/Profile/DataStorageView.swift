import SwiftUI

/// Data & storage settings — auto-download matrix (Wi-Fi / cellular per
/// media kind) plus a local image/URL cache clear. Mirrors RN
/// `app/profile/data.tsx` + `app/profile/storage.tsx`.
///
/// The auto-download preferences are device-local (RN keeps them in a
/// prefs store); persisted here as a JSON blob in `@AppStorage`. The
/// native cache figure reads `URLCache.shared` + the app's Caches
/// directory rather than RN's hand-rolled chat-media folder.
struct DataStorageView: View {
    @AppStorage("pref.autoDownload") private var autoDownloadRaw = AutoDownloadPrefs.default.encoded

    @State private var cacheBytes: Int64 = 0
    @State private var calculating = false
    @State private var showClearConfirm = false

    private var prefs: AutoDownloadPrefs {
        AutoDownloadPrefs(encoded: autoDownloadRaw)
    }

    @MainActor private var kinds: [(key: String, symbol: String, label: String, sub: String)] {
        [
            ("photos",  "photo",          t("attachment.photo", "Фото"),               t("data.kind.photos.sub", "JPEG, PNG, HEIC")),
            ("videos",  "film",           t("attachment.video", "Видео"),              t("data.kind.videos.sub", "MP4 в чатах")),
            ("voice",   "mic",            t("data.kind.voice", "Голосовые"),           t("data.kind.voice.sub", "Аудио-сообщения")),
            ("files",   "paperclip",      t("data.kind.files", "Файлы"),               t("data.kind.files.sub", "Документы и архивы")),
            ("circles", "video.circle",   t("chatDetail.circleTitle", "Кружки"),       t("data.kind.circles.sub", "Видео-кружки в чатах")),
        ]
    }

    var body: some View {
        Form {
            storageSection
            networkSection(network: "wifi", title: t("data.autoDownload.wifi.title", "Авто-загрузка в Wi-Fi"),
                           footer: t("data.autoDownload.wifi.footer", "Когда вы подключены к Wi-Fi, эти файлы будут скачиваться сами."))
            networkSection(network: "mobile", title: t("data.autoDownload.mobile.title", "Авто-загрузка в мобильной сети"),
                           footer: t("data.autoDownload.mobile.footer", "Скачивание через мобильный интернет может использовать ваш тарифный план."))
        }
        .navigationTitle(t("profileOwner.rowData", "Данные и память"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await recalcCache() }
        .confirmationDialog(t("data.clearCache.confirmTitle", "Очистить весь кэш?"), isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button(t("data.clearCache.confirmAll", "Очистить всё"), role: .destructive) { Task { await clearCache() } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(t("data.clearCache.freedPrefix", "Освободится") + " \(fmtBytes(cacheBytes)). " + t("data.clearCache.freedSuffix", "Все скачанные медиа удалятся — их можно скачать заново."))
        }
        .zjScreen()
    }

    @MainActor private var storageSection: some View {
        Section {
            HStack(spacing: 12) {
                ProfileIconChip(systemName: "chart.pie.fill", tint: .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("data.storage.usage", "Использование памяти"))
                    Text(calculating ? t("data.storage.calculating", "Подсчёт…") : t("data.storage.appCache", "Кэш приложения:") + " \(fmtBytes(cacheBytes))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            Button(role: .destructive) { showClearConfirm = true } label: {
                Text(t("data.clearCache.button", "Очистить весь кэш") + " · \(fmtBytes(cacheBytes))").frame(maxWidth: .infinity)
            }
            .disabled(cacheBytes == 0)
        } footer: {
            Text(t("data.storage.footer", "Удалённые медиа можно скачать заново — оригиналы хранятся на сервере. Это просто очистка локального кэша."))
        }
    }

    @MainActor private func networkSection(network: String, title: String, footer: String) -> some View {
        Section {
            ForEach(kinds, id: \.key) { kind in
                Toggle(isOn: binding(kind: kind.key, network: network)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(kind.label)
                        Text(kind.sub).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: { Text(title) } footer: { Text(footer) }
    }

    private func binding(kind: String, network: String) -> Binding<Bool> {
        Binding(
            get: { prefs.value(kind: kind, network: network) },
            set: { newValue in
                var p = prefs
                p.set(kind: kind, network: network, value: newValue)
                autoDownloadRaw = p.encoded
            }
        )
    }

    // MARK: Cache

    private func recalcCache() async {
        calculating = true
        let bytes = await Task.detached(priority: .utility) { () -> Int64 in
            var total = Int64(URLCache.shared.currentDiskUsage + URLCache.shared.currentMemoryUsage)
            if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
                total += directorySize(caches)
            }
            return total
        }.value
        cacheBytes = bytes
        calculating = false
    }

    private func clearCache() async {
        URLCache.shared.removeAllCachedResponses()
        if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let fm = FileManager.default
            if let items = try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil) {
                for item in items { try? fm.removeItem(at: item) }
            }
        }
        await recalcCache()
    }

    @MainActor private func fmtBytes(_ n: Int64) -> String {
        if n < 1024 { return "\(n) " + t("data.unit.bytes", "Б") }
        let kb = Double(n) / 1024
        if kb < 1024 { return String(format: "%.1f \(t("data.unit.kb", "КБ"))", kb) }
        let mb = kb / 1024
        if mb < 1024 { return String(format: "%.1f \(t("data.unit.mb", "МБ"))", mb) }
        return String(format: "%.2f \(t("data.unit.gb", "ГБ"))", mb / 1024)
    }
}

/// Recursively sum the byte size of a directory tree.
private func directorySize(_ url: URL) -> Int64 {
    let fm = FileManager.default
    guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
    var total: Int64 = 0
    for case let fileURL as URL in enumerator {
        if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            total += Int64(size)
        }
    }
    return total
}

/// The Wi-Fi / cellular auto-download matrix, JSON-serialised for
/// `@AppStorage`. Defaults match the RN prefs store: everything on for
/// Wi-Fi except circles; everything off for cellular.
struct AutoDownloadPrefs: Codable {
    var wifi: [String: Bool]
    var mobile: [String: Bool]

    static let kinds = ["photos", "videos", "voice", "files", "circles"]

    static let `default` = AutoDownloadPrefs(
        wifi: ["photos": true, "videos": true, "voice": true, "files": true, "circles": false],
        mobile: ["photos": false, "videos": false, "voice": false, "files": false, "circles": false]
    )

    func value(kind: String, network: String) -> Bool {
        (network == "wifi" ? wifi : mobile)[kind] ?? false
    }

    mutating func set(kind: String, network: String, value: Bool) {
        if network == "wifi" { wifi[kind] = value } else { mobile[kind] = value }
    }

    var encoded: String {
        guard let data = try? JSONEncoder().encode(self),
              let string = String(data: data, encoding: .utf8) else { return "" }
        return string
    }

    init(wifi: [String: Bool], mobile: [String: Bool]) {
        self.wifi = wifi; self.mobile = mobile
    }

    init(encoded: String) {
        if let data = encoded.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(AutoDownloadPrefs.self, from: data) {
            self = decoded
        } else {
            self = .default
        }
    }
}
