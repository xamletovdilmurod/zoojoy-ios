import SwiftUI

@MainActor
final class SecurityViewModel: ObservableObject {
    // Change password
    @Published var currentPw = ""
    @Published var newPw = ""
    @Published var cpBusy = false

    // 2FA
    @Published var tfCurrent = ""
    @Published var tfCloud = ""
    @Published var tfBusy = false

    // Backup email
    @Published var beEmail = ""
    @Published var beCurrent = ""
    @Published var beBusy = false

    // Delete
    @Published var deletePw = ""
    @Published var delBusy = false

    @Published var alert: AlertItem?

    struct AlertItem: Identifiable { let id = UUID(); let title: String; let message: String }

    func seed(from me: MeDetail?) {
        beEmail = me?.backupEmail ?? ""
    }

    func changePassword() async {
        guard !currentPw.isEmpty, newPw.count >= 8 else {
            alert = .init(title: t("security.fillFields", "Заполните поля"),
                          message: t("security.newPasswordMin", "Новый пароль — минимум 8 символов"))
            return
        }
        let curSnapshot = currentPw
        let newSnapshot = newPw
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            currentPw = ""; newPw = ""
        }
        do {
            try await ProfileAPI.changePassword(current: curSnapshot, new: newSnapshot)
            alert = .init(title: t("publicProfile.done", "Готово"),
                          message: t("security.passwordUpdated", "Пароль обновлён"))
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                currentPw = curSnapshot; newPw = newSnapshot
            }
            alert = .init(title: t("common.error", "Ошибка"), message: zjErrorMessage(error))
        }
    }

    func toggle2FA(enabled: Bool) async -> Bool {
        guard !tfCurrent.isEmpty, !tfCloud.isEmpty else {
            alert = .init(title: t("security.fillBothFields", "Заполните оба поля"),
                          message: t("security.currentAndCloudPasswords", "Текущий и облачный пароли"))
            return false
        }
        let curSnapshot = tfCurrent
        let cloudSnapshot = tfCloud
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            tfCurrent = ""; tfCloud = ""
        }
        do {
            if enabled {
                try await ProfileAPI.disable2FA(currentPassword: curSnapshot, cloudPassword: cloudSnapshot)
                alert = .init(title: t("security.twoFactorDisabled", "2FA отключена"), message: "")
            } else {
                try await ProfileAPI.setup2FA(currentPassword: curSnapshot, cloudPassword: cloudSnapshot)
                alert = .init(title: t("security.twoFactorEnabled", "2FA включена"), message: "")
            }
            return true
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                tfCurrent = curSnapshot; tfCloud = cloudSnapshot
            }
            alert = .init(title: t("common.error", "Ошибка"), message: zjErrorMessage(error))
            return false
        }
    }

    func saveBackupEmail() async {
        let emailSnapshot = beEmail
        let curSnapshot = beCurrent
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            beCurrent = ""
        }
        do {
            try await ProfileAPI.setBackupEmail(currentPassword: curSnapshot, backupEmail: emailSnapshot)
            alert = .init(title: t("publicProfile.done", "Готово"),
                          message: t("security.backupEmailUpdated", "Резервный email обновлён"))
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                beCurrent = curSnapshot; beEmail = emailSnapshot
            }
            alert = .init(title: t("common.error", "Ошибка"), message: zjErrorMessage(error))
        }
    }

    func deleteAccount() async -> Bool {
        guard !deletePw.isEmpty else {
            alert = .init(title: t("security.passwordNeeded", "Пароль нужен"),
                          message: t("security.enterCurrentToConfirm", "Введите текущий пароль, чтобы подтвердить"))
            return false
        }
        delBusy = true; defer { delBusy = false }
        do {
            try await ProfileAPI.deleteAccount(password: deletePw)
            return true
        } catch {
            alert = .init(title: t("common.error", "Ошибка"), message: zjErrorMessage(error))
            return false
        }
    }
}

/// Security settings — change password (POST /auth/password/change/),
/// 2FA toggle, backup email, and in-app account deletion. Mirrors RN
/// `app/profile/security.tsx`.
struct SecurityView: View {
    @EnvironmentObject private var store: ProfileStore
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var model = SecurityViewModel()
    @State private var showDeleteConfirm = false

    private var has2FA: Bool { store.me?.has2fa == true }

    var body: some View {
        Form {
            passwordSection
            twoFactorSection
            backupEmailSection
            deleteSection
        }
        .navigationTitle(t("profile.security", "Безопасность"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .onAppear { model.seed(from: store.me) }
        .alert(item: $model.alert) { item in
            Alert(title: Text(item.title),
                  message: item.message.isEmpty ? nil : Text(item.message),
                  dismissButton: .default(Text(t("common.ok", "OK"))))
        }
        .confirmationDialog(t("security.deleteForeverTitle", "Удалить аккаунт навсегда?"),
                            isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button(t("security.deleteForever", "Удалить навсегда"), role: .destructive) {
                Task { if await model.deleteAccount() { await auth.logout() } }
            }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(t("security.deleteIrreversibleMessage", "Это действие необратимо. Профиль, объявления, переписки и сохранённое будут удалены."))
        }
        .zjScreen()
    }

    private var passwordSection: some View {
        Section(t("security.changePassword", "Смена пароля")) {
            SecureField(t("security.currentPassword", "Текущий пароль"), text: $model.currentPw).textContentType(.password)
            SecureField(t("security.newPassword", "Новый пароль"), text: $model.newPw).textContentType(.newPassword)
            if !model.newPw.isEmpty {
                PasswordRulesView(password: model.newPw)
                    .padding(.vertical, 4)
            }
            Button {
                Task { await model.changePassword() }
            } label: {
                if model.cpBusy { ProgressView().frame(maxWidth: .infinity) }
                else { Text(t("security.updatePassword", "Обновить пароль")).frame(maxWidth: .infinity) }
            }
            .disabled(model.cpBusy || !PasswordRules.isValid(model.newPw))
        }
    }

    private var twoFactorSection: some View {
        Section {
            Text(has2FA ? t("security.twoFactorOnHint", "После входа будем запрашивать облачный пароль.")
                        : t("security.twoFactorOffHint", "Второй пароль после обычного логина."))
                .font(.caption).foregroundStyle(.secondary)
            SecureField(t("security.currentPassword", "Текущий пароль"), text: $model.tfCurrent)
            SecureField(t("security.cloudPasswordMin", "Облачный пароль (мин. 4)"), text: $model.tfCloud)
            Button(role: has2FA ? .destructive : nil) {
                Task {
                    if await model.toggle2FA(enabled: has2FA) { await store.refresh() }
                }
            } label: {
                if model.tfBusy { ProgressView().frame(maxWidth: .infinity) }
                else { Text(has2FA ? t("security.disableTwoFactor", "Отключить 2FA") : t("security.enableTwoFactor", "Включить 2FA")).frame(maxWidth: .infinity) }
            }
            .disabled(model.tfBusy)
        } header: {
            Text("2FA — \(has2FA ? t("security.statusEnabled", "включена") : t("security.statusDisabled", "отключена"))")
        }
    }

    private var backupEmailSection: some View {
        Section {
            Text(t("security.backupEmailHint", "Используется для восстановления доступа."))
                .font(.caption).foregroundStyle(.secondary)
            TextField("backup@example.com", text: $model.beEmail)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField(t("security.currentPassword", "Текущий пароль"), text: $model.beCurrent)
            Button {
                Task { await model.saveBackupEmail() }
            } label: {
                if model.beBusy { ProgressView().frame(maxWidth: .infinity) }
                else { Text(t("common.save", "Сохранить")).frame(maxWidth: .infinity) }
            }
            .disabled(model.beBusy)
        } header: { Text(t("security.backupEmail", "Резервный email")) }
    }

    private var deleteSection: some View {
        Section {
            Text(t("security.deleteIrreversibleHint", "Необратимо удалит профиль, объявления, переписки и сохранённое."))
                .font(.caption).foregroundStyle(.red.opacity(0.8))
            SecureField(t("security.currentPassword", "Текущий пароль"), text: $model.deletePw)
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                if model.delBusy { ProgressView().frame(maxWidth: .infinity) }
                else { Text(t("security.deleteAccountForever", "Удалить аккаунт навсегда")).frame(maxWidth: .infinity) }
            }
            .disabled(model.delBusy)
        } header: {
            Label(t("security.deleteAccount", "Удалить аккаунт"), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }
}
