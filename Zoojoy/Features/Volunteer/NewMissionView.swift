import SwiftUI
import PhotosUI

@MainActor
final class NewMissionViewModel: ObservableObject {
    @Published var kind: MissionKind = .foster
    @Published var urgency: MissionUrgency = .medium
    @Published var title = ""
    @Published var description = ""
    @Published var city = ""
    @Published var phone = ""
    @Published var telegram = ""
    @Published var reward = ""
    @Published var externalUrl = ""
    @Published var cover: MissionCoverFile? = nil
    @Published var coverPreview: UIImage? = nil

    @Published var saving = false
    @Published var error: String?

    /// Social-follow missions REQUIRE an external link. Loose minimums on
    /// title/description, matching RN — the backend does deeper checks.
    private var needsLink: Bool { kind == .socialFollow }
    private var linkOK: Bool {
        if !needsLink { return true }
        let t = externalUrl.trimmingCharacters(in: .whitespaces).lowercased()
        return t.hasPrefix("http://") || t.hasPrefix("https://")
    }
    var showLinkHint: Bool { needsLink && !linkOK }
    var linkLabel: String { needsLink ? t("volunteer.linkParenRequired", "Ссылка (обязательно)") : t("volunteer.linkParenOptional", "Ссылка (необязательно)") }

    var canSubmit: Bool {
        title.trimmingCharacters(in: .whitespaces).count >= 2
            && description.trimmingCharacters(in: .whitespaces).count >= 5
            && linkOK && !saving
    }

    func pickCover(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self) else { return }
        let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        cover = MissionCoverFile(data: data,
                                 filename: isPNG ? "cover.png" : "cover.jpg",
                                 mime: isPNG ? "image/png" : "image/jpeg")
        coverPreview = UIImage(data: data)
    }

    func submit() async -> Mission? {
        saving = true
        error = nil
        defer { saving = false }
        let draft = VolunteerAPI.MissionDraft(
            kind: kind, title: title.trimmingCharacters(in: .whitespaces),
            description: description.trimmingCharacters(in: .whitespaces),
            city: city.trimmingCharacters(in: .whitespaces), urgency: urgency,
            contactPhone: phone.trimmingCharacters(in: .whitespaces),
            contactTelegram: telegram.trimmingCharacters(in: .whitespaces),
            externalUrl: externalUrl.trimmingCharacters(in: .whitespaces),
            rewardText: reward.trimmingCharacters(in: .whitespaces),
            cover: cover)
        do {
            return try await VolunteerAPI.createMission(draft)
        } catch {
            self.error = zjErrorMessage(error)
            return nil
        }
    }
}

/// Post a new volunteer mission. Anyone authenticated can post. Public
/// entry point.
struct NewMissionView: View {
    @StateObject private var model = NewMissionViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var coverItem: PhotosPickerItem?
    /// Set after a successful create so we can push the new mission.
    @State private var createdId: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                coverPicker

                VStack(alignment: .leading, spacing: 6) {
                    VolSectionLabel(text: t("volunteer.helpKind", "Вид помощи"))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([MissionKind.foster, .transport, .vetCare, .content, .marketing, .socialFollow, .other]) { k in
                                VolChip(label: k.label, systemImage: k.icon, tint: k.tint, active: model.kind == k) {
                                    model.kind = k
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    VolSectionLabel(text: t("volunteer.urgencyLabel", "Срочность"))
                    HStack(spacing: 8) {
                        ForEach(MissionUrgency.allCases) { u in
                            Button { model.urgency = u } label: {
                                Text(u.label)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(model.urgency == u ? .white : .primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(model.urgency == u ? u.tint : Color.zjGroupedElevated,
                                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(model.urgency == u ? u.tint : Color.primary.opacity(0.08), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VolField(title: t("volunteer.titleLabel", "Заголовок"), text: $model.title, placeholder: t("volunteer.titlePlaceholder", "Нужна передержка для котёнка"))
                VolField(title: t("volunteer.descLabel", "Описание"), text: $model.description, placeholder: t("volunteer.descPlaceholder", "Расскажите подробности…"), multiline: true)
                VolField(title: t("create.cityLabel", "Город"), text: $model.city, placeholder: t("create.cityHint", "Ташкент"))
                VolField(title: t("volunteer.phoneShort", "Телефон"), text: $model.phone, placeholder: "+998 90 123 45 67", keyboard: .phonePad)
                VolField(title: "Telegram", text: $model.telegram, placeholder: "@your_username", autocapitalization: .never, disableAutocorrection: true)

                VStack(alignment: .leading, spacing: 6) {
                    VolField(title: model.linkLabel, text: $model.externalUrl,
                             placeholder: "https://t.me/zoojoy_uz", keyboard: .URL, autocapitalization: .never, disableAutocorrection: true)
                    if model.showLinkHint {
                        Text(t("volunteer.linkHintHttp", "Для подписки укажите корректную ссылку (http/https)."))
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(volCoral)
                    }
                }

                VolField(title: t("volunteer.rewardShort", "Награда / благодарность"), text: $model.reward, placeholder: t("volunteer.rewardPlaceholder", "Например: корм в подарок"))

                Text(t("volunteer.publicNotice", "Миссию увидят все пользователи. Указывайте только проверенную информацию."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .navigationTitle(t("volunteer.newTitle", "Новая миссия"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        if let m = await model.submit() { createdId = m.id }
                    }
                } label: {
                    if model.saving { ProgressView() }
                    else { Text(t("volunteer.publish", "Опубликовать")).font(.system(size: 13, weight: .black)) }
                }
                .disabled(!model.canSubmit)
            }
        }
        .navigationDestination(item: $createdId) { id in
            MissionView(id: id)
        }
        .alert(t("volunteer.publishFailedTitle", "Не удалось опубликовать"), isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: { Text(model.error ?? "") }
        .onChange(of: coverItem) { _, item in Task { await model.pickCover(item) } }
        .zjScreen()
    }

    private var coverPicker: some View {
        PhotosPicker(selection: $coverItem, matching: .images) {
            ZStack {
                if let img = model.coverPreview {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "photo").font(.system(size: 32)).foregroundStyle(volCoral)
                        Text(t("volunteer.addCover", "Добавить обложку")).font(.system(size: 14, weight: .bold)).foregroundStyle(volCoral)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(volCoral.opacity(0.12))
                }
            }
            .frame(height: 160)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
