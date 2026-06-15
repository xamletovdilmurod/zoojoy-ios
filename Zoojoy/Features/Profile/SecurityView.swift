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
            alert = .init(title: "Заполните поля", message: "Новый пароль — минимум 8 символов")
            return
        }
        let curSnapshot = currentPw
        let newSnapshot = newPw
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            currentPw = ""; newPw = ""
        }
        do {
            try await ProfileAPI.changePassword(current: curSnapshot, new: newSnapshot)
            alert = .init(title: "Готово", message: "Пароль обновлён")
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                currentPw = curSnapshot; newPw = newSnapshot
            }
            alert = .init(title: "Ошибка", message: zjErrorMessage(error))
        }
    }

    func toggle2FA(enabled: Bool) async -> Bool {
        guard !tfCurrent.isEmpty, !tfCloud.isEmpty else {
            alert = .init(title: "Заполните оба поля", message: "Текущий и облачный пароли")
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
                alert = .init(title: "2FA отключена", message: "")
            } else {
                try await ProfileAPI.setup2FA(currentPassword: curSnapshot, cloudPassword: cloudSnapshot)
                alert = .init(title: "2FA включена", message: "")
            }
            return true
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                tfCurrent = curSnapshot; tfCloud = cloudSnapshot
            }
            alert = .init(title: "Ошибка", message: zjErrorMessage(error))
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
            alert = .init(title: "Готово", message: "Резервный email обновлён")
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                beCurrent = curSnapshot; beEmail = emailSnapshot
            }
            alert = .init(title: "Ошибка", message: zjErrorMessage(error))
        }
    }

    func deleteAccount() async -> Bool {
        guard !deletePw.isEmpty else {
            alert = .init(title: "Пароль нужен", message: "Введите текущий пароль, чтобы подтвердить")
            return false
        }
        delBusy = true; defer { delBusy = false }
        do {
            try await ProfileAPI.deleteAccount(password: deletePw)
            return true
        } catch {
            alert = .init(title: "Ошибка", message: zjErrorMessage(error))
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
        .navigationTitle("Безопасность")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .onAppear { model.seed(from: store.me) }
        .alert(item: $model.alert) { item in
            Alert(title: Text(item.title),
                  message: item.message.isEmpty ? nil : Text(item.message),
                  dismissButton: .default(Text("OK")))
        }
        .confirmationDialog("Удалить аккаунт навсегда?",
                            isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Удалить навсегда", role: .destructive) {
                Task { if await model.deleteAccount() { await auth.logout() } }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Это действие необратимо. Профиль, объявления, переписки и сохранённое будут удалены.")
        }
    }

    private var passwordSection: some View {
        Section("Смена пароля") {
            SecureField("Текущий пароль", text: $model.currentPw).textContentType(.password)
            SecureField("Новый пароль", text: $model.newPw).textContentType(.newPassword)
            Button {
                Task { await model.changePassword() }
            } label: {
                if model.cpBusy { ProgressView().frame(maxWidth: .infinity) }
                else { Text("Обновить пароль").frame(maxWidth: .infinity) }
            }
            .disabled(model.cpBusy)
        }
    }

    private var twoFactorSection: some View {
        Section {
            Text(has2FA ? "После входа будем запрашивать облачный пароль."
                        : "Второй пароль после обычного логина.")
                .font(.caption).foregroundStyle(.secondary)
            SecureField("Текущий пароль", text: $model.tfCurrent)
            SecureField("Облачный пароль (мин. 4)", text: $model.tfCloud)
            Button(role: has2FA ? .destructive : nil) {
                Task {
                    if await model.toggle2FA(enabled: has2FA) { await store.refresh() }
                }
            } label: {
                if model.tfBusy { ProgressView().frame(maxWidth: .infinity) }
                else { Text(has2FA ? "Отключить 2FA" : "Включить 2FA").frame(maxWidth: .infinity) }
            }
            .disabled(model.tfBusy)
        } header: {
            Text("2FA — \(has2FA ? "включена" : "отключена")")
        }
    }

    private var backupEmailSection: some View {
        Section {
            Text("Используется для восстановления доступа.")
                .font(.caption).foregroundStyle(.secondary)
            TextField("backup@example.com", text: $model.beEmail)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Текущий пароль", text: $model.beCurrent)
            Button {
                Task { await model.saveBackupEmail() }
            } label: {
                if model.beBusy { ProgressView().frame(maxWidth: .infinity) }
                else { Text("Сохранить").frame(maxWidth: .infinity) }
            }
            .disabled(model.beBusy)
        } header: { Text("Резервный email") }
    }

    private var deleteSection: some View {
        Section {
            Text("Необратимо удалит профиль, объявления, переписки и сохранённое.")
                .font(.caption).foregroundStyle(.red.opacity(0.8))
            SecureField("Текущий пароль", text: $model.deletePw)
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                if model.delBusy { ProgressView().frame(maxWidth: .infinity) }
                else { Text("Удалить аккаунт навсегда").frame(maxWidth: .infinity) }
            }
            .disabled(model.delBusy)
        } header: {
            Label("Удалить аккаунт", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }
}
