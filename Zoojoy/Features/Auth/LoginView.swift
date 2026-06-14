import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var email = ""
    @State private var password = ""
    @State private var cloudPassword = ""
    @State private var showRegister = false
    @State private var showForgot = false
    @FocusState private var focus: Field?

    private enum Field { case email, password }

    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty && !auth.busy
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer(minLength: 24)

                Image(systemName: "pawprint.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                Text("Zoojoy")
                    .font(.largeTitle.bold())
                Text("С возвращением")
                    .foregroundStyle(.secondary)

                VStack(spacing: 12) {
                    TextField("Эл. почта", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }

                    SecureField("Пароль", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(submit)
                }
                .textFieldStyle(.roundedBorder)

                if auth.pending2FAToken == nil, let error = auth.pendingError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Button(action: submit) {
                    HStack {
                        if auth.busy { ProgressView().tint(.white) }
                        Text("Войти").bold()
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canSubmit)

                HStack(spacing: 14) {
                    Button("Создать аккаунт") { showRegister = true }
                    Text("·").foregroundStyle(.secondary)
                    Button("Забыли пароль?") { showForgot = true }
                }
                .font(.footnote)
                .padding(.top, 4)

                Spacer()
            }
            .padding(24)
        }
        .sheet(isPresented: Binding(
            get: { auth.pending2FAToken != nil },
            set: { if !$0 { auth.cancel2FA() } }
        )) {
            twoFactorSheet
        }
        .sheet(isPresented: $showRegister) {
            RegisterView().presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showForgot) {
            ForgotPasswordView().presentationDragIndicator(.visible)
        }
    }

    private var twoFactorSheet: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 8)
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("Двухэтапная проверка").font(.headline)
            Text("Введите облачный пароль").foregroundStyle(.secondary).font(.footnote)

            SecureField("Облачный пароль", text: $cloudPassword)
                .textContentType(.password)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.go)
                .onSubmit(verify)

            if let error = auth.pendingError {
                Text(error).foregroundStyle(.red).font(.footnote).multilineTextAlignment(.center)
            }

            Button(action: verify) {
                HStack {
                    if auth.busy { ProgressView().tint(.white) }
                    Text("Подтвердить").bold()
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(auth.busy || cloudPassword.isEmpty)

            Spacer()
        }
        .padding(24)
        .presentationDetents([.medium])
        .onDisappear { cloudPassword = "" }
    }

    private func submit() {
        guard canSubmit else { return }
        Task { await auth.login(email: email.trimmingCharacters(in: .whitespaces), password: password) }
    }

    private func verify() {
        guard !cloudPassword.isEmpty, !auth.busy else { return }
        Task { await auth.verify2FA(cloudPassword: cloudPassword) }
    }
}
