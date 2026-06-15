import SwiftUI
import UniformTypeIdentifiers

// MARK: - Static content (mirrors the RN constant tables)

struct MktPerk: Identifiable {
    let icon: String
    let title: String
    let body: String
    var id: String { title }
}

struct MktQuizQuestion: Identifiable {
    enum Kind { case single, multi, text }
    let key: String
    let label: String
    let kind: Kind
    let options: [(value: String, label: String)]
    var id: String { key }

    init(_ key: String, _ label: String, _ kind: Kind,
         _ options: [(value: String, label: String)] = []) {
        self.key = key; self.label = label; self.kind = kind; self.options = options
    }
}

enum BecomeContent {
    static let sellerPerks: [MktPerk] = [
        .init(icon: "square.grid.2x2", title: "CRM-кабинет", body: "Обзор продаж, активные чаты, статистика."),
        .init(icon: "shippingbox", title: "Управление товарами", body: "Добавляйте и редактируйте карточки одной кнопкой."),
        .init(icon: "message", title: "Чаты с покупателями", body: "Все запросы покупателей — в одном месте."),
        .init(icon: "chart.bar", title: "Аналитика", body: "Просмотры, переходы, конверсии — обновляются ежедневно."),
        .init(icon: "iphone", title: "Мобильный доступ", body: "Работайте из приложения Zoojoy."),
        .init(icon: "shield", title: "Защита бренда", body: "Зелёная галочка верификации после первой модерации."),
    ]
    static let shelterPerks: [MktPerk] = [
        .init(icon: "square.grid.2x2", title: "Кабинет приюта", body: "Управление страницей, услугами и животными."),
        .init(icon: "heart", title: "Заявки на усыновление", body: "Карточки животных собирают заявки автоматически."),
        .init(icon: "message", title: "Чаты с волонтёрами", body: "Запросы на помощь, корм, волонтёрство."),
        .init(icon: "person.3", title: "Витрина для аудитории", body: "Приют отображается на главной и в разделе «Приюты»."),
        .init(icon: "iphone", title: "Мобильный доступ", body: "Управляйте приютом из приложения."),
        .init(icon: "shield", title: "Прозрачность", body: "Верификация = больше доверия и пожертвований."),
    ]
    static let volunteerPerks: [MktPerk] = [
        .init(icon: "heart", title: "Прямая помощь", body: "Приюты получают ваш контакт для срочных задач: транспорт, передержка, корм."),
        .init(icon: "person.3", title: "Сообщество", body: "Доступ к закрытому чату волонтёров и совместным акциям."),
        .init(icon: "shield", title: "Бейдж волонтёра", body: "Зелёный бейдж в профиле — приюты быстрее доверяют опытным."),
        .init(icon: "iphone", title: "Уведомления", body: "Push о срочных задачах в вашем городе — отвечайте, когда можете."),
        .init(icon: "square.grid.2x2", title: "Учёт активности", body: "История помощи: какому приюту, что сделано, благодарности."),
        .init(icon: "message", title: "Без обязательств", body: "Помогаете тогда, когда можете. Никаких подписок."),
    ]

    static let rulesBase = [
        "Только реальные товары и услуги. Запрещено публиковать поддельные, опасные или несуществующие.",
        "Никаких рецептурных лекарств и средств жестокого обращения. Запрещены товары, противоречащие законам РУз.",
        "Цена в карточке должна совпадать с реальной. Скрытые комиссии в чате запрещены.",
        "Отвечайте не позже чем через 24 часа. Грубость и обман — основание для блокировки.",
        "Платёжные системы появятся позже. Сейчас оплата и доставка обсуждаются в чате.",
        "Защита животных — приоритет. Запрещены жестокие методы.",
        "Каждый товар может быть проверен модератором. Подозрительные карточки скрываются.",
    ]
    static let ruleShelterExtra = "Прозрачность приюта. Если собираете пожертвования — публикуйте отчёты. Подделка статуса «приют» при коммерции — блокировка."

    static let volunteerQuiz: [MktQuizQuestion] = [
        .init("weekly_hours", "Сколько часов в неделю готовы посвящать?", .single, [
            ("1_3", "1–3 часа"), ("4_7", "4–7 часов"),
            ("8_plus", "8 и больше"), ("flexible", "Зависит от ситуации"),
        ]),
        .init("experience_level", "Какой у вас опыт с животными?", .single, [
            ("own_pets", "Свои питомцы"), ("family_pets", "У семьи / друзей"),
            ("shelter", "Уже работал(а) в приюте"), ("none", "Опыта почти нет"),
        ]),
        .init("preferred_tasks", "Какие задачи ближе всего? (можно несколько)", .multi, [
            ("care", "Уход в приюте"), ("walks", "Прогулки"),
            ("transport", "Транспортировка"), ("photo", "Фото / контент"),
            ("fundraising", "Сбор средств"), ("vet_assist", "Помощь в ветклинике"),
            ("foster", "Передержка дома"),
        ]),
        .init("scenario", "Вы нашли травмированное животное на улице. Что делаете?", .text),
        .init("flexibility", "Как реагируете, если приют просит срочно помочь, а у вас планы?", .text),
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
            alert = ("Не удалось прочитать файл", "Попробуйте другой документ.")
            return
        }
        if data.count > 5 * 1024 * 1024 {
            alert = ("Файл слишком большой", "Максимум 5 МБ.")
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
            alert = ("Заявка отправлена", "Мы рассмотрим её и пришлём ответ в течение 1–3 дней.")
        } catch {
            alert = ("Не удалось отправить", zjErrorMessage(error))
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
    private var rules: [String] {
        model.role == .shelterAdmin
            ? BecomeContent.rulesBase + [BecomeContent.ruleShelterExtra]
            : BecomeContent.rulesBase
    }
    private var heroTitle: String {
        switch model.role {
        case .seller: return "Стать продавцом"
        case .volunteer: return "Стать волонтёром"
        case .shelterAdmin: return "Стать админом приюта"
        }
    }
    private var businessLabel: String {
        switch model.role {
        case .seller: return "Название магазина *"
        case .volunteer: return "Ваше имя или ник *"
        case .shelterAdmin: return "Название приюта *"
        }
    }
    private var reasonLabel: String {
        model.role == .volunteer
            ? "Почему вы хотите быть с нами — что мотивирует *"
            : "О деятельности *"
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
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.alert?.message ?? "")
        }
    }

    private func pendingBanner(_ pending: RoleApplication) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "clock.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Заявка на рассмотрении").font(.subheadline.weight(.heavy))
                Text("Получили заявку «\(pending.businessName)». Решение в течение 1–3 дней.")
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
            Text("Что вы получите").font(.title3.weight(.heavy))
            Text("После одобрения откроется отдельный кабинет.")
                .font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 8)
            ForEach(perks) { perk in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: perk.icon)
                        .foregroundStyle(Color.mktCoral)
                        .frame(width: 40, height: 40)
                        .background(Color.mktCoral.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(perk.title).font(.subheadline.weight(.heavy))
                        Text(perk.body).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            primaryButton("Дальше →") { model.step = 2 }
                .padding(.top, 8)
        }
    }

    // MARK: Step 2

    private var stepRules: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Правила платформы").font(.title3.weight(.heavy))
            Text("Нарушение правил → блокировка.")
                .font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 8)
            ForEach(Array(rules.enumerated()), id: \.offset) { i, rule in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(i + 1)").font(.caption.weight(.black)).foregroundStyle(Color.mktCoral)
                        .frame(width: 24, height: 24)
                        .background(Color.mktCoral.opacity(0.13), in: Circle())
                    Text(rule).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                secondaryButton("← Назад") { model.step = 1 }
                primaryButton("Понятно, дальше →") { model.step = 3 }
            }
            .padding(.top, 8)
        }
    }

    // MARK: Step 3

    private var stepForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Заявка").font(.title3.weight(.heavy))
            Text("Несколько полей — рассмотрим в течение 1–3 дней.")
                .font(.subheadline).foregroundStyle(.secondary)

            labeled(businessLabel) {
                TextField("", text: $model.businessName).textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 8) {
                labeled("Город") {
                    TextField("", text: $model.city).textFieldStyle(.roundedBorder)
                }
                labeled("Телефон") {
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
                    Text("Я прочитал(а) правила платформы и подтверждаю, что буду их соблюдать.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                secondaryButton("← Назад") { model.step = 2 }
                Button {
                    Task { await model.submit() }
                } label: {
                    Group {
                        if model.busy { ProgressView().tint(.white) }
                        else { Text(model.pending != nil ? "Заявка уже отправлена" : "Отправить заявку").font(.headline) }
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
            labeled("Откуда узнали о Zoojoy *") {
                TextField("Instagram, Telegram, друг, поиск в Google", text: $model.heardAbout)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    model.volunteeredBefore.toggle()
                } label: {
                    HStack(spacing: 8) {
                        checkbox(model.volunteeredBefore)
                        Text("Был опыт волонтёрства").font(.subheadline.weight(.bold))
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

            labeled("Резюме (PDF / DOC / DOCX, ≤5 МБ) *") {
                Button {
                    showResumePicker = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: model.resumeName != nil ? "doc.text.fill" : "icloud.and.arrow.up")
                            .foregroundStyle(Color.mktCoral)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.resumeName ?? "Выбрать файл")
                                .font(.subheadline.weight(.bold)).lineLimit(1)
                            if model.resumeName == nil {
                                Text("PDF, DOC или DOCX").font(.caption2).foregroundStyle(.secondary)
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
            Text("Анкета волонтёра").font(.subheadline.weight(.heavy))
                .foregroundStyle(Color.green)
            Text("Поможет нам подобрать вам подходящие задачи.")
                .font(.caption2).foregroundStyle(.secondary)
            ForEach(BecomeContent.volunteerQuiz) { q in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(q.label) *").font(.caption.weight(.bold))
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
                    Text(opt.label)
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
