import SwiftUI

/// App-wide bus for the guided tour: the Home banner starts it, the signed-in
/// shell (which owns the tab selection) renders the overlay and drives the
/// real tabs behind it.
@MainActor
final class AppTourBus: ObservableObject {
    static let shared = AppTourBus()
    @Published var active = false
    func start() { active = true }
    func finish() { active = false }
}

/// One stop of the tour: which real tab to show behind the card + the story.
private struct TourStep {
    let tab: Int?
    let icon: String
    let tint: Color
    let title: String
    let text: String
}

/// The guided tour overlay: dims the app, switches the REAL tabs underneath
/// step by step, and narrates each section in a bottom card. Skippable at any
/// moment; marks itself done so the Home offer disappears afterwards.
struct AppTourOverlay: View {
    @Binding var tab: Int
    @ObservedObject private var bus = AppTourBus.shared
    @AppStorage("zj.tour.done") private var tourDone = false
    @State private var step = 0

    private var steps: [TourStep] {
        [
            TourStep(tab: 0, icon: "house.fill", tint: Color(hex: 0xFF6B6B),
                     title: t("tour.home", "Главная"),
                     text: t("tour.homeText", "Свежие питомцы, истории и подборки. Кнопка «+ Объявление» — создать карточку питомца за минуту.")),
            TourStep(tab: 1, icon: "pawprint.fill", tint: .orange,
                     title: t("tour.catalog", "Каталог"),
                     text: t("tour.catalogText", "Все объявления с фильтрами: вид, город, даром или продажа. Сохраняйте понравившихся в избранное.")),
            TourStep(tab: nil, icon: "bubbles.and.sparkles.fill", tint: Color(hex: 0x7C5CFC),
                     title: t("tour.zoya", "Zoya — ваш ИИ-помощник"),
                     text: t("tour.zoyaText", "Кнопка по центру нижнего меню. Zoya отвечает на любые вопросы о приложении и питомцах, ищет объявления, принимает жалобы — и понимает фото.")),
            TourStep(tab: 3, icon: "bubble.left.and.bubble.right.fill", tint: .blue,
                     title: t("tour.chats", "Чаты"),
                     text: t("tour.chatsText", "Договаривайтесь с владельцами напрямую: фото-альбомы, голосовые, видео-кружки и геолокация.")),
            TourStep(tab: 4, icon: "person.crop.circle.fill", tint: .teal,
                     title: t("tour.profile", "Профиль"),
                     text: t("tour.profileText", "Всё приложение в одном месте: приюты, потеряшки, волонтёрство, маркет, статьи, клиники 24/7 и настройки.")),
            TourStep(tab: 4, icon: "map.circle.fill", tint: .green,
                     title: t("tour.quest", "Потеряшки и ZooQuest"),
                     text: t("tour.questText", "Пропал питомец? Сообщите — место появится на карте игры ZooQuest, и игроки рядом помогут его найти. А за находки — очки и лапки!")),
            TourStep(tab: 0, icon: "checkmark.seal.fill", tint: Color(hex: 0xFF6B6B),
                     title: t("tour.done", "Готово! 🐾"),
                     text: t("tour.doneText", "Вы знаете главное. Добро пожаловать в Zoojoy — вперёд к питомцам!")),
        ]
    }

    var body: some View {
        let s = steps[min(step, steps.count - 1)]
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { advance() }

            VStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(colors: [s.tint.opacity(0.95), s.tint.opacity(0.65)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 58, height: 58)
                        .shadow(color: s.tint.opacity(0.45), radius: 10, y: 4)
                    Image(systemName: s.icon)
                        .font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                }
                Text(s.title).font(.title3.bold()).multilineTextAlignment(.center)
                Text(s.text)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    ForEach(steps.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == step ? s.tint : Color.secondary.opacity(0.3))
                            .frame(width: i == step ? 20 : 7, height: 7)
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: step)

                HStack(spacing: 10) {
                    if step < steps.count - 1 {
                        Button { close() } label: {
                            Text(t("tour.skip", "Пропустить"))
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity).padding(.vertical, 13)
                                .background(Color.secondary.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    Button { advance() } label: {
                        Text(step < steps.count - 1 ? t("tour.next", "Далее")
                                                    : t("tour.start", "Начать пользоваться"))
                            .font(.subheadline.weight(.black)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(LinearGradient(colors: [s.tint, s.tint.opacity(0.8)],
                                                       startPoint: .leading, endPoint: .trailing),
                                        in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
            .padding(.horizontal, 20)
            .padding(.bottom, 106)
            .id(step)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .opacity))
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: step)
        .onAppear { applyTab() }
    }

    private func applyTab() {
        if let target = steps[min(step, steps.count - 1)].tab, tab != target {
            withAnimation { tab = target }
        }
    }

    private func advance() {
        UISelectionFeedbackGenerator().selectionChanged()
        if step < steps.count - 1 {
            step += 1
            applyTab()
        } else {
            close()
        }
    }

    private func close() {
        tourDone = true
        bus.finish()
    }
}
