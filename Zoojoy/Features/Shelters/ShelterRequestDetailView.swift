import SwiftUI

@MainActor
final class ShelterRequestDetailViewModel: ObservableObject {
    let id: Int
    @Published var request: ShelterRequest?
    @Published var members: [ShelterMember] = []
    @Published var loading = false
    @Published var error: String?

    @Published var startingChat = false
    @Published var openedConversationId: Int?

    init(id: Int) { self.id = id }

    func messageRequester() async {
        guard let username = request?.requester.username, !username.isEmpty else { return }
        startingChat = true
        do {
            let convo = try await ChatAPI.startDirect(username: username)
            openedConversationId = convo.id
        } catch {
            self.error = zjErrorMessage(error)
        }
        startingChat = false
    }

    func load() async {
        loading = true
        error = nil
        if request == nil, let cached: ShelterRequest = ResponseCache.shared.object(for: SheltersAPI.CacheKey.request(id)) {
            request = cached
        }
        if members.isEmpty, let cached: [ShelterMember] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.members) {
            members = cached
        }
        do {
            async let r = SheltersAPI.getShelterRequest(id: id)
            async let m = (try? await SheltersAPI.getShelterMembers()) ?? []
            request = try await r
            members = await m
        } catch {
            if request == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func respond(_ decision: String) async {
        guard let snapshot = request else { return }
        var optimistic = snapshot
        optimistic.status = decision == "approve" ? .approved : .declined
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            request = optimistic
        }
        do { request = try await SheltersAPI.respondShelterRequest(id: id, decision: decision) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { request = snapshot }
            self.error = zjErrorMessage(error)
        }
    }

    func setStatus(_ status: ShelterRequestStatus) async {
        guard let snapshot = request else { return }
        var optimistic = snapshot
        optimistic.status = status
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            request = optimistic
        }
        do { request = try await SheltersAPI.setRequestStatus(id: id, status: status) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { request = snapshot }
            self.error = zjErrorMessage(error)
        }
    }

    func togglePriority() async {
        guard let snapshot = request else { return }
        let next = snapshot.isPriority ? 0 : 1
        var optimistic = snapshot
        optimistic.priority = next
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            request = optimistic
        }
        do { request = try await SheltersAPI.setRequestPriority(id: id, priority: next) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { request = snapshot }
            self.error = zjErrorMessage(error)
        }
    }

    func assign(_ userId: Int?) async {
        guard let snapshot = request else { return }
        var optimistic = snapshot
        if let userId, let member = members.first(where: { $0.userId == userId }) {
            optimistic.assignedTo = ShelterRequestParty(
                id: member.userId, username: member.username,
                displayName: member.displayName, avatarUrl: member.avatarUrl)
        } else {
            optimistic.assignedTo = nil
        }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            request = optimistic
        }
        do { request = try await SheltersAPI.assignRequest(id: id, userId: userId) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { request = snapshot }
            self.error = zjErrorMessage(error)
        }
    }
}

/// Adoption-request detail + staff actions. Mirrors
/// `app/(shelter)/requests/[id].tsx`.
struct ShelterRequestDetailView: View {
    @StateObject private var model: ShelterRequestDetailViewModel
    @State private var confirmDecline = false
    @State private var showAssign = false

    init(id: Int) {
        _model = StateObject(wrappedValue: ShelterRequestDetailViewModel(id: id))
    }

    var body: some View {
        Group {
            if let request = model.request {
                content(request)
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        Circle().fill(Color(.systemGray5)).frame(width: 72, height: 72)
                        SkeletonBar(width: 140, height: 16)
                        SkeletonBar(width: 90, height: 12)
                        SkeletonList(count: 4, style: .row)
                    }
                    .padding()
                    .shimmering()
                }
            }
        }
        .navigationTitle(model.request?.requester.name ?? t("shelterRequest.title", "Заявка"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.request == nil { await model.load() } }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.error != nil && model.request != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: { Text(model.error ?? "") }
    }

    private func content(_ request: ShelterRequest) -> some View {
        List {
            Section { hero(request) }

            Section(t("shelterRequest.documents", "Документы")) {
                let docs = request.documents ?? []
                if docs.isEmpty {
                    ShelterEmptyState(icon: "doc.text", title: t("shelterRequest.noDocuments", "Документы не приложены"),
                                      message: t("shelterRequest.noDocumentsHint", "Запросите документы у усыновителя, чтобы продолжить."))
                } else {
                    ForEach(docs) { doc in
                        HStack {
                            Image(systemName: "doc.fill").foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(doc.typeLabel).font(.subheadline)
                                if !doc.reviewerNote.isEmpty {
                                    Text(doc.reviewerNote).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            Spacer()
                            ShelterStatusPill(text: doc.status.label, color: docColor(doc.status))
                        }
                    }
                }
            }

            Section(t("shelterRequest.animal", "Животное")) {
                NavigationLink {
                    AnimalDetailView(slug: request.animal.slug)
                } label: {
                    HStack(spacing: 12) {
                        PetAsyncImage(url: request.animal.imageURL)
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(request.animal.title).font(.subheadline.weight(.semibold))
                            Text(request.animal.speciesLabel).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section(t("shelterRequest.actions", "Действия")) {
                Button {
                    Task { await model.setStatus(.underReview) }
                } label: { Label(t("shelterRequest.action.underReview", "На рассмотрение"), systemImage: "eye") }
                    .disabled(request.status == .underReview)
                Button {
                    Task { await model.setStatus(.infoRequired) }
                } label: { Label(t("shelterRequest.action.requestDocuments", "Запросить документы"), systemImage: "paperclip") }
                    .disabled(request.status == .infoRequired)
                Button {
                    Task { await model.respond("approve") }
                } label: { Label(t("shelterRequest.action.approve", "Одобрить"), systemImage: "checkmark") }
                    .disabled(request.status == .approved || request.status == .signed)
                Button(role: .destructive) {
                    confirmDecline = true
                } label: { Label(t("shelterRequest.action.decline", "Отклонить"), systemImage: "xmark") }
                    .disabled(request.status == .declined)
            }

            Section {
                Toggle(isOn: Binding(
                    get: { request.isPriority },
                    set: { _ in Task { await model.togglePriority() } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("shelterRequest.raisePriority", "Поднять приоритет"))
                        Text(request.isPriority ? t("shelterRequest.priorityOn", "Заявка в приоритете") : t("shelterRequest.priorityOff", "Стандартная обработка"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Button {
                    showAssign = true
                } label: {
                    HStack {
                        Label(t("shelterRequest.curator", "Куратор"), systemImage: "person.crop.circle.badge.checkmark")
                        Spacer()
                        Text(request.assignedTo?.name ?? t("shelterRequest.unassigned", "Не назначен"))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Button {
                    Task { await model.messageRequester() }
                } label: {
                    HStack {
                        if model.startingChat {
                            ProgressView()
                        } else {
                            Label(t("shelterRequest.openChatWithAdopter", "Открыть чат с усыновителем"), systemImage: "message.fill")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.startingChat)
            }
        }
        .navigationDestination(item: Binding(
            get: { model.openedConversationId },
            set: { model.openedConversationId = $0 }
        )) { conversationId in
            ConversationView(conversationId: conversationId)
        }
        .confirmationDialog(t("shelterRequest.declineConfirmTitle", "Отклонить заявку?"), isPresented: $confirmDecline, titleVisibility: .visible) {
            Button(t("shelterRequest.action.decline", "Отклонить"), role: .destructive) { Task { await model.respond("decline") } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(t("shelterRequest.declineConfirmBody", "Усыновитель получит уведомление."))
        }
        .confirmationDialog(t("shelterRequest.assignCurator", "Назначить куратора"), isPresented: $showAssign, titleVisibility: .visible) {
            Button(t("shelterRequest.unassigned", "Не назначен")) { Task { await model.assign(nil) } }
            ForEach(model.members) { member in
                Button(member.name) { Task { await model.assign(member.userId) } }
            }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        }
        .zjScreen()
    }

    private func hero(_ request: ShelterRequest) -> some View {
        VStack(spacing: 12) {
            ShelterAvatar(url: request.requester.avatarURL, name: request.requester.name, size: 72)
            Text(request.requester.name).font(.headline)
            Text("@\(request.requester.username)").font(.caption).foregroundStyle(.secondary)
            if let joined = request.requester.dateJoined {
                Text("\(t("shelterRequest.withUsSince", "С нами с")) \(joined.ruShort)").font(.caption).foregroundStyle(.secondary)
            }
            if let paws = request.requester.pawsBalance {
                Label("\(paws)", systemImage: "pawprint.fill").font(.caption.weight(.semibold))
            }
            ShelterStatusPill(text: request.status.label, color: request.status.tone)
            if !request.introMessage.isEmpty {
                Text(request.introMessage)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.accentColor.opacity(0.1),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    private func docColor(_ status: ShelterDocumentStatus) -> Color {
        switch status {
        case .pending: return .orange
        case .approved: return .green
        case .rejected: return .red
        }
    }
}
