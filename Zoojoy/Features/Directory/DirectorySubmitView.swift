import SwiftUI

@MainActor
final class DirectorySubmitViewModel: ObservableObject {
    @Published var category = ""
    @Published var name = ""
    @Published var city = "Ташкент"
    @Published var description = ""
    @Published var address = ""
    @Published var phone = ""
    @Published var telegram = ""
    @Published var instagram = ""
    @Published var website = ""
    @Published var channelUrl = ""
    @Published var hours = ""

    @Published var fieldErrors: [String: String] = [:]
    @Published var alertMessage: String?
    @Published var actionError: String?
    @Published var didSubmit = false

    /// Seed from the signed-in user (no `city` on User → keep "Ташкент").
    func prime(phone userPhone: String?) {
        if let userPhone, !userPhone.isEmpty, phone.isEmpty { phone = userPhone }
    }

    var canSubmit: Bool {
        !category.isEmpty
        && !name.trimmingCharacters(in: .whitespaces).isEmpty
        && !description.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func submit() async {
        fieldErrors = [:]
        let payload = (
            category: category,
            name: name.trimmingCharacters(in: .whitespaces),
            city: city.trimmingCharacters(in: .whitespaces),
            description: description.trimmingCharacters(in: .whitespaces),
            address: address.trimmingCharacters(in: .whitespaces),
            phone: phone.trimmingCharacters(in: .whitespaces),
            telegram: telegram.trimmingCharacters(in: .whitespaces),
            instagram: instagram.trimmingCharacters(in: .whitespaces),
            website: website.trimmingCharacters(in: .whitespaces),
            channelUrl: channelUrl.trimmingCharacters(in: .whitespaces),
            hours: hours.trimmingCharacters(in: .whitespaces)
        )
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            alertMessage = t("directory.submit.sentBody", "Запись отправлена на модерацию. Появится в каталоге после проверки.")
            didSubmit = true
        }
        do {
            _ = try await DirectoryAPI.submit(
                category: payload.category,
                name: payload.name,
                city: payload.city,
                description: payload.description,
                address: payload.address,
                phone: payload.phone,
                telegram: payload.telegram,
                instagram: payload.instagram,
                website: payload.website,
                channelUrl: payload.channelUrl,
                hoursText: payload.hours
            )
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                alertMessage = nil
                didSubmit = false
            }
            actionError = zjErrorMessage(error)
        }
    }
}

/// Submit a directory entry — opens for any logged-in user, lands as
/// PENDING for moderation. Mirrors the RN /directory/submit form (no
/// image upload — the RN form posts text fields only).
struct DirectorySubmitView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = DirectorySubmitViewModel()

    private var me: User? {
        if case let .signedIn(user) = auth.phase, user.id > 0 { return user }
        return nil
    }

    var body: some View {
        Group {
            if me == nil {
                signedOut
            } else {
                form
            }
        }
        .navigationTitle(t("directory.submit.title", "Добавить запись"))
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .task { model.prime(phone: me?.phone) }
        .alert(t("directory.submit.thanks", "Спасибо!"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button(t("common.ok", "OK")) { if model.didSubmit { dismiss() } }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil },
            set: { if !$0 { model.actionError = nil } }
        )) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: {
            Text(model.actionError ?? "")
        }
    }

    private var signedOut: some View {
        VStack(spacing: 12) {
            Text(t("directory.submit.signInPrompt", "Войдите в аккаунт, чтобы предложить запись."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            NavigationLink {
                LoginView()
            } label: {
                Text(t("auth.signIn", "Войти"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24).padding(.vertical, 12)
                    .background(Color.dirCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var form: some View {
        Form {
            Section {
                Text(t("directory.submit.moderationNote", "Появится после модерации (1–3 дня)"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }

            Section(t("directory.submit.categoryLabel", "Категория *")) {
                FlowWrap(spacing: 8) {
                    ForEach(dirSubmitCategories, id: \.value) { item in
                        let active = model.category == item.value
                        Button { model.category = item.value } label: {
                            Text(item.label)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(active ? Color.white : Color.primary)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(active ? Color.dirCoral : Color.zjTertiary,
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(active ? Color.dirCoral : Color.primary.opacity(0.12), lineWidth: 1))
                        }
                        .pressable()
                    }
                }
                .padding(.vertical, 4)
                fieldError("category")
            }

            Section {
                TextField(t("directory.submit.nameField", "Название"), text: $model.name).textInputAutocapitalization(.words)
                fieldError("name")
            } header: { Text(t("directory.submit.nameLabel", "Название *")) }

            Section(t("directory.submit.cityPhoneLabel", "Город / Телефон")) {
                TextField(t("create.cityLabel", "Город"), text: $model.city)
                TextField(t("directory.submit.phoneField", "Телефон"), text: $model.phone).keyboardType(.phonePad)
            }

            Section {
                TextField(t("volunteer.descLabel", "Описание"), text: $model.description, axis: .vertical)
                    .lineLimit(4...8)
                fieldError("description")
            } header: { Text(t("directory.submit.descLabel", "Описание *")) }

            Section(t("directory.submit.addressLabel", "Адрес")) {
                TextField(t("directory.submit.addressLabel", "Адрес"), text: $model.address, axis: .vertical).lineLimit(2...4)
            }

            Section(t("directory.submit.socialLabel", "Соцсети и сайт")) {
                TextField(t("directory.submit.telegramField", "Telegram (@nickname)"), text: $model.telegram).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("Instagram", text: $model.instagram).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField(t("directory.submit.websiteField", "Сайт"), text: $model.website).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField(t("directory.submit.channelField", "Ссылка на канал/группу (https://t.me/...)"), text: $model.channelUrl).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
            }

            Section(t("directory.submit.hoursLabel", "Часы работы")) {
                TextField(t("directory.submit.hoursPlaceholder", "Пн–Сб 9:00–20:00"), text: $model.hours)
            }

            Section {
                Button {
                    Task { await model.submit() }
                } label: {
                    HStack {
                        Spacer()
                        Text(t("directory.submit.submitButton", "Отправить на модерацию")).font(.system(size: 15, weight: .heavy))
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(model.canSubmit ? Color.dirCoral : Color.gray)
                .foregroundStyle(.white)
                .disabled(!model.canSubmit)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .zjScreen()
    }

    @ViewBuilder private func fieldError(_ key: String) -> some View {
        if let message = model.fieldErrors[key] {
            Text(message).font(.caption).foregroundStyle(.red)
        }
    }
}
