import SwiftUI

@MainActor
final class MissionViewModel: ObservableObject {
    let missionId: Int

    @Published var mission: Mission?
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var busy = false
    @Published var applySent = false
    @Published var completedMessage: String?

    init(missionId: Int) { self.missionId = missionId }

    private var cacheKey: String { "mission.\(missionId)" }

    /// Synchronous cached read for instant paint on appear.
    func primeFromCache() {
        if mission == nil, let cached: Mission = ResponseCache.shared.object(for: cacheKey) {
            mission = cached
        }
    }

    func load() async {
        loading = true
        error = nil
        primeFromCache()
        do {
            mission = try await VolunteerAPI.getMission(id: missionId, cacheKey: cacheKey)
        } catch {
            if mission == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func apply(message: String) async {
        guard let m = mission else { return }
        let snapshot = m
        actionError = nil
        var optimistic = m
        optimistic.hasApplied = true
        optimistic.applicationsCount += 1
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            mission = optimistic
            applySent = true
        }
        do {
            _ = try await VolunteerAPI.applyToMission(missionId: missionId,
                                                      message: message.trimmingCharacters(in: .whitespaces))
            await load()
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                mission = snapshot
                applySent = false
            }
            actionError = zjErrorMessage(error)
        }
    }

    func withdraw() async {
        guard let m = mission else { return }
        let snapshot = m
        actionError = nil
        var optimistic = m
        optimistic.hasApplied = false
        optimistic.applicationsCount = max(0, optimistic.applicationsCount - 1)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            mission = optimistic
        }
        do {
            try await VolunteerAPI.withdrawApplication(missionId: missionId)
            await load()
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                mission = snapshot
            }
            actionError = zjErrorMessage(error)
        }
    }

    func complete() async {
        guard let m = mission else { return }
        let snapshot = m
        actionError = nil
        var optimistic = m
        optimistic.status = .done
        optimistic.statusLabel = MissionStatus.done.label
        let who = optimistic.assignedTo?.name ?? t("volunteer.volunteerFallback", "волонтёр")
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            mission = optimistic
            completedMessage = t("volunteer.missionClosedInlinePrefix", "Миссия закрыта. Спасибо, ") + who + "!"
        }
        do {
            _ = try await VolunteerAPI.completeMission(missionId: missionId)
            await load()
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                mission = snapshot
                completedMessage = nil
            }
            actionError = zjErrorMessage(error)
        }
    }
}

/// Mission detail: cover, badges, description, contact, owner actions and
/// the apply / withdraw sticky CTA. Public entry point, addressed by id.
struct MissionView: View {
    let id: Int
    @StateObject private var model: MissionViewModel
    @State private var showApply = false
    @State private var applyMsg = ""
    @State private var showCompleteConfirm = false

    init(id: Int) {
        self.id = id
        _model = StateObject(wrappedValue: MissionViewModel(missionId: id))
    }

    var body: some View {
        Group {
            if model.loading && model.mission == nil {
                MissionDetailSkeleton()
            } else if let error = model.error, model.mission == nil {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if let mission = model.mission {
                detail(mission)
            }
        }
        .navigationTitle(t("volunteer.detailTitle", "Миссия"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showApply) { applySheet }
        .alert(t("volunteer.completeAskTitle", "Завершить миссию?"), isPresented: $showCompleteConfirm) {
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
            Button(t("volunteer.complete", "Завершить"), role: .destructive) { Task { await model.complete() } }
        } message: {
            if let who = model.mission?.assignedTo?.name {
                Text(t("volunteer.completeMsgAssignedPrefix", "Назначен(а): ") + who + t("volunteer.completeMsgAssignedSuffix", ". Миссия будет закрыта."))
            } else {
                Text(t("volunteer.completeMsgGeneric", "Миссия будет помечена как завершённая."))
            }
        }
        .alert(t("volunteer.applySentInlineTitle", "Отклик отправлен"), isPresented: $model.applySent) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: { Text(t("volunteer.applySentInlineBody", "Организатор миссии увидит ваш отклик.")) }
        .alert(t("publicProfile.done", "Готово"), isPresented: Binding(
            get: { model.completedMessage != nil }, set: { if !$0 { model.completedMessage = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.completedMessage ?? "") }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
        .task {
            model.primeFromCache()
            if model.mission == nil { await model.load() }
        }
    }

    // MARK: Detail

    private func detail(_ mission: Mission) -> some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    cover(mission)
                    titleBlock(mission)

                    VStack(alignment: .leading, spacing: 6) {
                        VolSectionLabel(text: t("volunteer.descLabel", "Описание"), systemImage: "doc.text")
                        Text(mission.description).font(.system(size: 15)).lineSpacing(4)
                    }

                    if let by = mission.createdBy { postedBy(by) }
                    linkedEntities(mission)
                    if !mission.externalUrl.isEmpty { externalLink(mission) }
                    contact(mission)
                    if mission.canEdit { ownerActions(mission) }
                }
                .padding(16)
                .padding(.bottom, 90)
            }
            ctaBar(mission)
        }
    }

    @ViewBuilder private func cover(_ mission: Mission) -> some View {
        if let url = mission.coverURL {
            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
                mission.kind.tint.opacity(0.2)
            }
            .frame(height: 200)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        } else {
            ZStack {
                LinearGradient(colors: [mission.kind.tint.opacity(0.2), mission.kind.tint.opacity(0.06)],
                               startPoint: .top, endPoint: .bottom)
                VStack(spacing: 8) {
                    Image(systemName: mission.kind.icon).font(.system(size: 48)).foregroundStyle(mission.kind.tint)
                    Text(mission.kind.label).font(.system(size: 15, weight: .black)).foregroundStyle(mission.kind.tint)
                }
            }
            .frame(height: 160)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private func titleBlock(_ mission: Mission) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                VolBadge(text: mission.kind.label.uppercased(), tint: mission.kind.tint, systemImage: mission.kind.icon)
                if mission.urgency == .high { VolBadge(text: t("volunteer.badgeUrgent", "СРОЧНО"), tint: mission.urgency.tint, solid: true) }
                if mission.isFeatured {
                    VolBadge(text: t("volunteer.fromZoojoy", "ОТ ZOOJOY"), tint: Color(red: 1.0, green: 0.72, blue: 0.30), systemImage: "star.fill", solid: true)
                }
            }
            Text(mission.title).font(.system(size: 22, weight: .black)).fixedSize(horizontal: false, vertical: true)

            FlowLayout(spacing: 8) {
                if !mission.city.isEmpty { metaPill(icon: "mappin.and.ellipse", text: mission.city) }
                if let d = volParseDate(mission.deadline) { metaPill(icon: "clock", text: t("volunteer.byDatePrefix", "до ") + d.volDayMonth) }
                metaPill(icon: "person.2.fill",
                         text: "\(mission.applicationsCount) " + pluralRu(mission.applicationsCount,
                                                                            t("volunteer.pl.appOne", "отклик"),
                                                                            t("volunteer.pl.appFew", "отклика"),
                                                                            t("volunteer.pl.appMany", "откликов")))
            }

            if !mission.rewardText.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "gift.fill").foregroundStyle(Color(red: 0.69, green: 0.47, blue: 0.0))
                    Text(mission.rewardText).font(.system(size: 14, weight: .bold)).foregroundStyle(Color(red: 0.48, green: 0.33, blue: 0.0))
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Color(red: 1.0, green: 0.96, blue: 0.88), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color(red: 1.0, green: 0.91, blue: 0.69), lineWidth: 1))
            }
        }
    }

    private func metaPill(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(volCoral)
            Text(text).font(.system(size: 12, weight: .bold))
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(volCoral.opacity(0.10), in: Capsule())
    }

    private func postedBy(_ by: MissionUserMini) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VolSectionLabel(text: t("volunteer.postedBy", "Опубликовал"), systemImage: "person")
            HStack(spacing: 12) {
                VolUserAvatar(user: by)
                VStack(alignment: .leading, spacing: 1) {
                    Text(by.name).font(.system(size: 15, weight: .black))
                    Text("@\(by.username)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private func linkedEntities(_ mission: Mission) -> some View {
        if mission.animalSlug != nil || mission.shelterSlug != nil {
            VStack(alignment: .leading, spacing: 8) {
                VolSectionLabel(text: t("volunteer.linkedWith", "Связано с"), systemImage: "link")
                if let animalSlug = mission.animalSlug {
                    NavigationLink {
                        AnimalDetailView(slug: animalSlug)
                    } label: {
                        linkedCard(icon: "pawprint.fill", tint: volCoral,
                                   text: mission.animalTitle ?? t("home.fabNew", "Объявление"))
                    }.buttonStyle(.plain)
                }
                if let shelterSlug = mission.shelterSlug {
                    NavigationLink {
                        ShelterView(slug: shelterSlug)
                    } label: {
                        linkedCard(icon: "house.fill", tint: Color(red: 0.49, green: 0.36, blue: 0.99),
                                   text: mission.shelterName ?? t("volunteer.shelterFallback", "Приют"))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func linkedCard(icon: String, tint: Color, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).font(.system(size: 15, weight: .black)).foregroundStyle(.primary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(volCoral.opacity(0.12), lineWidth: 1))
    }

    @ViewBuilder private func externalLink(_ mission: Mission) -> some View {
        let isSocial = mission.kind == .socialFollow
        VStack(alignment: .leading, spacing: 8) {
            VolSectionLabel(text: isSocial ? t("volunteer.subscribeSection", "Подписаться") : t("volunteer.linkSection", "Ссылка"),
                            systemImage: isSocial ? "paperplane.fill" : "arrow.up.right.square")
            if let url = URL(string: mission.externalUrl) {
                Link(destination: url) {
                    HStack(spacing: 8) {
                        Image(systemName: "paperplane.fill").foregroundStyle(.white)
                        Text(mission.externalUrl.replacingOccurrences(of: "https://", with: "")
                                .replacingOccurrences(of: "http://", with: "").prefix(40).description)
                            .font(.system(size: 14, weight: .black)).foregroundStyle(.white).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(14)
                    .background(Color(red: 0.13, green: 0.62, blue: 0.85), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    @ViewBuilder private func contact(_ mission: Mission) -> some View {
        if !mission.contactTelegram.isEmpty || !mission.contactPhone.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                VolSectionLabel(text: t("volunteer.contactsSection", "Контакты"), systemImage: "phone")
                HStack(spacing: 8) {
                    if !mission.contactTelegram.isEmpty {
                        let handle = mission.contactTelegram.replacingOccurrences(of: "@", with: "")
                        if let url = URL(string: "https://t.me/\(handle)") {
                            Link(destination: url) {
                                contactButton(icon: "paperplane.fill", text: "Telegram",
                                               tint: Color(red: 0.13, green: 0.62, blue: 0.85))
                            }
                        }
                    }
                    if !mission.contactPhone.isEmpty {
                        if let url = URL(string: "tel:\(mission.contactPhone.replacingOccurrences(of: " ", with: ""))") {
                            Link(destination: url) {
                                contactButton(icon: "phone.fill", text: t("volunteer.call", "Позвонить"),
                                               tint: Color(red: 0.06, green: 0.73, blue: 0.51))
                            }
                        }
                    }
                }
            }
        }
    }

    private func contactButton(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text).font(.system(size: 14, weight: .black))
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(tint.opacity(0.3), lineWidth: 1))
    }

    private func ownerActions(_ mission: Mission) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VolSectionLabel(text: t("volunteer.manage", "Управление"), systemImage: "gearshape")
            HStack(spacing: 8) {
                NavigationLink {
                    MissionApplicationsView(missionId: mission.id)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "person.2.fill")
                        Text(t("volunteer.repliesCount", "Отклики") + " (\(mission.applicationsCount))").font(.system(size: 14, weight: .black))
                    }
                    .foregroundStyle(volCoral)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(volCoral.opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(.plain)

                if mission.status == .assigned {
                    Button { showCompleteConfirm = true } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                            Text(t("volunteer.complete", "Завершить")).font(.system(size: 14, weight: .black))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .background(Color(red: 0.06, green: 0.73, blue: 0.51), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.busy)
                }
            }
        }
    }

    // MARK: Sticky CTA

    @ViewBuilder private func ctaBar(_ mission: Mission) -> some View {
        Group {
            if mission.status != .open && mission.status != .assigned {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(red: 0.06, green: 0.73, blue: 0.51))
                    Text(mission.status.label).font(.system(size: 15, weight: .black))
                        .foregroundStyle(Color(red: 0.06, green: 0.73, blue: 0.51))
                }
                .frame(maxWidth: .infinity)
            } else if mission.hasApplied {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark").foregroundStyle(Color(red: 0.06, green: 0.73, blue: 0.51))
                    Text(t("volunteer.applySentInlineTitle", "Отклик отправлен")).font(.system(size: 15, weight: .black))
                        .foregroundStyle(Color(red: 0.06, green: 0.73, blue: 0.51))
                    Spacer(minLength: 8)
                    Button(t("volunteer.withdraw", "Отозвать")) { Task { await model.withdraw() } }
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .disabled(model.busy)
                }
            } else {
                Button {
                    applyMsg = ""
                    showApply = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "paperplane.fill")
                        Text(t("volunteer.apply", "Откликнуться")).font(.system(size: 15, weight: .black))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(volCoral, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
            }
        }
        .padding(14)
        .background(.regularMaterial)
        .overlay(Divider(), alignment: .top)
    }

    // MARK: Apply sheet

    private var applySheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(t("volunteer.applySheetTitle", "Откликнуться на миссию")).font(.system(size: 20, weight: .black))
                Text(t("volunteer.applySheetInlineSub", "Напишите пару слов организатору — это необязательно."))
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                TextField(t("volunteer.applySheetGreetPlaceholder", "Здравствуйте! Готов(а) помочь…"), text: $applyMsg, axis: .vertical)
                    .lineLimit(4...8)
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Button {
                    Task {
                        await model.apply(message: applyMsg)
                        showApply = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        if model.busy { ProgressView().tint(.white) }
                        else { Image(systemName: "paperplane.fill"); Text(t("volunteer.applySheetSendReply", "Отправить отклик")).font(.system(size: 15, weight: .black)) }
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(volCoral, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                Spacer()
            }
            .padding(20)
            .dismissKeyboardOnTap()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("common.close", "Закрыть")) { showApply = false }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Cold-load placeholder for the mission detail: cover → badges → title →
/// meta pills → description → posted-by row, then a sticky CTA bar.
private struct MissionDetailSkeleton: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SkeletonBar(width: nil, height: 200, cornerRadius: 22)
                    HStack(spacing: 6) {
                        SkeletonBar(width: 84, height: 22, cornerRadius: 11)
                        SkeletonBar(width: 64, height: 22, cornerRadius: 11)
                    }
                    SkeletonBar(width: 240, height: 24, cornerRadius: 8)
                    HStack(spacing: 8) {
                        SkeletonBar(width: 90, height: 26, cornerRadius: 13)
                        SkeletonBar(width: 110, height: 26, cornerRadius: 13)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBar(width: 130, height: 13)
                        SkeletonBar(width: nil, height: 14)
                        SkeletonBar(width: nil, height: 14)
                        SkeletonBar(width: 200, height: 14)
                    }
                    HStack(spacing: 12) {
                        Circle().fill(Color(.systemGray5)).frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 6) {
                            SkeletonBar(width: 140, height: 14)
                            SkeletonBar(width: 90, height: 11)
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 90)
            }
            .shimmering()

            SkeletonBar(width: nil, height: 48, cornerRadius: 16)
                .padding(14)
                .background(.regularMaterial)
                .overlay(Divider(), alignment: .top)
                .shimmering()
        }
    }
}
