import SwiftUI
import PhotosUI

@MainActor
final class EditProfileViewModel: ObservableObject {
    @Published var fullName = ""
    @Published var username = ""
    @Published var phone = ""
    @Published var city = ""
    @Published var bio = ""
    @Published var backgroundColor = ""
    @Published var backgroundText = ""

    @Published var avatarItem: PhotosPickerItem? { didSet { Task { await loadAvatar() } } }
    @Published var avatarData: Data?

    @Published var saving = false
    @Published var error: String?

    func seed(from me: MeDetail?) {
        guard let me else { return }
        fullName = me.fullName ?? ""
        username = me.username ?? ""
        phone = me.phone ?? ""
        city = me.city ?? ""
        bio = me.bio ?? ""
        backgroundColor = me.profileBackgroundColor ?? ""
        backgroundText = me.profileBackgroundText ?? ""
    }

    private func loadAvatar() async {
        avatarData = await ProfilePhotoLoader.load(avatarItem)
    }

    /// Saves via PATCH /users/me/. Returns true on success so the caller
    /// can refresh the shared store and pop.
    func save() async -> Bool {
        let trimmedName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedUsername.isEmpty else {
            error = t("editProfile.nameUsernameRequired", "Имя и никнейм не могут быть пустыми")
            return false
        }
        saving = true
        error = nil
        defer { saving = false }
        let fields: [String: String] = [
            "full_name": trimmedName,
            "username": trimmedUsername,
            "phone": phone,
            "city": city,
            "bio": bio,
            "profile_background_color": backgroundColor,
            "profile_background_text": backgroundText,
        ]
        do {
            if let avatarData {
                _ = try await ProfileAPI.updateProfile(fields: fields, avatar: avatarData)
            } else {
                _ = try await ProfileAPI.updateProfile(fields)
            }
            return true
        } catch {
            self.error = zjErrorMessage(error)
            return false
        }
    }
}

/// Profile editor — avatar, identity fields, and the public-profile
/// background (colour swatch + icon watermark). Mirrors RN
/// `app/profile/edit.tsx`.
struct EditProfileView: View {
    /// Fires as the editor closes, so a host (Home) can refresh anything the
    /// edit affected. Optional so the view still works when presented plainly.
    var onFinished: () -> Void = {}
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.router) private var router
    @StateObject private var model = EditProfileViewModel()

    /// Close via the outer router when pushed (a slide-in page), else fall
    /// back to the SwiftUI dismiss when presented as a sheet.
    private func close() {
        onFinished()
        if let router { router.pop() } else { dismiss() }
    }

    var body: some View {
        Form {
            avatarSection
            identitySection
            bioSection
            contactSection
            backgroundSection
        }
        .navigationTitle(t("tabs.profile", "Профиль"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(t("common.cancel", "Отмена")) { close() }
            }
            ToolbarItem(placement: .confirmationAction) {
                if model.saving { ProgressView() }
                else {
                    Button(t("publicProfile.done", "Готово")) {
                        Task {
                            if await model.save() {
                                await store.refresh()
                                close()
                            }
                        }
                    }.fontWeight(.bold)
                }
            }
        }
        .alert(t("common.error", "Ошибка"), isPresented: .init(get: { model.error != nil },
                                            set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.error ?? "") }
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .onAppear { model.seed(from: store.me) }
        .zjScreen()
    }

    private var avatarSection: some View {
        Section {
            VStack(spacing: 12) {
                ProfileAvatar(url: model.avatarData == nil ? store.me?.avatarURL : nil,
                              initials: store.me?.initials ?? "?",
                              size: 110, corner: 55, background: profileViolet)
                    .overlay {
                        if let data = model.avatarData, let img = UIImage(data: data) {
                            Image(uiImage: img).resizable().scaledToFill()
                                .frame(width: 110, height: 110).clipShape(Circle())
                        }
                    }
                PhotosPicker(selection: $model.avatarItem, matching: .images) {
                    Text(t("editProfile.setNewPhoto", "Установить новое фото")).font(.subheadline).foregroundStyle(.blue)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
    }

    private var identitySection: some View {
        Section(footer: Text(t("editProfile.identityFooter", "Введите имя и добавьте фото профиля."))) {
            TextField(t("editProfile.nameField", "Имя"), text: $model.fullName)
            TextField(t("create.cityLabel", "Город"), text: $model.city)
        }
    }

    private var bioSection: some View {
        Section(footer: Text(t("editProfile.bioFooter", "Можно добавить пару строк о себе."))) {
            TextField(t("editProfile.bioPlaceholder", "Несколько слов о себе"), text: $model.bio, axis: .vertical)
                .lineLimit(3...6)
        }
    }

    private var contactSection: some View {
        Section {
            LabeledContent(t("editProfile.phoneLabel", "Телефон")) {
                TextField("+998 90 000 00 00", text: $model.phone)
                    .keyboardType(.phonePad).multilineTextAlignment(.trailing)
            }
            LabeledContent(t("auth.username", "Никнейм")) {
                TextField("@username", text: $model.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private var backgroundSection: some View {
        Section {
            ProfileHeroBackground(colorHex: model.backgroundColor.isEmpty ? "#5BA3D0" : model.backgroundColor,
                                  iconSlug: model.backgroundText)
                .frame(height: 130)
                .overlay {
                    Text(store.me?.displayName ?? t("stories.youLabel", "Вы"))
                        .font(.title2.weight(.black))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .listRowInsets(EdgeInsets())

            VStack(alignment: .leading, spacing: 10) {
                Text(t("editProfile.colorHeading", "ЦВЕТ")).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                colorSwatches
                Text(t("editProfile.emojiPatternHeading", "УЗОР")).font(.caption2.weight(.bold)).foregroundStyle(.secondary).padding(.top, 6)
                iconSwatches
            }
            .padding(.vertical, 4)
        } header: {
            Text(t("editProfile.bgSectionHeader", "Фон профиля"))
        } footer: {
            Text(t("editProfile.bgSectionFooter", "Этот цвет и узор увидят все, кто откроет ваш профиль — узор замостит фон, как в Telegram."))
        }
    }

    private var colorSwatches: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
            ForEach(profileBgSwatches, id: \.self) { hex in
                Circle()
                    .fill(Color(profileHex: hex) ?? .gray)
                    .frame(width: 38, height: 38)
                    .overlay(Circle().stroke(.primary,
                        lineWidth: model.backgroundColor.lowercased() == hex.lowercased() ? 3 : 0))
                    .onTapGesture {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            model.backgroundColor = hex
                        }
                    }
            }
            Circle()
                .fill(Color(.secondarySystemFill))
                .frame(width: 38, height: 38)
                .overlay(Image(systemName: "xmark").foregroundStyle(.primary))
                .overlay(Circle().stroke(.primary, lineWidth: model.backgroundColor.isEmpty ? 3 : 0))
                .onTapGesture {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        model.backgroundColor = ""
                    }
                }
        }
        .sensoryFeedback(.selection, trigger: model.backgroundColor)
    }

    private var iconSwatches: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
            ForEach(ProfileBackgroundIcon.symbolChoices, id: \.self) { symbol in
                let active = model.backgroundText == symbol
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(active ? (Color(profileHex: model.backgroundColor) ?? profileCoral).opacity(0.22)
                                 : Color(.secondarySystemFill))
                    .frame(width: 44, height: 44)
                    .overlay(
                        Image(systemName: symbol)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(active ? profileCoral : Color.primary.opacity(0.85))
                    )
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(profileCoral, lineWidth: active ? 2.5 : 0))
                    .onTapGesture {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            model.backgroundText = symbol
                        }
                    }
            }
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemFill))
                .frame(width: 44, height: 44)
                .overlay(Image(systemName: "xmark").foregroundStyle(.primary))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(.primary, lineWidth: model.backgroundText.isEmpty ? 2 : 0))
                .onTapGesture {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        model.backgroundText = ""
                    }
                }
        }
        .sensoryFeedback(.selection, trigger: model.backgroundText)
    }
}
