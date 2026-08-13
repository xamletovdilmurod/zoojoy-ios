import SwiftUI

/// One-time disclosure shown before anything a user types or attaches reaches
/// the Zoya AI assistant. Required by App Review 5.1.1(i)/5.1.2(i): it states
/// WHAT data is sent, WHO receives it, and asks permission BEFORE sending.
/// Consent is remembered in @AppStorage("zoya.aiConsent.v1"); the gate cannot
/// be swiped away without a choice.
struct ZoyaConsentSheet: View {
    var onAccept: () -> Void
    var onDecline: () -> Void

    private let policyURL = URL(string: "https://www.zoojoy.uz/privacy/")!

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles")
                            .font(.title2).foregroundStyle(ZoyaTint.violet)
                        Text(t("zoya.consent.title", "Zoya — ИИ-помощник"))
                            .font(.title2.weight(.bold))
                    }
                    .padding(.top, 8)

                    Text(t("zoya.consent.intro",
                        "Zoya — это ИИ-ассистент. Чтобы ответить на ваш вопрос, приложение отправляет ваши данные на наш ИИ-сервис для обработки."))
                        .foregroundStyle(.secondary)

                    point("text.bubble", t("zoya.consent.what",
                        "Что отправляется: текст ваших сообщений, прикреплённые фотографии и несколько последних сообщений этого чата."))
                    point("lock.shield", t("zoya.consent.who",
                        "Кому: ИИ-сервису Zoojoy (серверы Zoojoy). Данные используются только для формирования ответа вам."))
                    point("hand.raised", t("zoya.consent.control",
                        "Пожалуйста, не отправляйте личные или конфиденциальные данные, которыми не хотите делиться."))

                    Link(destination: policyURL) {
                        Text(t("zoya.consent.policy", "Политика конфиденциальности →"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ZoyaTint.violet)
                    }
                }
                .padding(20)
            }

            VStack(spacing: 10) {
                Button(action: onAccept) {
                    Text(t("zoya.consent.accept", "Согласен, продолжить"))
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(ZoyaTint.violet, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }
                Button(action: onDecline) {
                    Text(t("zoya.consent.decline", "Не сейчас")).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .interactiveDismissDisabled(true)
    }

    private func point(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(ZoyaTint.violet).frame(width: 24)
            Text(text).font(.subheadline).foregroundStyle(.primary)
        }
    }
}
