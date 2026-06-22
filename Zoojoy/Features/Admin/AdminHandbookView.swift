import SwiftUI

/// Moderator handbook — static reference, mirrors the RN handbook and
/// the web `/moderation/handbook/`. Keep in sync when policy changes.
struct AdminHandbookView: View {
    private struct Section: Identifiable {
        let id = UUID()
        let icon: String
        let color: Color
        let title: String
        let body: [String]
    }

    private var intro: String {
        t("admin.handbook.intro", "Этот документ — единый стандарт для всех модераторов. Если ваше решение нельзя обосновать одним из 9 пунктов — спросите в чате модераторов прежде, чем действовать.")
    }

    private var sections: [Section] {
        [
            .init(icon: "exclamationmark.triangle.fill", color: .red,
                  title: t("admin.handbook.s1.title", "1. Что бан, что предупреждение"), body: [
                    t("admin.handbook.s1.b1", "БАН (24ч–навсегда): мошенничество, насилие к животным, продажа диких видов, угрозы."),
                    t("admin.handbook.s1.b2", "Предупреждение (без бана): спам, грубое общение без угроз, дубль объявления."),
                    t("admin.handbook.s1.b3", "Если сомневаетесь — не банить, отметить флаг и согласовать в чате модераторов."),
                  ]),
            .init(icon: "flag.fill", color: .pink,
                  title: t("admin.handbook.s2.title", "2. Жалобы — как разбирать"), body: [
                    t("admin.handbook.s2.b1", "Открыть «Жалобы» → выбрать pending."),
                    t("admin.handbook.s2.b2", "Прочитать и описание, и переписку (кнопка «Открыть чат»)."),
                    t("admin.handbook.s2.b3", "Решение: «Отклонить» (необоснованно), «Принять» (вынести предупреждение / бан), «Перенести» (нужны доказательства, спросить у автора)."),
                    t("admin.handbook.s2.b4", "Решение видит и заявитель, и нарушитель — пишите коротко и спокойно."),
                  ]),
            .init(icon: "shield.fill", color: .purple,
                  title: t("admin.handbook.s3.title", "3. AI-флаги"), body: [
                    t("admin.handbook.s3.b1", "Картинки с насилием, кровью, не-животными или людьми — система блокирует автоматически."),
                    t("admin.handbook.s3.b2", "В разделе «AI-флаги» вы видите все срабатывания. «Заблокировано» — пользователь не смог опубликовать. «Пропущено» — flag без блока, проверить вручную."),
                    t("admin.handbook.s3.b3", "После просмотра выберите «Блок верный» / «Не блокировать», чтобы обучить фильтр и убрать из очереди."),
                  ]),
            .init(icon: "message.fill", color: .green,
                  title: t("admin.handbook.s4.title", "4. Монитор чатов"), body: [
                    t("admin.handbook.s4.b1", "Любая жалоба на сообщение → откройте «Монитор чатов», найдите переписку, прочитайте контекст."),
                    t("admin.handbook.s4.b2", "Кнопка «Спам» скрывает чат у обоих, но не удаляет данные."),
                    t("admin.handbook.s4.b3", "Кнопка «Удалить» — необратимо. Использовать только в случае явного нарушения (вредоносный контент, мошенничество)."),
                  ]),
            .init(icon: "paperplane.fill", color: .teal,
                  title: t("admin.handbook.s5.title", "5. Push-рассылка"), body: [
                    t("admin.handbook.s5.b1", "Использовать только для важного: новые функции, выходные, технические работы, важные напоминания."),
                    t("admin.handbook.s5.b2", "Не использовать как рекламу — пользователи начнут отключать уведомления."),
                    t("admin.handbook.s5.b3", "Перед отправкой проверьте превью на экране — оно показывает то же, что увидит пользователь на блокировке."),
                    t("admin.handbook.s5.b4", "После отправки отозвать нельзя."),
                  ]),
            .init(icon: "rosette", color: .orange,
                  title: t("admin.handbook.s6.title", "6. Premium-запросы"), body: [
                    t("admin.handbook.s6.b1", "Одобряйте, если: профиль заполнен, нет активных банов, есть хотя бы одно объявление или активность в чате."),
                    t("admin.handbook.s6.b2", "Отклоняйте, если: профиль пустой, ник = «test», аккаунт младше 7 дней без активности."),
                    t("admin.handbook.s6.b3", "Всегда оставляйте короткий комментарий — пользователь его увидит."),
                  ]),
            .init(icon: "person.2.fill", color: .blue,
                  title: t("admin.handbook.s7.title", "7. Управление пользователями"), body: [
                    t("admin.handbook.s7.b1", "Бан 24ч: первое нарушение средней тяжести."),
                    t("admin.handbook.s7.b2", "Бан 7д: повторное нарушение или серьёзный инцидент."),
                    t("admin.handbook.s7.b3", "Бан навсегда: только мошенничество / насилие / суперадмин-уровень."),
                    t("admin.handbook.s7.b4", "Снять бан можно через ту же страницу пользователя."),
                    t("admin.handbook.s7.b5", "Роль «модератор» / «админ» меняет только суперадмин."),
                  ]),
            .init(icon: "gearshape.fill", color: .gray,
                  title: t("admin.handbook.s8.title", "8. Настройки сайта"), body: [
                    t("admin.handbook.s8.b1", "Баннер сайта — для глобальных объявлений (тех. работы, аварии, важные новости). Не оставлять включённым после события."),
                    t("admin.handbook.s8.b2", "Регламент усыновления — менять только после согласования с CEO. После изменения версия должна быть бампнута, чтобы старые подписанты остались на старой версии."),
                    t("admin.handbook.s8.b3", "Версия приложения — обновлять при выпуске новой сборки в TestFlight / Play. min_version блокирует устаревшие сборки полностью."),
                  ]),
            .init(icon: "phone.fill", color: .pink,
                  title: t("admin.handbook.s9.title", "9. Эскалация"), body: [
                    t("admin.handbook.s9.b1", "Если случай не подходит ни под одно правило — снимите скриншоты, опишите ситуацию в чате модераторов, дождитесь решения."),
                    t("admin.handbook.s9.b2", "Не действуйте по эмоциям. Разовый инцидент → предупреждение, повтор → бан."),
                    t("admin.handbook.s9.b3", "Все решения логируются — потом видно, кто что сделал и когда."),
                  ]),
        ]
    }

    var body: some View {
        List {
            SwiftUI.Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(t("admin.handbook.howToRead", "КАК ЧИТАТЬ"), systemImage: "book.fill")
                        .font(.caption.bold()).foregroundStyle(.pink)
                    Text(intro).font(.subheadline)
                }
                .padding(.vertical, 4)
            }
            ForEach(sections) { section in
                SwiftUI.Section {
                    ForEach(section.body, id: \.self) { line in
                        Label {
                            Text(line).font(.subheadline)
                        } icon: {
                            Image(systemName: "circle.fill").font(.system(size: 5)).foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Label(section.title, systemImage: section.icon)
                        .foregroundStyle(section.color)
                }
            }
            SwiftUI.Section {
                Text(t("admin.handbook.version", "Версия памятки v1.0 · обновлять вместе с правками регламента"))
                    .font(.caption2).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .navigationTitle(t("admin.handbook.title", "Руководство"))
        .navigationBarTitleDisplayMode(.inline)
        .zjScreen()
    }
}
