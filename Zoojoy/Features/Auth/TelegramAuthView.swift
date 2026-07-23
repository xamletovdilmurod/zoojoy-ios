import SwiftUI
import UIKit

/// Telegram signup / login — opens @zoojoyverificationcodesbot and waits.
///
/// Flow:
///   1. `POST /auth/telegram/start/` → { token, deep_link }.
///   2. Open the deep link so the user finishes in the Telegram app: shares
///      their (verified) phone, then name + optional email for a new account.
///   3. Poll `/auth/telegram/exchange/` with the session token until it returns
///      the JWT pair, then hand off to `AuthStore.completeSignIn`.
///
/// The bot's "Открыть Zoojoy" button (the `zoojoy://telegram-auth?exchange=…`
/// deep link) is a parallel path handled at the app root — polling here means
/// the user also lands logged in just by switching back to the app.
struct TelegramAuthView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    /// "signup" or "login" — only changes the bot's copy.
    var kind: String = "login"

    @State private var deepLink: URL?
    @State private var sessionToken: String?
    @State private var stage: Stage = .starting
    @State private var errorText: String?
    @State private var pollTask: Task<Void, Never>?

    private enum Stage { case starting, waiting, failed }

    var body: some View {
        ZStack {
            AuthPalette.cream.ignoresSafeArea()
            content
                .padding(.horizontal, 24)
                .frame(maxWidth: 420)
        }
        .task { await start() }
        .onDisappear { pollTask?.cancel() }
        .onChange(of: scenePhase) { _, p in
            // Returning to the app after Telegram — make sure polling is live.
            if p == .active, stage == .waiting { startPolling() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch stage {
        case .starting:
            VStack(spacing: 16) {
                ProgressView().controlSize(.large).tint(AuthPalette.coral)
                Text(t("auth.telegram.opening", "Открываем Telegram…"))
                    .font(.system(size: 15, weight: .bold))
            }
        case .waiting:
            waiting
        case .failed:
            AuthResultCard(
                success: false,
                title: t("auth.telegram.failedTitle", "Не удалось войти через Telegram"),
                message: errorText ?? t("common.somethingWentWrong", "Что-то пошло не так."),
                ctaTitle: t("auth.signInAnotherWay", "Войти другим способом"),
                action: { dismiss() }
            )
        }
    }

    private var waiting: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle().fill(Color(red: 0.157, green: 0.635, blue: 0.859).opacity(0.15))
                    .frame(width: 96, height: 96)
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(Color(red: 0.157, green: 0.635, blue: 0.859))
            }

            Text(t("auth.telegram.continueTitle", "Продолжите в Telegram"))
                .font(.system(size: 22, weight: .black))
                .multilineTextAlignment(.center)
            Text(t("auth.telegram.continueBody",
                   "Поделитесь номером в чате с ботом и вернитесь сюда — вы войдёте автоматически."))
                .font(.system(size: 14))
                .foregroundStyle(AuthPalette.warm)
                .multilineTextAlignment(.center)

            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(AuthPalette.coral)
                Text(t("auth.telegram.waiting", "Ждём подтверждения…"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AuthPalette.warm)
            }
            .padding(.top, 4)

            AuthPrimaryButton(
                title: t("auth.telegram.reopen", "Открыть Telegram"),
                icon: nil, busy: false, disabled: deepLink == nil,
                action: openTelegram
            )
            .padding(.top, 8)

            Button(t("common.cancel", "Отмена")) { dismiss() }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(AuthPalette.warm)
        }
    }

    // MARK: - Flow

    @MainActor
    private func start() async {
        guard sessionToken == nil else { return }
        do {
            let s = try await AuthExtraAPI.telegramStart(kind: kind)
            sessionToken = s.token
            deepLink = URL(string: s.deepLink)
            stage = .waiting
            openTelegram()
            startPolling()
        } catch {
            errorText = zjErrorMessage(error)
            stage = .failed
        }
    }

    private func openTelegram() {
        guard let deepLink else { return }
        UIApplication.shared.open(deepLink)
    }

    private func startPolling() {
        guard let token = sessionToken else { return }
        pollTask?.cancel()
        pollTask = Task {
            // Poll ~2s for up to ~10 min. Transient errors are swallowed (keep
            // trying); the server session's own 15-min TTL is the real backstop.
            for _ in 0..<300 {
                if Task.isCancelled { return }
                if let r = try? await AuthExtraAPI.telegramExchange(token: token),
                   r.status == "ok", let a = r.access, let rf = r.refresh, let u = r.user {
                    await MainActor.run {
                        auth.completeSignIn(access: a, refresh: rf, user: u)
                        dismiss()
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            await MainActor.run {
                errorText = t("auth.telegram.timeout", "Время ожидания истекло. Попробуйте ещё раз.")
                stage = .failed
            }
        }
    }
}
