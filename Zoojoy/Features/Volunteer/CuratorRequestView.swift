import SwiftUI

@MainActor
final class CuratorRequestViewModel: ObservableObject {
    let requestId: Int

    @Published var request: CuratorRequest?
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var busy = false

    init(requestId: Int) { self.requestId = requestId }

    /// Synchronous cached read — pluck the row from the cached full list
    /// for instant paint on appear.
    func primeFromCache() {
        if request == nil {
            request = CuratorsAPI.cachedAll().first { $0.id == requestId }
        }
    }

    func load() async {
        loading = true
        error = nil
        primeFromCache()
        do {
            request = try await CuratorsAPI.getCuratorRequest(id: requestId)
        } catch {
            if request == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func assign(as me: CuratorParty) async {
        guard let current = request else { return }
        let snapshot = current
        actionError = nil
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            var optimistic = current
            optimistic.status = .assigned
            optimistic.statusLabel = CuratorStatus.assigned.label
            optimistic.assignedTo = me
            request = optimistic
        }
        do {
            request = try await CuratorsAPI.assignCuratorRequest(id: requestId)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { request = snapshot }
            actionError = zjErrorMessage(error)
        }
    }

    func resolve(note: String) async {
        guard let current = request else { return }
        let snapshot = current
        actionError = nil
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            var optimistic = current
            optimistic.status = .resolved
            optimistic.statusLabel = CuratorStatus.resolved.label
            optimistic.resolutionNote = note
            optimistic.resolvedAt = Date()
            request = optimistic
        }
        do {
            request = try await CuratorsAPI.resolveCuratorRequest(id: requestId, note: note)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { request = snapshot }
            actionError = zjErrorMessage(error)
        }
    }
}

/// Curator request detail with assign / resolve actions. Public entry
/// point, addressed by id.
///
/// `User` exposes only `isStaff`, so curator-eligibility is gated on
/// staff; "Вы куратор" / "Вы автор" tags compare ids against the session.
struct CuratorRequestView: View {
    let id: Int
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var model: CuratorRequestViewModel
    @State private var showResolve = false

    init(id: Int) {
        self.id = id
        _model = StateObject(wrappedValue: CuratorRequestViewModel(requestId: id))
    }

    private var meId: Int? {
        if case let .signedIn(user) = auth.phase, user.id > 0 { return user.id }
        return nil
    }
    private var isStaff: Bool {
        if case let .signedIn(user) = auth.phase { return user.isStaff ?? false }
        return false
    }
    private var meParty: CuratorParty? {
        guard case let .signedIn(user) = auth.phase, user.id > 0 else { return nil }
        return CuratorParty(id: user.id, username: user.username ?? "",
                            displayName: user.displayName ?? user.fullName ?? "",
                            avatarUrl: user.avatarUrl)
    }

    var body: some View {
        Group {
            if model.loading && model.request == nil {
                CuratorRequestSkeleton()
            } else if let error = model.error, model.request == nil {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if let req = model.request {
                detail(req)
            }
        }
        .navigationTitle(model.request.map { "\(t("volunteer.curatorRequestTitle", "Запрос")) #\($0.id)" } ?? t("volunteer.curatorRequestTitle", "Запрос"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showResolve) { resolveSheet }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
        .task {
            model.primeFromCache()
            if model.request == nil { await model.load() }
        }
    }

    private func detail(_ req: CuratorRequest) -> some View {
        let isAssigned = req.assignedTo?.id == meId
        let isMine = req.requester.id == meId
        let canAssign = req.status == .open && isStaff && !model.busy
        let canResolve = (req.status == .open || req.status == .assigned) && (isAssigned || isStaff)

        return ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    card {
                        HStack(spacing: 8) {
                            VolBadge(text: req.reason.label, tint: req.reason.tint)
                            VolBadge(text: req.status.label, tint: req.status.tint)
                        }
                        if let d = req.createdAt {
                            Text("\(t("volunteer.createdAt", "Создано")) \(d.ruDateTime)").font(.caption).foregroundStyle(.secondary).padding(.top, 8)
                        }
                        if isMine || isAssigned {
                            Label(isMine ? t("volunteer.youAreRequester", "Вы автор обращения") : t("volunteer.youAreCurator", "Вы куратор по этому запросу"),
                                  systemImage: "person.crop.circle.badge.checkmark")
                                .font(.caption).foregroundStyle(.secondary).padding(.top, 6)
                        }
                    }

                    section(t("volunteer.descLabel", "Описание")) {
                        card { Text(req.description.isEmpty ? "—" : req.description).font(.system(size: 15)).lineSpacing(4) }
                    }

                    section(t("volunteer.author", "Автор")) { partyCard(req.requester) }

                    if let curator = req.assignedTo {
                        section(t("volunteer.curator", "Куратор")) { partyCard(curator) }
                    }

                    if let shelter = req.shelterDetail {
                        section(t("volunteer.shelterFallback", "Приют")) {
                            shelterLinkCard(shelter)
                        }
                    }

                    if let animal = req.animalDetail {
                        section(t("volunteer.pet", "Питомец")) {
                            animalLinkCard(animal)
                        }
                    }

                    if !req.resolutionNote.isEmpty && (req.status == .resolved || req.status == .closed) {
                        section(t("volunteer.resolution", "Решение")) {
                            card(stroke: Color(red: 0.06, green: 0.73, blue: 0.51).opacity(0.3)) {
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark.circle.fill").font(.caption)
                                        .foregroundStyle(Color(red: 0.06, green: 0.73, blue: 0.51))
                                    Text(t("volunteer.requestClosed", "ЗАПРОС ЗАКРЫТ")).font(.system(size: 11, weight: .black)).kerning(0.5)
                                        .foregroundStyle(Color(red: 0.06, green: 0.73, blue: 0.51))
                                    if let r = req.resolvedAt {
                                        Text("· \(r.ruDateTime)").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                Text(req.resolutionNote).font(.system(size: 15)).lineSpacing(4).padding(.top, 6)
                            }
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, canAssign || canResolve ? 140 : 16)
            }

            if canAssign || canResolve {
                VStack(spacing: 8) {
                    if canAssign {
                        Button {
                            guard let me = meParty else { return }
                            Task { await model.assign(as: me) }
                        } label: {
                            Text(t("volunteer.takeInWork", "Взять в работу")).font(.system(size: 15, weight: .heavy))
                                .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 15)
                                .background(volCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    if canResolve {
                        Button { showResolve = true } label: {
                            Text(t("volunteer.markResolved", "Отметить как решено")).font(.system(size: 15, weight: .heavy))
                                .foregroundStyle(Color(red: 0.06, green: 0.73, blue: 0.51))
                                .frame(maxWidth: .infinity).padding(.vertical, 15)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color(red: 0.06, green: 0.73, blue: 0.51).opacity(0.3), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .background(.regularMaterial)
                .overlay(Divider(), alignment: .top)
            }
        }
    }

    private var animalFallback: some View {
        ZStack { Color(.tertiarySystemGroupedBackground); Image(systemName: "photo").foregroundStyle(.secondary) }
    }

    @ViewBuilder private func shelterLinkCard(_ shelter: CuratorShelterSummary) -> some View {
        let row = shelterRowBody(shelter)
        if let slug = shelter.slug, !slug.isEmpty {
            NavigationLink { ShelterView(slug: slug) } label: { row }.buttonStyle(.plain)
        } else {
            row
        }
    }

    private func shelterRowBody(_ shelter: CuratorShelterSummary) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "house.fill").foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(shelter.name).font(.system(size: 15, weight: .heavy)).lineLimit(1)
            Spacer(minLength: 0)
            if let slug = shelter.slug, !slug.isEmpty {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(volCoral.opacity(0.12), lineWidth: 1))
    }

    @ViewBuilder private func animalLinkCard(_ animal: CuratorAnimalSummary) -> some View {
        let row = animalRowBody(animal)
        if !animal.slug.isEmpty {
            NavigationLink { AnimalDetailView(slug: animal.slug) } label: { row }.buttonStyle(.plain)
        } else {
            row
        }
    }

    private func animalRowBody(_ animal: CuratorAnimalSummary) -> some View {
        HStack(spacing: 12) {
            Group {
                if let url = animal.imageURL {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { animalFallback }
                } else { animalFallback }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(animal.title).font(.system(size: 15, weight: .heavy)).lineLimit(1)
                Text(animal.species.uppercased()).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if !animal.slug.isEmpty {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(volCoral.opacity(0.12), lineWidth: 1))
    }

    private func partyCard(_ party: CuratorParty) -> some View {
        HStack(spacing: 12) {
            VolPartyAvatar(party: party)
            VStack(alignment: .leading, spacing: 1) {
                Text(party.name).font(.system(size: 15, weight: .heavy)).lineLimit(1)
                if !party.username.isEmpty {
                    Text("@\(party.username)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(volCoral.opacity(0.12), lineWidth: 1))
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .heavy)).kerning(0.5)
                .foregroundStyle(Color(red: 0.73, green: 0.30, blue: 0.30))
                .padding(.top, 20)
            content()
        }
    }

    private func card<Content: View>(stroke: Color = Color.primary.opacity(0.0),
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(stroke == Color.primary.opacity(0.0) ? volCoral.opacity(0.12) : stroke, lineWidth: 1))
    }

    private var resolveSheet: some View {
        ResolveSheet(busy: model.busy) { note in
            showResolve = false
            Task { await model.resolve(note: note) }
        }
    }
}

/// Cold-load placeholder for the curator request detail: badge card →
/// description → author row → action buttons.
private struct CuratorRequestSkeleton: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            SkeletonBar(width: 110, height: 20, cornerRadius: 10)
                            SkeletonBar(width: 84, height: 20, cornerRadius: 10)
                        }
                        SkeletonBar(width: 160, height: 11)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    SkeletonBar(width: 86, height: 11)
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBar(width: nil, height: 14)
                        SkeletonBar(width: nil, height: 14)
                        SkeletonBar(width: 180, height: 14)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    SkeletonBar(width: 56, height: 11)
                    HStack(spacing: 12) {
                        Circle().fill(Color(.systemGray5)).frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 7) {
                            SkeletonBar(width: 140, height: 14)
                            SkeletonBar(width: 90, height: 11)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .padding(16)
                .shimmering()
            }
        }
    }
}

/// Bottom sheet asking for a resolution note before closing a request.
private struct ResolveSheet: View {
    let busy: Bool
    let onSubmit: (String) -> Void
    @State private var note = ""
    @Environment(\.dismiss) private var dismiss

    private var ready: Bool { note.trimmingCharacters(in: .whitespaces).count >= 5 && !busy }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(t("volunteer.closeRequest", "Закрыть запрос")).font(.system(size: 20, weight: .black))
                Text(t("volunteer.resolvePrompt", "Опишите, чем закончилась ситуация — этот текст увидит автор обращения."))
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                TextField(t("volunteer.resolvePlaceholder", "Например: связались с волонтёром, питомца забрали к ветеринару, конфликт улажен."),
                          text: $note, axis: .vertical)
                    .lineLimit(5...10)
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Button { onSubmit(note.trimmingCharacters(in: .whitespaces)) } label: {
                    Group {
                        if busy { ProgressView().tint(.white) }
                        else { Text(t("volunteer.closeRequest", "Закрыть запрос")).font(.system(size: 15, weight: .heavy)) }
                    }
                    .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(ready ? volCoral : Color.gray.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain).disabled(!ready)
                Spacer()
            }
            .padding(20)
            .dismissKeyboardOnTap()
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(t("common.close", "Закрыть")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
