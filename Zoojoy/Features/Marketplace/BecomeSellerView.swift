import SwiftUI
import UniformTypeIdentifiers

// MARK: - Static content (mirrors the RN constant tables)

struct MktPerk: Identifiable {
    let icon: String
    let titleKey: String
    let titleRu: String
    let bodyKey: String
    let bodyRu: String
    var id: String { titleKey }

    init(icon: String, titleKey: String, titleRu: String, bodyKey: String, bodyRu: String) {
        self.icon = icon
        self.titleKey = titleKey; self.titleRu = titleRu
        self.bodyKey = bodyKey; self.bodyRu = bodyRu
    }
}

struct MktQuizOption {
    let value: String
    let labelKey: String
    let labelRu: String
}

struct MktQuizQuestion: Identifiable {
    enum Kind { case single, multi, text }
    let key: String
    let labelKey: String
    let labelRu: String
    let kind: Kind
    let options: [MktQuizOption]
    var id: String { key }

    init(_ key: String, _ labelKey: String, _ labelRu: String, _ kind: Kind,
         _ options: [MktQuizOption] = []) {
        self.key = key; self.labelKey = labelKey; self.labelRu = labelRu
        self.kind = kind; self.options = options
    }
}

enum BecomeContent {
    static let sellerPerks: [MktPerk] = [
        .init(icon: "square.grid.2x2", titleKey: "become.perk.seller.crm.title", titleRu: "CRM-кабинет", bodyKey: "become.perk.seller.crm.body", bodyRu: "Обзор продаж, активные чаты, статистика."),
        .init(icon: "shippingbox", titleKey: "become.perk.seller.products.title", titleRu: "Управление товарами", bodyKey: "become.perk.seller.products.body", bodyRu: "Добавляйте и редактируйте карточки одной кнопкой."),
        .init(icon: "message", titleKey: "become.perk.seller.chats.title", titleRu: "Чаты с покупателями", bodyKey: "become.perk.seller.chats.body", bodyRu: "Все запросы покупателей — в одном месте."),
        .init(icon: "chart.bar", titleKey: "become.perk.seller.analytics.title", titleRu: "Аналитика", bodyKey: "become.perk.seller.analytics.body", bodyRu: "Просмотры, переходы, конверсии — обновляются ежедневно."),
        .init(icon: "iphone", titleKey: "become.perk.seller.mobile.title", titleRu: "Мобильный доступ", bodyKey: "become.perk.seller.mobile.body", bodyRu: "Работайте из приложения Zoojoy."),
        .init(icon: "shield", titleKey: "become.perk.seller.brand.title", titleRu: "Защита бренда", bodyKey: "become.perk.seller.brand.body", bodyRu: "Зелёная галочка верификации после первой модерации."),
    ]
    static let shelterPerks: [MktPerk] = [
        .init(icon: "square.grid.2x2", titleKey: "home.shelterDashTitle", titleRu: "Кабинет приюта", bodyKey: "become.perk.shelter.cabinet.body", bodyRu: "Управление страницей, услугами и животными."),
        .init(icon: "heart", titleKey: "become.perk.shelter.adoptions.title", titleRu: "Заявки на усыновление", bodyKey: "become.perk.shelter.adoptions.body", bodyRu: "Карточки животных собирают заявки автоматически."),
        .init(icon: "message", titleKey: "become.perk.shelter.volunteerChats.title", titleRu: "Чаты с волонтёрами", bodyKey: "become.perk.shelter.volunteerChats.body", bodyRu: "Запросы на помощь, корм, волонтёрство."),
        .init(icon: "person.3", titleKey: "become.perk.shelter.showcase.title", titleRu: "Витрина для аудитории", bodyKey: "become.perk.shelter.showcase.body", bodyRu: "Приют отображается на главной и в разделе «Приюты»."),
        .init(icon: "iphone", titleKey: "become.perk.seller.mobile.title", titleRu: "Мобильный доступ", bodyKey: "become.perk.shelter.mobile.body", bodyRu: "Управляйте приютом из приложения."),
        .init(icon: "shield", titleKey: "become.perk.shelter.transparency.title", titleRu: "Прозрачность", bodyKey: "become.perk.shelter.transparency.body", bodyRu: "Верификация = больше доверия и пожертвований."),
    ]
    static let volunteerPerks: [MktPerk] = [
        .init(icon: "heart", titleKey: "become.perk.volunteer.direct.title", titleRu: "Прямая помощь", bodyKey: "become.perk.volunteer.direct.body", bodyRu: "Приюты получают ваш контакт для срочных задач: транспорт, передержка, корм."),
        .init(icon: "person.3", titleKey: "become.perk.volunteer.community.title", titleRu: "Сообщество", bodyKey: "become.perk.volunteer.community.body", bodyRu: "Доступ к закрытому чату волонтёров и совместным акциям."),
        .init(icon: "shield", titleKey: "become.perk.volunteer.badge.title", titleRu: "Бейдж волонтёра", bodyKey: "become.perk.volunteer.badge.body", bodyRu: "Зелёный бейдж в профиле — приюты быстрее доверяют опытным."),
        .init(icon: "iphone", titleKey: "notifications.title", titleRu: "Уведомления", bodyKey: "become.perk.volunteer.notifications.body", bodyRu: "Push о срочных задачах в вашем городе — отвечайте, когда можете."),
        .init(icon: "square.grid.2x2", titleKey: "become.perk.volunteer.activity.title", titleRu: "Учёт активности", bodyKey: "become.perk.volunteer.activity.body", bodyRu: "История помощи: какому приюту, что сделано, благодарности."),
        .init(icon: "message", titleKey: "become.perk.volunteer.noCommitment.title", titleRu: "Без обязательств", bodyKey: "become.perk.volunteer.noCommitment.body", bodyRu: "Помогаете тогда, когда можете. Никаких подписок."),
    ]

    struct Rule: Identifiable {
        let key: String
        let ru: String
        var id: String { key }
    }

    static let rulesBase: [Rule] = [
        .init(key: "become.rule.realItems", ru: "Только реальные товары и услуги. Запрещено публиковать поддельные, опасные или несуществующие."),
        .init(key: "become.rule.noRx", ru: "Никаких рецептурных лекарств и средств жестокого обращения. Запрещены товары, противоречащие законам РУз."),
        .init(key: "become.rule.priceMatch", ru: "Цена в карточке должна совпадать с реальной. Скрытые комиссии в чате запрещены."),
        .init(key: "become.rule.respond24h", ru: "Отвечайте не позже чем через 24 часа. Грубость и обман — основание для блокировки."),
        .init(key: "become.rule.payments", ru: "Платёжные системы появятся позже. Сейчас оплата и доставка обсуждаются в чате."),
        .init(key: "become.rule.animalProtection", ru: "Защита животных — приоритет. Запрещены жестокие методы."),
        .init(key: "become.rule.moderation", ru: "Каждый товар может быть проверен модератором. Подозрительные карточки скрываются."),
    ]
    static let ruleShelterExtra = Rule(key: "become.rule.shelterTransparency", ru: "Прозрачность приюта. Если собираете пожертвования — публикуйте отчёты. Подделка статуса «приют» при коммерции — блокировка.")

    static let volunteerQuiz: [MktQuizQuestion] = [
        .init("weekly_hours", "become.quiz.weeklyHours.label", "Сколько часов в неделю готовы посвящать?", .single, [
            .init(value: "1_3", labelKey: "become.quiz.weeklyHours.1_3", labelRu: "1–3 часа"),
            .init(value: "4_7", labelKey: "become.quiz.weeklyHours.4_7", labelRu: "4–7 часов"),
            .init(value: "8_plus", labelKey: "become.quiz.weeklyHours.8_plus", labelRu: "8 и больше"),
            .init(value: "flexible", labelKey: "become.quiz.weeklyHours.flexible", labelRu: "Зависит от ситуации"),
        ]),
        .init("experience_level", "become.quiz.experience.label", "Какой у вас опыт с животными?", .single, [
            .init(value: "own_pets", labelKey: "become.quiz.experience.own", labelRu: "Свои питомцы"),
            .init(value: "family_pets", labelKey: "become.quiz.experience.family", labelRu: "У семьи / друзей"),
            .init(value: "shelter", labelKey: "become.quiz.experience.shelter", labelRu: "Уже работал(а) в приюте"),
            .init(value: "none", labelKey: "become.quiz.experience.none", labelRu: "Опыта почти нет"),
        ]),
        .init("preferred_tasks", "become.quiz.tasks.label", "Какие задачи ближе всего? (можно несколько)", .multi, [
            .init(value: "care", labelKey: "become.quiz.tasks.care", labelRu: "Уход в приюте"),
            .init(value: "walks", labelKey: "become.quiz.tasks.walks", labelRu: "Прогулки"),
            .init(value: "transport", labelKey: "become.quiz.tasks.transport", labelRu: "Транспортировка"),
            .init(value: "photo", labelKey: "volunteer.kind.content", labelRu: "Фото / контент"),
            .init(value: "fundraising", labelKey: "become.quiz.tasks.fundraising", labelRu: "Сбор средств"),
            .init(value: "vet_assist", labelKey: "become.quiz.tasks.vet", labelRu: "Помощь в ветклинике"),
            .init(value: "foster", labelKey: "become.quiz.tasks.foster", labelRu: "Передержка дома"),
        ]),
        .init("scenario", "become.quiz.scenario.label", "Вы нашли травмированное животное на улице. Что делаете?", .text),
        .init("flexibility", "become.quiz.flexibility.label", "Как реагируете, если приют просит срочно помочь, а у вас планы?", .text),
    ]
}

// MARK: - View model

@MainActor
final class BecomeSellerViewModel: ObservableObject {
    let role: MktRequestedRole

    @Published var step = 1
    @Published var businessName = ""
    @Published var phone: String
    @Published var city = ""
    @Published var reason = ""
    @Published var accepted = false

    // Volunteer-only
    @Published var heardAbout = ""
    @Published var volunteeredBefore = false
    @Published var previousExp = ""
    @Published var quizSingle: [String: String] = [:]
    @Published var quizMulti: [String: Set<String>] = [:]
    @Published var resume: MarketplaceAPI.ResumeFile?
    @Published var resumeName: String?

    @Published var pending: RoleApplication?
    @Published var busy = false
    @Published var alert: (title: String, message: String)?
    @Published var submitted = false

    var isVolunteer: Bool { role == .volunteer }

    init(role: MktRequestedRole, prefillPhone: String?) {
        self.role = role
        self.phone = prefillPhone ?? ""
    }

    func loadExisting() async {
        if let app = try? await MarketplaceAPI.getMyApplication(),
           app.status == .pending, app.requestedRole == role {
            pending = app
        }
    }

    func attachResume(url: URL) {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            alert = (t("become.alert.readFail.title", "Не удалось прочитать файл"),
                     t("become.alert.readFail.body", "Попробуйте другой документ."))
            return
        }
        if data.count > 5 * 1024 * 1024 {
            alert = (t("become.alert.tooBig.title", "Файл слишком большой"),
                     t("become.alert.tooBig.body", "Максимум 5 МБ."))
            return
        }
        let mime = (UTType(filenameExtension: url.pathExtension)?.preferredMIMEType) ?? "application/pdf"
        resume = .init(data: data, filename: url.lastPathComponent, mime: mime)
        resumeName = url.lastPathComponent
    }

    private var quizAnswers: [String: MktQuizValue] {
        var out: [String: MktQuizValue] = [:]
        for (k, v) in quizSingle where !v.isEmpty { out[k] = .single(v) }
        for (k, v) in quizMulti where !v.isEmpty { out[k] = .multi(Array(v)) }
        return out
    }

    func submit() async {
        busy = true
        defer { busy = false }
        var input = MarketplaceAPI.ApplicationInput(
            requestedRole: role,
            businessName: businessName.trimmingCharacters(in: .whitespacesAndNewlines),
            contactPhone: phone.trimmingCharacters(in: .whitespacesAndNewlines),
            city: city.trimmingCharacters(in: .whitespacesAndNewlines),
            reason: reason.trimmingCharacters(in: .whitespacesAndNewlines),
            acceptedRules: accepted
        )
        if isVolunteer {
            input.heardAboutUs = heardAbout.trimmingCharacters(in: .whitespacesAndNewlines)
            input.volunteeredBefore = volunteeredBefore
            input.previousExperience = volunteeredBefore
                ? previousExp.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            input.quizAnswers = quizAnswers
            input.resume = resume
        }
        do {
            pending = try await MarketplaceAPI.submitApplication(input)
            submitted = true
            alert = (t("volunteer.applySentTitle", "Заявка отправлена"),
                     t("become.alert.sent.body", "Мы рассмотрим её и пришлём ответ в течение 1–3 дней."))
        } catch {
            alert = (t("become.alert.submitFail.title", "Не удалось отправить"), zjErrorMessage(error))
        }
    }
}

// MARK: - View

/// Стать продавцом / админом приюта / волонтёром — 3-step wizard.
struct BecomeSellerView: View {
    @StateObject private var model: BecomeSellerViewModel
    @EnvironmentObject private var auth: AuthStore
    @State private var showResumePicker = false

    init(role: MktRequestedRole = .seller) {
        let phone: String? = nil
        _model = StateObject(wrappedValue: BecomeSellerViewModel(role: role, prefillPhone: phone))
    }

    private var perks: [MktPerk] {
        switch model.role {
        case .seller: return BecomeContent.sellerPerks
        case .volunteer: return BecomeContent.volunteerPerks
        case .shelterAdmin: return BecomeContent.shelterPerks
        }
    }
    private var rules: [BecomeContent.Rule] {
        model.role == .shelterAdmin
            ? BecomeContent.rulesBase + [BecomeContent.ruleShelterExtra]
            : BecomeContent.rulesBase
    }
    @MainActor private var heroTitle: String {
        switch model.role {
        case .seller: return t("become.hero.seller", "Стать продавцом")
        case .volunteer: return t("home.volunteerTitle", "Стать волонтёром")
        case .shelterAdmin: return t("become.hero.shelterAdmin", "Стать админом приюта")
        }
    }
    @MainActor private var businessLabel: String {
        switch model.role {
        case .seller: return t("become.businessLabel.seller", "Название магазина *")
        case .volunteer: return t("become.businessLabel.volunteer", "Ваше имя или ник *")
        case .shelterAdmin: return t("become.businessLabel.shelter", "Название приюта *")
        }
    }
    @MainActor private var reasonLabel: String {
        model.role == .volunteer
            ? t("become.reasonLabel.volunteer", "Почему вы хотите быть с нами — что мотивирует *")
            : t("become.reasonLabel.business", "О деятельности *")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let pending = model.pending {
                    pendingBanner(pending)
                }
                stepIndicator
                switch model.step {
                case 1: stepPerks
                case 2: stepRules
                default: stepForm
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(heroTitle)
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .task {
            if case let .signedIn(user) = auth.phase, model.phone.isEmpty {
                model.phone = user.phone ?? ""
            }
            await model.loadExisting()
        }
        .fileImporter(isPresented: $showResumePicker,
                      allowedContentTypes: [.pdf,
                                            UTType("com.microsoft.word.doc") ?? .data,
                                            UTType("org.openxmlformats.wordprocessingml.document") ?? .data],
                      allowsMultipleSelection: false) { result in
            if case let .success(urls) = result, let url = urls.first {
                model.attachResume(url: url)
            }
        }
        .alert(model.alert?.title ?? "", isPresented: Binding(
            get: { model.alert != nil },
            set: { if !$0 { model.alert = nil } }
        )) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: {
            Text(model.alert?.message ?? "")
        }
    }

    private func pendingBanner(_ pending: RoleApplication) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "clock.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("become.pending.title", "Заявка на рассмотрении")).font(.subheadline.weight(.heavy))
                Text("\(t("become.pending.bodyPrefix", "Получили заявку «"))\(pending.businessName)\(t("become.pending.bodySuffix", "». Решение в течение 1–3 дней."))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.orange, lineWidth: 2)
        )
        .padding(.bottom, 20)
    }

    private var stepIndicator: some View {
        HStack(spacing: 6) {
            ForEach(1...3, id: \.self) { n in
                ZStack {
                    Circle()
                        .fill(model.step >= n ? Color.mktCoral : Color.clear)
                        .frame(width: 30, height: 30)
                        .overlay(Circle().strokeBorder(model.step >= n ? Color.mktCoral : Color(.separator), lineWidth: 2))
                    Text("\(n)").font(.caption.weight(.heavy))
                        .foregroundStyle(model.step >= n ? .white : .secondary)
                }
                if n < 3 {
                    Rectangle().fill(model.step > n ? Color.mktCoral : Color(.separator))
                        .frame(width: 32, height: 2)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 20)
    }

    // MARK: Step 1

    private var stepPerks: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("become.perks.title", "Что вы получите")).font(.title3.weight(.heavy))
            Text(t("become.perks.subtitle", "После одобрения откроется отдельный кабинет."))
                .font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 8)
            ForEach(perks) { perk in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: perk.icon)
                        .foregroundStyle(Color.mktCoral)
                        .frame(width: 40, height: 40)
                        .background(Color.mktCoral.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t(perk.titleKey, perk.titleRu)).font(.subheadline.weight(.heavy))
                        Text(t(perk.bodyKey, perk.bodyRu)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            primaryButton(t("become.next", "Дальше →")) { model.step = 2 }
                .padding(.top, 8)
        }
    }

    // MARK: Step 2

    private var stepRules: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("become.rules.title", "Правила платформы")).font(.title3.weight(.heavy))
            Text(t("become.rules.subtitle", "Нарушение правил → блокировка."))
                .font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 8)
            ForEach(Array(rules.enumerated()), id: \.offset) { i, rule in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(i + 1)").font(.caption.weight(.black)).foregroundStyle(Color.mktCoral)
                        .frame(width: 24, height: 24)
                        .background(Color.mktCoral.opacity(0.13), in: Circle())
                    Text(t(rule.key, rule.ru)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                secondaryButton(t("become.back", "← Назад")) { model.step = 1 }
                primaryButton(t("become.rules.next", "Понятно, дальше →")) { model.step = 3 }
            }
            .padding(.top, 8)
        }
    }

    // MARK: Step 3

    private var stepForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("become.form.title", "Заявка")).font(.title3.weight(.heavy))
            Text(t("become.form.subtitle", "Несколько полей — рассмотрим в течение 1–3 дней."))
                .font(.subheadline).foregroundStyle(.secondary)

            labeled(businessLabel) {
                TextField("", text: $model.businessName).textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 8) {
                labeled(t("create.cityLabel", "Город")) {
                    TextField("", text: $model.city).textFieldStyle(.roundedBorder)
                }
                labeled(t("become.phone", "Телефон")) {
                    TextField("+998…", text: $model.phone)
                        .keyboardType(.phonePad).textFieldStyle(.roundedBorder)
                }
            }
            labeled(reasonLabel) {
                TextEditor(text: $model.reason)
                    .frame(minHeight: 110).padding(4)
                    .background(Color(.secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if model.isVolunteer { volunteerExtras }

            Button {
                model.accepted.toggle()
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    checkbox(model.accepted)
                    Text(t("become.acceptRules", "Я прочитал(а) правила платформы и подтверждаю, что буду их соблюдать."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                secondaryButton(t("become.back", "← Назад")) { model.step = 2 }
                Button {
                    Task { await model.submit() }
                } label: {
                    Group {
                        if model.busy { ProgressView().tint(.white) }
                        else { Text(model.pending != nil ? t("become.alreadySent", "Заявка уже отправлена") : t("volunteer.applySheetSubmit", "Отправить заявку")).font(.headline) }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 16)
                    .foregroundStyle(.white)
                    .background(model.pending != nil ? Color.gray : Color.mktCoral,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(model.busy || model.pending != nil)
            }
            .padding(.top, 4)
        }
    }

    private var volunteerExtras: some View {
        VStack(alignment: .leading, spacing: 12) {
            labeled(t("become.heardAbout.label", "Откуда узнали о Zoojoy *")) {
                TextField(t("become.heardAbout.placeholder", "Instagram, Telegram, друг, поиск в Google"), text: $model.heardAbout)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    model.volunteeredBefore.toggle()
                } label: {
                    HStack(spacing: 8) {
                        checkbox(model.volunteeredBefore)
                        Text(t("become.volunteeredBefore", "Был опыт волонтёрства")).font(.subheadline.weight(.bold))
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                if model.volunteeredBefore {
                    TextEditor(text: $model.previousExp)
                        .frame(minHeight: 80).padding(4)
                        .background(Color(.tertiarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            labeled(t("become.resume.label", "Резюме (PDF / DOC / DOCX, ≤5 МБ) *")) {
                Button {
                    showResumePicker = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: model.resumeName != nil ? "doc.text.fill" : "icloud.and.arrow.up")
                            .foregroundStyle(Color.mktCoral)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.resumeName ?? t("become.resume.pick", "Выбрать файл"))
                                .font(.subheadline.weight(.bold)).lineLimit(1)
                            if model.resumeName == nil {
                                Text(t("become.resume.types", "PDF, DOC или DOCX")).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if model.resumeName != nil {
                            Button {
                                model.resume = nil; model.resumeName = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.mktCoral.opacity(0.6),
                                          style: StrokeStyle(lineWidth: 2, dash: [5]))
                    )
                }
                .buttonStyle(.plain)
            }

            volunteerQuizBlock
        }
    }

    private var volunteerQuizBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("become.quiz.title", "Анкета волонтёра")).font(.subheadline.weight(.heavy))
                .foregroundStyle(Color.green)
            Text(t("become.quiz.subtitle", "Поможет нам подобрать вам подходящие задачи."))
                .font(.caption2).foregroundStyle(.secondary)
            ForEach(BecomeContent.volunteerQuiz) { q in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(t(q.labelKey, q.labelRu)) *").font(.caption.weight(.bold))
                    switch q.kind {
                    case .single:
                        quizChips(q, multi: false)
                    case .multi:
                        quizChips(q, multi: true)
                    case .text:
                        TextEditor(text: Binding(
                            get: { model.quizSingle[q.key] ?? "" },
                            set: { model.quizSingle[q.key] = $0 }
                        ))
                        .frame(minHeight: 70).padding(4)
                        .background(Color(.tertiarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.green.opacity(0.5), lineWidth: 2)
        )
    }

    private func quizChips(_ q: MktQuizQuestion, multi: Bool) -> some View {
        WrapLayout(spacing: 6) {
            ForEach(q.options, id: \.value) { opt in
                let active = multi
                    ? (model.quizMulti[q.key]?.contains(opt.value) ?? false)
                    : (model.quizSingle[q.key] == opt.value)
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        if multi {
                            var set = model.quizMulti[q.key] ?? []
                            if set.contains(opt.value) { set.remove(opt.value) } else { set.insert(opt.value) }
                            model.quizMulti[q.key] = set
                        } else {
                            model.quizSingle[q.key] = opt.value
                        }
                    }
                } label: {
                    Text(t(opt.labelKey, opt.labelRu))
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .foregroundStyle(active ? .white : .primary)
                        .background(active ? Color.green : Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Reusable bits

    private func labeled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func checkbox(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(on ? Color.mktCoral : Color.clear)
            .frame(width: 22, height: 22)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(on ? Color.mktCoral : Color(.separator), lineWidth: 2))
            .overlay(on ? Image(systemName: "checkmark").font(.caption2.weight(.black)).foregroundStyle(.white) : nil)
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 16)
                .background(Color.mktCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(.primary)
                .padding(.horizontal, 20).padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.mktCoral.opacity(0.4), lineWidth: 1)
                )
        }
    }
}
