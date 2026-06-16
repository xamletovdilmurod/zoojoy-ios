import SwiftUI
import PhotosUI

@MainActor
final class AdoptionDealViewModel: ObservableObject {
    @Published var detail: AdoptionDealDetail?
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var info: String?
    @Published var busy = false

    @Published var videoItem: PhotosPickerItem?

    let dealId: Int
    init(dealId: Int) { self.dealId = dealId }

    private var cacheKey: String { "adoption.deal.\(dealId)" }

    func load() async {
        loading = true; error = nil
        if detail == nil, let cached: AdoptionDealDetail = ResponseCache.shared.object(for: cacheKey) {
            detail = cached
        }
        do {
            detail = try await APIClient.shared.requestObjectCached(
                "adoption-deals/\(dealId)/", cacheKey: cacheKey)
        } catch { if detail == nil { self.error = zjErrorMessage(error) } }
        loading = false
    }

    func fileConcern(_ reason: String) async {
        guard var d = detail else { return }
        let snapshot = d
        let optimistic = AdoptionConcern(id: -Int(Date().timeIntervalSince1970),
                                         reason: reason, createdAt: Date())
        d.concerns.append(optimistic)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { detail = d }
        do {
            _ = try await AnimalsAPI.fileAdoptionConcern(dealId: dealId, reason: reason)
            await load()
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { detail = snapshot }
            actionError = zjErrorMessage(error)
        }
    }

    func vacation(_ days: Int) async {
        guard var d = detail else { return }
        let snapshot = d
        d.deal.isOnVacation = true
        d.deal.vacationUsed = true
        d.deal.vacationUntil = Calendar.current.date(byAdding: .day, value: days, to: Date())
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { detail = d }
        do {
            _ = try await AnimalsAPI.requestAdoptionVacation(dealId: dealId, days: days)
            await load()
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { detail = snapshot }
            actionError = zjErrorMessage(error)
        }
    }

    func complete() async {
        guard var d = detail else { return }
        let snapshot = d
        d.deal.status = .completed
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { detail = d }
        do {
            let result = try await AnimalsAPI.markAdoptionComplete(dealId: dealId)
            if case .awaiting = result {
                info = t("adoption.deal.completeAwaiting", "Сделка закроется, когда другой участник тоже подтвердит завершение.")
            }
            await load()
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { detail = snapshot }
            actionError = zjErrorMessage(error)
        }
    }

    func submitVideoReport(mode: RecordingMode) async {
        guard let item = videoItem else { return }
        busy = true
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                videoItem = nil
                actionError = t("adoption.deal.videoReadFailed", "Не удалось прочитать видео.")
                busy = false
                return
            }
            _ = try await AnimalsAPI.submitAdoptionReport(
                dealId: dealId,
                .init(videoData: data, mode: mode, isLiveRecorded: false))
            videoItem = nil
            info = mode == .selfie
                ? t("adoption.deal.reportThanksSelfie", "Спасибо, что показали себя вместе с питомцем — это сильный знак доверия.")
                : t("adoption.deal.reportThanks", "Спасибо за отчёт! Следующий через 3 дня.")
            await load()
        } catch {
            videoItem = nil
            actionError = zjErrorMessage(error)
        }
        busy = false
    }
}

/// Adoption deal detail — report timeline + party actions.
struct AdoptionDealView: View {
    @StateObject private var model: AdoptionDealViewModel
    @EnvironmentObject private var auth: AuthStore
    @State private var concernSheet = false
    @State private var reportMode: RecordingMode = .selfie

    init(dealId: Int) {
        _model = StateObject(wrappedValue: AdoptionDealViewModel(dealId: dealId))
    }

    private var myId: Int? {
        if case let .signedIn(user) = auth.phase { return user.id }
        return nil
    }

    var body: some View {
        Group {
            if let d = model.detail {
                content(d)
            } else if model.loading {
                ScrollView { SkeletonList(count: 5, style: .card) }
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                Color.clear
            }
        }
        .navigationTitle(model.detail?.deal.animal.title ?? t("adoption.deal.title", "Сделка"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.detail == nil { await model.load() } }
        .sheet(isPresented: $concernSheet) {
            ConcernComposer { reason in Task { await model.fileConcern(reason) } }
        }
        .onChange(of: model.videoItem) { _, item in
            if item != nil { Task { await model.submitVideoReport(mode: reportMode) } }
        }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
        .alert(t("adoption.deal.doneTitle", "Готово 🎉"), isPresented: Binding(
            get: { model.info != nil }, set: { if !$0 { model.info = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.info ?? "") }
    }

    @ViewBuilder
    private func content(_ d: AdoptionDealDetail) -> some View {
        let deal = d.deal
        let isReceiver = myId == deal.receiver.id
        let isGiver = myId == deal.giver.id
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                tierBanner(deal, isReceiver: isReceiver)
                dealCard(deal)

                Text(t("adoption.deal.videoReportsSection", "ВИДЕО-ОТЧЁТЫ")).font(.caption.bold()).foregroundStyle(.secondary)
                if d.reports.isEmpty {
                    Text(t("adoption.deal.noReports", "Пока нет отчётов")).font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding()
                        .background(Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 16))
                } else {
                    ForEach(d.reports) { report in ReportRow(report: report) }
                }

                if !d.concerns.isEmpty {
                    Text(t("adoption.deal.concernsSection", "ЖАЛОБЫ")).font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(d.concerns) { concern in ConcernRow(concern: concern) }
                }

                if isReceiver && deal.status == .active {
                    receiverActions(deal)
                }
                if isGiver && deal.status == .active {
                    giverActions()
                }
            }
            .padding()
        }
    }

    @ViewBuilder
    private func tierBanner(_ deal: AdoptionDeal, isReceiver: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle().fill(tierColor(deal.penaltyLevel)).frame(width: 12, height: 12)
                Text(deal.penaltyLevel.headline.uppercased())
                    .font(.subheadline.bold()).foregroundStyle(tierColor(deal.penaltyLevel))
            }
            Text(tierExplain(deal, isReceiver: isReceiver)).font(.subheadline)
            if deal.isOnVacation, let until = deal.vacationUntil {
                Label(t("adoption.deal.vacationUntil", "Каникулы до") + " \(until.ruDate)", systemImage: "sun.max")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tierColor(deal.penaltyLevel).opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(tierColor(deal.penaltyLevel).opacity(0.4)))
    }

    @ViewBuilder
    private func dealCard(_ deal: AdoptionDeal) -> some View {
        HStack {
            PetAsyncImage(url: deal.animal.imageURL)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(deal.animal.title).font(.headline)
                Text(t("adoption.deal.transferredOn", "Передан") + " \(deal.startedAt.ruDate)").font(.caption).foregroundStyle(.secondary)
                Text(t("adoption.deal.reportsCount", "Отчётов:") + " \(deal.reportsCount)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func receiverActions(_ deal: AdoptionDeal) -> some View {
        VStack(spacing: 10) {
            VStack(spacing: 6) {
                Picker(t("adoption.deal.cameraPicker", "Камера"), selection: $reportMode) {
                    Text(t("adoption.deal.modeSelfie", "Селфи с питомцем")).tag(RecordingMode.selfie)
                    Text(t("adoption.deal.modePetVideo", "Видео питомца")).tag(RecordingMode.normal)
                }.pickerStyle(.segmented)
                PhotosPicker(selection: $model.videoItem, matching: .videos) {
                    HStack {
                        if model.busy { ProgressView().tint(.white) }
                        else { Label(t("adoption.deal.recordReport", "Записать отчёт"), systemImage: "video") }
                    }
                    .font(.headline).frame(maxWidth: .infinity).padding()
                    .background(.tint, in: RoundedRectangle(cornerRadius: 16))
                    .foregroundStyle(.white)
                }.disabled(model.busy)
            }
            if !deal.vacationUsed {
                Menu {
                    Button(t("adoption.deal.days3", "3 дня")) { Task { await model.vacation(3) } }
                    Button(t("adoption.deal.days7", "7 дней")) { Task { await model.vacation(7) } }
                    Button(t("adoption.deal.days14", "14 дней")) { Task { await model.vacation(14) } }
                } label: {
                    actionRow(t("adoption.deal.requestVacation", "Запросить каникулы"),
                              subtitle: t("adoption.deal.requestVacationSub", "Поставить отчёты на паузу — раз за сделку, до 14 дней"),
                              systemImage: "sun.max", tint: .orange)
                }
            }
            Button { Task { await model.complete() } } label: {
                actionRow(t("adoption.deal.closeDeal", "Закрыть сделку"),
                          subtitle: t("adoption.deal.closeDealSub", "Договорились с дарителем, что отчёты больше не нужны"),
                          systemImage: "checkmark.circle", tint: .green)
            }.disabled(model.busy)
        }
    }

    @ViewBuilder
    private func giverActions() -> some View {
        VStack(spacing: 10) {
            Button { concernSheet = true } label: {
                actionRow(t("adoption.deal.fileConcern", "Подать жалобу"),
                          subtitle: t("adoption.deal.fileConcernSub", "Если контакт потерян или с питомцем что-то не так"),
                          systemImage: "flag", tint: .red)
            }
            Button { Task { await model.complete() } } label: {
                actionRow(t("adoption.deal.finishDeal", "Завершить сделку"),
                          subtitle: t("adoption.deal.finishDealSub", "Отчёты больше не нужны. Нужно подтверждение обеих сторон."),
                          systemImage: "checkmark.circle", tint: .green)
            }.disabled(model.busy)
        }
    }

    @ViewBuilder
    private func actionRow(_ title: String, subtitle: String,
                           systemImage: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold()).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    @MainActor
    private func tierExplain(_ deal: AdoptionDeal, isReceiver: Bool) -> String {
        if deal.isOnVacation { return t("adoption.deal.explainVacation", "Сейчас каникулы — отчёты можно не присылать.") }
        let days = deal.daysSinceLastReport
        switch deal.penaltyLevel {
        case .green:
            return isReceiver ? t("adoption.deal.explainGreenReceiver", "Спасибо за регулярные отчёты! Следующий через 3 дня.")
                              : t("adoption.deal.explainGreenGiver", "Усыновитель присылает отчёты вовремя.")
        case .yellow:
            return isReceiver ? t("adoption.deal.explainYellowReceiver", "Прошло") + " \(days) " + t("adoption.deal.daysSinceShort", "дн. с последнего отчёта.") + " " + t("adoption.deal.shootShortVideo", "Снимите короткое видео.")
                              : t("adoption.deal.explainYellowReceiver", "Прошло") + " \(days) " + t("adoption.deal.daysSinceShort", "дн. с последнего отчёта.") + " " + t("adoption.deal.giverReminded", "Усыновитель получил напоминание.")
        case .orange:
            return isReceiver ? t("adoption.deal.explainYellowReceiver", "Прошло") + " \(days) " + t("adoption.deal.daysSeriousReceiver", "дн. — это уже серьёзно. Подайте отчёт сейчас.")
                              : t("adoption.deal.explainYellowReceiver", "Прошло") + " \(days) " + t("adoption.deal.daysNoReportGiver", "дн. без отчёта. Усыновитель временно ограничен.")
        case .red:
            return isReceiver ? t("adoption.deal.explainRedReceiver", "Аккаунт ограничен, пока не подтвердите состояние питомца.")
                              : t("adoption.deal.explainRedGiver", "Контакт с усыновителем потерян. Питомец помечен как «уход неизвестен».")
        }
    }
}

private struct ReportRow: View {
    let report: AdoptionReport
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Color(.secondarySystemBackground)
                Image(systemName: "play.circle").font(.title).foregroundStyle(.pink)
            }
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(report.createdAt.ruDateTime).font(.caption.bold())
                    modeBadge
                }
                aiBadge
                if report.caption.isEmpty {
                    Text(t("adoption.deal.noCaption", "Без подписи")).font(.caption).foregroundStyle(.secondary).italic()
                } else {
                    Text(report.caption).font(.subheadline).lineLimit(3)
                }
            }
            Spacer()
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var modeBadge: some View {
        switch report.recordingMode {
        case .selfie:
            badge(t("adoption.deal.badgeSelfie", "СЕЛФИ С ПИТОМЦЕМ"), systemImage: "person.crop.circle.badge.checkmark", color: .green)
        case .gallery:
            badge(t("adoption.deal.badgeGallery", "ИЗ ГАЛЕРЕИ"), systemImage: "photo", color: .yellow)
        case .normal:
            if report.isLiveRecorded {
                badge(t("adoption.deal.badgeInApp", "СНЯТО В ПРИЛОЖЕНИИ"), systemImage: "video", color: .pink)
            } else {
                badge(t("adoption.deal.badgeGallery", "ИЗ ГАЛЕРЕИ"), systemImage: "photo", color: .yellow)
            }
        }
    }

    @ViewBuilder
    private var aiBadge: some View {
        if report.aiPetVisible != nil && report.aiOwnerVisible != nil {
            let flagged = report.aiSafetyOk == false
            let empty = report.aiPetVisible == false && report.aiOwnerVisible == false
            let allClear = report.aiPetVisible == true && report.aiOwnerVisible == true
                && report.aiSafetyOk != false
            let (label, color): (String, Color) =
                flagged ? (t("adoption.deal.aiRisk", "AI: возможный риск"), .red)
                : empty ? (t("adoption.deal.aiNothing", "AI: ничего не распознал"), .red)
                : allClear ? (t("adoption.deal.aiClear", "AI: проверено · питомец и хозяин видны"), .green)
                : (t("adoption.deal.aiMixed", "AI: смешанный результат"), .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption2.bold()).foregroundStyle(color)
                if !report.aiSummary.isEmpty {
                    Text(report.aiSummary).font(.caption2).foregroundStyle(color).lineLimit(2)
                }
            }
            .padding(6)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func badge(_ text: String, systemImage: String, color: Color) -> some View {
        Label(text, systemImage: systemImage)
            .font(.system(size: 9).bold()).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
    }
}

private struct ConcernRow: View {
    let concern: AdoptionConcern
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(concern.raisedBy.name).font(.caption.bold())
                Text(concern.reason).font(.subheadline)
                Text("\(concern.createdAt.ruDate)\(concern.resolved ? " · " + t("adoption.deal.concernResolved", "решено") : "")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.red.opacity(0.3)))
    }
}

private struct ConcernComposer: View {
    let submit: (String) -> Void
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(t("adoption.deal.concernPlaceholder", "Например: усыновитель не выходит на связь две недели"),
                              text: $text, axis: .vertical).lineLimit(3...8)
                } footer: {
                    Text(t("adoption.deal.concernFooter", "Одна жалоба переводит сделку в «Предупреждение», две и больше — в «Чёрный список»."))
                }
                Section {
                    Button(t("adoption.deal.sendConcern", "Отправить жалобу"), role: .destructive) {
                        submit(text.trimmingCharacters(in: .whitespaces)); dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle(t("adoption.deal.fileConcern", "Подать жалобу"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("common.cancel", "Отмена")) { dismiss() } }
            }
        }
    }
}
