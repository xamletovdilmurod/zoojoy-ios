import SwiftUI

/// First-launch onboarding — ports `app/onboarding.tsx` (4 paginated
/// intro slides) followed by `app/welcome-intent.tsx` (the goal
/// picker). Persisted via `@AppStorage` mirroring the RN AsyncStorage
/// keys so existing users skip it after an update.
///
/// `onFinish` is called once the user reaches the end (or skips); the
/// host wires it to advance into the login flow.
struct OnboardingView: View {
    @AppStorage("zj_onboarding_seen") private var seen = false
    @AppStorage("zj_intent") private var intent = ""

    var onFinish: () -> Void = {}

    @State private var index = 0
    @State private var showIntent = false

    private struct Slide: Identifiable {
        let id = UUID()
        let emoji: String
        let icon: String
        let title: String
        let body: String
        let gradient: [Color]
    }

    private let slides: [Slide] = [
        .init(emoji: "🐾", icon: "heart.fill",
              title: "Добро пожаловать в Zoojoy",
              body: "Платформа для усыновления, пристройства и продажи домашних животных в Узбекистане. Помоги питомцу найти семью.",
              gradient: [Color(red: 1.0, green: 0.549, blue: 0.38), Color(red: 1.0, green: 0.42, blue: 0.42)]),
        .init(emoji: "🔍", icon: "magnifyingglass",
              title: "Найди своего друга",
              body: "Каталог с фильтрами по виду, городу, возрасту. Сохраняй понравившихся в избранное и возвращайся к ним позже.",
              gradient: [Color(red: 1.0, green: 0.42, blue: 0.42), Color(red: 0.608, green: 0.522, blue: 0.988)]),
        .init(emoji: "💬", icon: "message.fill",
              title: "Общайся напрямую",
              body: "Встроенный чат — пиши хозяину, не передавая телефон третьим лицам. Безопасно и быстро.",
              gradient: [Color(red: 0.608, green: 0.522, blue: 0.988), Color(red: 0.486, green: 0.361, blue: 0.988)]),
        .init(emoji: "🛡️", icon: "shield.fill",
              title: "Безопасность прежде всего",
              body: "AI-модерация фильтрует подозрительный контент. Жалобы, блокировки и приюты — всё в одном месте. Поехали!",
              gradient: [Color(red: 0.486, green: 0.361, blue: 0.988), Color(red: 1.0, green: 0.549, blue: 0.38)]),
    ]

    var body: some View {
        if showIntent {
            WelcomeIntentView(onPick: { picked in
                intent = picked
                finish()
            }, onSkip: {
                intent = "skipped"
                finish()
            })
        } else {
            carousel
        }
    }

    private var carousel: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Пропустить") { goToIntentOrFinish() }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(AuthPalette.warm)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            TabView(selection: $index) {
                ForEach(Array(slides.enumerated()), id: \.offset) { i, slide in
                    slideView(slide).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 8) {
                ForEach(slides.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == index ? AuthPalette.coral : AuthPalette.coral.opacity(0.25))
                        .frame(width: i == index ? 24 : 8, height: 8)
                        .animation(.easeInOut, value: index)
                }
            }
            .padding(.bottom, 24)

            AuthPrimaryButton(
                title: index == slides.count - 1 ? "Начать" : "Дальше",
                icon: index == slides.count - 1 ? "checkmark" : "arrow.right",
                action: next
            )
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .background(Color(red: 1.0, green: 0.98, blue: 0.961).ignoresSafeArea())
    }

    private func slideView(_ slide: Slide) -> some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack(alignment: .bottomTrailing) {
                Circle()
                    .fill(LinearGradient(colors: slide.gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 220, height: 220)
                    .overlay(Text(slide.emoji).font(.system(size: 96)))
                Image(systemName: slide.icon)
                    .font(.system(size: 26))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Color.white.opacity(0.25))
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 2))
                    .offset(x: -18, y: -18)
            }
            .padding(.bottom, 60)

            Text(slide.title)
                .font(.system(size: 28, weight: .black))
                .multilineTextAlignment(.center)
                .padding(.bottom, 14)
            Text(slide.body)
                .font(.system(size: 15))
                .foregroundStyle(Color(red: 0.42, green: 0.373, blue: 0.333))
                .multilineTextAlignment(.center)
                .lineSpacing(5)
            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private func next() {
        if index < slides.count - 1 {
            withAnimation { index += 1 }
        } else {
            goToIntentOrFinish()
        }
    }

    /// RN: after the carousel, show the goal picker only if no intent
    /// was previously chosen; otherwise go straight to login.
    private func goToIntentOrFinish() {
        seen = true
        if intent.isEmpty { showIntent = true } else { finish() }
    }

    private func finish() {
        seen = true
        onFinish()
    }
}

/// Goal picker — ports `app/welcome-intent.tsx`. One tap stores the
/// chosen intent and proceeds. `onPick` receives the intent key.
struct WelcomeIntentView: View {
    var onPick: (String) -> Void
    var onSkip: () -> Void

    private struct Intent: Identifiable {
        let id: String
        let title: String
        let sub: String
        let icon: String
        let tint: Color
    }

    private let intents: [Intent] = [
        .init(id: "adopt", title: "Хочу взять животное",
              sub: "Каталог с фильтрами по виду, городу, возрасту.",
              icon: "heart.fill", tint: Color(red: 1.0, green: 0.42, blue: 0.42)),
        .init(id: "rehome", title: "Хочу пристроить животное",
              sub: "Создай объявление за 2 минуты + гайд для новичков.",
              icon: "house.fill", tint: Color(red: 0.608, green: 0.522, blue: 0.988)),
        .init(id: "lost", title: "Потерял животное",
              sub: "Размести фото — поможем сообществу его узнать.",
              icon: "exclamationmark.triangle.fill", tint: Color(red: 0.961, green: 0.62, blue: 0.043)),
        .init(id: "help", title: "Нужна помощь",
              sub: "Справочник: ветеринары, передержки, перевозка, 24/7.",
              icon: "book.fill", tint: Color(red: 0.063, green: 0.725, blue: 0.506)),
        .init(id: "volunteer", title: "Хочу стать волонтёром",
              sub: "Передержка, фото, транспорт, маркетинг.",
              icon: "person.3.fill", tint: Color(red: 0.133, green: 0.62, blue: 0.851)),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                VStack(spacing: 6) {
                    Text("ПРИВЕТ")
                        .font(.system(size: 11, weight: .heavy)).tracking(1.2)
                        .foregroundStyle(AuthPalette.coral)
                    Text("Что привело тебя в Zoojoy?")
                        .font(.system(size: 28, weight: .black))
                        .multilineTextAlignment(.center)
                    Text("Один тап — и мы покажем самое нужное.")
                        .font(.system(size: 14))
                        .foregroundStyle(AuthPalette.warm)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 16)
                .padding(.bottom, 16)

                ForEach(intents) { it in
                    Button { onPick(it.id) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: it.icon)
                                .font(.system(size: 22))
                                .foregroundStyle(it.tint)
                                .frame(width: 52, height: 52)
                                .background(it.tint.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(it.title).font(.system(size: 16, weight: .black))
                                    .foregroundStyle(.primary)
                                Text(it.sub).font(.system(size: 12.5))
                                    .foregroundStyle(AuthPalette.warm)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14)).foregroundStyle(.secondary)
                        }
                        .padding(18)
                        .background(Color(.secondarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Button { onSkip() } label: {
                    Text("Хочу сразу всё посмотреть →")
                        .font(.system(size: 12))
                        .underline()
                        .foregroundStyle(AuthPalette.warm)
                }
                .padding(.top, 12)
            }
            .padding(20)
            .padding(.bottom, 40)
        }
        .background(AuthPalette.cream.ignoresSafeArea())
    }
}
