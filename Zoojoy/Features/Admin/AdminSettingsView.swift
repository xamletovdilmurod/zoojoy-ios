import SwiftUI

@MainActor
final class AdminSettingsViewModel: ObservableObject {
    @Published var draft = SiteSettings()
    @Published var loading = false
    @Published var saving = false
    @Published var error: String?
    @Published var savedToast = false
    private var loaded = false

    private let cacheKey = "admin.site.settings"

    func load() async {
        loading = true; error = nil
        if !loaded, let cached: SiteSettings = ResponseCache.shared.object(for: cacheKey) {
            draft = cached
            loaded = true
        }
        do {
            draft = try await AdminAPI.siteSettings(cacheKey: cacheKey)
            loaded = true
        } catch { if !loaded { self.error = zjErrorMessage(error) } }
        loading = false
    }

    var isReady: Bool { loaded }

    func save(_ patch: SiteSettingsPatch) async {
        saving = true; defer { saving = false }
        do {
            draft = try await AdminAPI.patchSiteSettings(patch)
            savedToast = true
        } catch { self.error = zjErrorMessage(error) }
    }

    func saveBanner() async {
        await save(SiteSettingsPatch(
            bannerEnabled: draft.bannerEnabled ?? false,
            bannerTextRu: draft.bannerTextRu ?? "",
            bannerTextEn: draft.bannerTextEn ?? "",
            bannerTextUz: draft.bannerTextUz ?? ""))
    }

    func saveAdoptionRules() async {
        let version = (draft.adoptionRulesVersion ?? "").trimmingCharacters(in: .whitespaces)
        await save(SiteSettingsPatch(
            adoptionRulesVersion: version.isEmpty ? "v1.0" : version,
            adoptionRulesRu: draft.adoptionRulesRu ?? "",
            adoptionRulesEn: draft.adoptionRulesEn ?? "",
            adoptionRulesUz: draft.adoptionRulesUz ?? ""))
    }

    func saveVersion() async {
        await save(SiteSettingsPatch(
            mobileLatestVersion: draft.mobileLatestVersion ?? "",
            mobileMinVersion: draft.mobileMinVersion ?? "",
            mobileChangelogRu: draft.mobileChangelogRu ?? "",
            mobileStoreUrlIos: draft.mobileStoreUrlIos ?? "",
            mobileStoreUrlAndroid: draft.mobileStoreUrlAndroid ?? ""))
    }
}

/// Site-settings editor for the SiteSettings singleton. Per-section save.
struct AdminSettingsView: View {
    @StateObject private var model = AdminSettingsViewModel()

    var body: some View {
        Group {
            if model.loading && !model.isReady {
                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(0..<2, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 8) {
                                    RoundedRectangle(cornerRadius: 8).fill(Color(.systemGray5)).frame(width: 28, height: 28)
                                    SkeletonBar(width: 150, height: 14)
                                }
                                SkeletonBar(width: 60, height: 11)
                                SkeletonBar(height: 44, cornerRadius: 10)
                                SkeletonBar(width: 60, height: 11)
                                SkeletonBar(height: 88, cornerRadius: 10)
                                SkeletonBar(height: 44, cornerRadius: 12)
                            }
                            .padding()
                            .background(Color.zjElevated, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                    .padding()
                    .shimmering()
                }
            } else if let error = model.error, !model.isReady {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                Form {
                    Section(t("admin.settings.bannerSection", "Баннер сайта")) {
                        Toggle(t("admin.settings.bannerEnabled", "Показывать баннер"), isOn: bind(\.bannerEnabled, default: false))
                        field("RU", bind(\.bannerTextRu), multiline: true)
                        field("EN", bind(\.bannerTextEn), multiline: true)
                        field("UZ", bind(\.bannerTextUz), multiline: true)
                        saveButton { await model.saveBanner() }
                    }

                    Section(t("admin.settings.adoptionRulesSection", "Регламент усыновления")) {
                        field(t("admin.settings.version", "Версия"), bind(\.adoptionRulesVersion), placeholder: "v1.0")
                        field("RU", bind(\.adoptionRulesRu), multiline: true, tall: true)
                        field("EN", bind(\.adoptionRulesEn), multiline: true, tall: true)
                        field("UZ", bind(\.adoptionRulesUz), multiline: true, tall: true)
                        saveButton { await model.saveAdoptionRules() }
                    }

                    Section(t("admin.settings.appVersionSection", "Версия приложения")) {
                        field(t("admin.settings.latestVersion", "Последняя версия"), bind(\.mobileLatestVersion), placeholder: "1.4.0")
                        field(t("admin.settings.minVersion", "Минимальная поддерживаемая"), bind(\.mobileMinVersion), placeholder: "1.0.0")
                        field(t("admin.settings.changelogRu", "Что нового (RU)"), bind(\.mobileChangelogRu), multiline: true, tall: true)
                        field("App Store URL", bind(\.mobileStoreUrlIos), autocaps: false)
                        field("Google Play URL", bind(\.mobileStoreUrlAndroid), autocaps: false)
                        saveButton { await model.saveVersion() }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .zjScreen()
            }
        }
        .dismissKeyboardOnTap()
        .navigationTitle(t("admin.settings.title", "Настройки сайта"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if !model.isReady { await model.load() } }
        .alert(t("admin.settings.savedToast", "Сохранено ✓"), isPresented: $model.savedToast) { Button(t("common.ok", "OK")) {} }
        .alert(t("admin.settings.saveFailed", "Не удалось сохранить"), isPresented: Binding(
            get: { model.error != nil && model.isReady },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(t("common.ok", "OK")) { model.error = nil }
        } message: { if let e = model.error { Text(e) } }
    }

    // MARK: Field helpers

    @ViewBuilder
    private func field(_ label: String, _ value: Binding<String>, placeholder: String = "", multiline: Bool = false, tall: Bool = false, autocaps: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
            if multiline {
                TextField(placeholder, text: value, axis: .vertical)
                    .lineLimit(tall ? 5...12 : 2...5)
            } else {
                TextField(placeholder, text: value)
                    .textInputAutocapitalization(autocaps ? .sentences : .never)
                    .autocorrectionDisabled(!autocaps)
            }
        }
    }

    @MainActor
    private func saveButton(_ action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            HStack {
                if model.saving { ProgressView() }
                Text(t("common.save", "Сохранить")).bold()
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.saving)
    }

    // MARK: Binding bridges (optional String/Bool → non-optional)

    private func bind(_ keyPath: WritableKeyPath<SiteSettings, String?>) -> Binding<String> {
        Binding(
            get: { model.draft[keyPath: keyPath] ?? "" },
            set: { model.draft[keyPath: keyPath] = $0 }
        )
    }
    private func bind(_ keyPath: WritableKeyPath<SiteSettings, Bool?>, default def: Bool) -> Binding<Bool> {
        Binding(
            get: { model.draft[keyPath: keyPath] ?? def },
            set: { model.draft[keyPath: keyPath] = $0 }
        )
    }
}
