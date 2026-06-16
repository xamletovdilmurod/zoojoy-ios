import SwiftUI

@MainActor
final class AdoptionRequestViewModel: ObservableObject {
    @Published var request: AdoptionRequest?
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var busy = false

    let requestId: Int
    init(requestId: Int) { self.requestId = requestId }

    private var cacheKey: String { "adoption.request.\(requestId)" }

    func load() async {
        loading = true; error = nil
        if request == nil, let cached: AdoptionRequest = ResponseCache.shared.object(for: cacheKey) {
            request = cached
        }
        do {
            request = try await APIClient.shared.requestObjectCached(
                "adoption-requests/\(requestId)/", cacheKey: cacheKey)
        } catch { if request == nil { self.error = zjErrorMessage(error) } }
        loading = false
    }

    func respond(_ decision: String) async {
        guard let r = request else { return }
        let snapshot = r
        var optimistic = r
        optimistic.status = decision == "approve" ? .approved : .declined
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { request = optimistic }
        do { request = try await AnimalsAPI.respondAdoptionRequest(id: requestId, decision: decision) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { request = snapshot }
            actionError = zjErrorMessage(error)
        }
    }

    func revoke() async {
        guard let r = request else { return }
        let snapshot = r
        var optimistic = r
        optimistic.status = .revoked
        optimistic.inCoolingOff = false
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { request = optimistic }
        do { request = try await AnimalsAPI.revokeAdoptionRequest(id: requestId) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { request = snapshot }
            actionError = zjErrorMessage(error)
        }
    }

    func cancel() async -> Bool {
        busy = true; defer { busy = false }
        do { request = try await AnimalsAPI.cancelAdoptionRequest(id: requestId); return true }
        catch { actionError = zjErrorMessage(error); return false }
    }
}

/// Adoption request detail — the central screen of the handover flow.
@MainActor
struct AdoptionRequestView: View {
    @StateObject private var model: AdoptionRequestViewModel
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @State private var showDecline = false
    @State private var showRevoke = false
    @State private var showCancel = false

    init(requestId: Int) {
        _model = StateObject(wrappedValue: AdoptionRequestViewModel(requestId: requestId))
    }

    private var myId: Int? {
        if case let .signedIn(user) = auth.phase { return user.id }
        return nil
    }

    var body: some View {
        Group {
            if let ar = model.request {
                content(ar)
            } else if model.loading {
                ScrollView { SkeletonList(count: 4, style: .card) }
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                Color.clear
            }
        }
        .navigationTitle(t("adoption.request.title", "Заявка на усыновление"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.request == nil { await model.load() } }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
    }

    @ViewBuilder
    private func content(_ ar: AdoptionRequest) -> some View {
        let isOwner = myId == ar.owner.id
        let isAdopter = myId == ar.requester.id
        ScrollView {
            VStack(spacing: 16) {
                Text(ar.status.label.uppercased())
                    .font(.caption.bold()).foregroundStyle(statusColor(ar.status))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .overlay(Capsule().stroke(statusColor(ar.status)))

                animalCard(ar)
                partiesRow(ar)

                if isOwner { trustCard(ar.adopterTrust) }
                if !ar.introMessage.isEmpty {
                    infoCard(title: t("adoption.request.adopterMessage", "СООБЩЕНИЕ ОТ УСЫНОВИТЕЛЯ"), body: ar.introMessage)
                }
                if !ar.ownerReplyNote.isEmpty {
                    infoCard(title: t("adoption.request.ownerReply", "ОТВЕТ ВЛАДЕЛЬЦА"), body: ar.ownerReplyNote, tint: .pink)
                }

                actions(ar, isOwner: isOwner, isAdopter: isAdopter)
            }
            .padding()
        }
        .confirmationDialog(t("adoption.request.declineTitle", "Отклонить заявку?"), isPresented: $showDecline, titleVisibility: .visible) {
            Button(t("adoption.request.decline", "Отклонить"), role: .destructive) { Task { await model.respond("decline") } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: { Text(t("adoption.request.declineBody", "Усыновитель получит уведомление.")) }
        .confirmationDialog(t("adoption.request.revokeTitle", "Отозвать соглашение?"), isPresented: $showRevoke, titleVisibility: .visible) {
            Button(t("volunteer.withdraw", "Отозвать"), role: .destructive) { Task { await model.revoke() } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: { Text(t("adoption.request.revokeBody", "Сделка будет отменена без штрафа. Окно отзыва — 24 часа после подписания.")) }
        .confirmationDialog(t("adoption.request.cancelTitle", "Отменить заявку?"), isPresented: $showCancel, titleVisibility: .visible) {
            Button(t("adoption.request.cancelConfirm", "Да, отменить"), role: .destructive) {
                Task { if await model.cancel() { dismiss() } }
            }
            Button(t("common.no", "Нет"), role: .cancel) {}
        } message: { Text(t("adoption.request.cancelBody", "Можно подать снова позже.")) }
    }

    @ViewBuilder
    private func animalCard(_ ar: AdoptionRequest) -> some View {
        HStack {
            PetAsyncImage(url: ar.animal.imageURL)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 2) {
                Text(ar.animal.title).font(.headline)
                Text(speciesLabel(ar.animal.species)).font(.caption).foregroundStyle(.secondary)
                NavigationLink(t("adoption.request.openCard", "Открыть карточку →")) {
                    AnimalDetailView(slug: ar.animal.slug)
                }.font(.caption.bold())
            }
            Spacer()
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func partiesRow(_ ar: AdoptionRequest) -> some View {
        HStack(spacing: 12) {
            partyCard(t("adoption.request.partyGives", "ПЕРЕДАЁТ"), ar.owner)
            partyCard(t("adoption.request.partyReceives", "ПРИНИМАЕТ"), ar.requester)
        }
    }

    @ViewBuilder
    private func partyCard(_ label: String, _ party: AdoptionParty) -> some View {
        VStack(spacing: 6) {
            Text(label).font(.system(size: 9).bold()).foregroundStyle(.secondary)
            AsyncImage(url: party.avatarUrl.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack { Color.pink.opacity(0.15)
                    Text(String(party.name.prefix(1)).uppercased()).foregroundStyle(.pink) }
            }
            .frame(width: 52, height: 52).clipShape(Circle())
            Text(party.name).font(.subheadline.bold()).lineLimit(1)
            Text("@\(party.username)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func trustCard(_ trust: AdopterTrust) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(t("adoption.request.adopterReputation", "Репутация усыновителя"), systemImage: "shield").font(.subheadline.bold())
            HStack {
                trustChip(t("adoption.request.dealsCompleted", "Завершено"), trust.completedDeals, .green)
                trustChip(t("adoption.request.dealsActive", "Активно"), trust.activeDeals, .orange)
                trustChip(t("adoption.request.dealsAbandoned", "Брошено"), trust.abandonedDeals, .red)
            }
            if trust.isBlacklisted {
                Label(t("adoption.request.blacklistWarning", "Этот пользователь в чёрном списке усыновителей. Подумайте дважды перед одобрением."),
                      systemImage: "exclamationmark.octagon")
                    .font(.caption).foregroundStyle(.red)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func trustChip(_ label: String, _ value: Int, _ color: Color) -> some View {
        VStack {
            Text("\(value)").font(.title3.bold()).foregroundStyle(color)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func infoCard(title: String, body: String, tint: Color = .secondary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.bold()).foregroundStyle(tint)
            Text(body).font(.subheadline)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func actions(_ ar: AdoptionRequest, isOwner: Bool, isAdopter: Bool) -> some View {
        VStack(spacing: 12) {
            if isOwner && ar.status == .pending {
                Button { Task { await model.respond("approve") } } label: {
                    primaryLabel(t("adoption.request.approve", "Одобрить заявку"), systemImage: "checkmark")
                }.disabled(model.busy)
                Button(t("adoption.request.decline", "Отклонить"), role: .destructive) { showDecline = true }
                    .disabled(model.busy)
            }
            if isAdopter && ar.status == .approved {
                NavigationLink {
                    AgreementView(requestId: ar.id) { Task { await model.load() } }
                } label: {
                    primaryLabel(t("adoption.request.goToSigning", "Перейти к подписанию"), systemImage: "signature")
                }
            }
            if isAdopter && ar.status == .pending {
                Button(t("adoption.request.cancel", "Отменить заявку"), role: .destructive) { showCancel = true }
                    .disabled(model.busy)
            }
            if ar.status == .signed, let agreement = ar.agreement, let url = agreement.pdfURL {
                Link(destination: url) {
                    HStack {
                        Image(systemName: "doc.text")
                        VStack(alignment: .leading) {
                            Text(t("adoption.request.platformRules", "Регламент платформы")).font(.subheadline.bold())
                            Text("\(t("adoption.request.version", "Версия")) \(agreement.rulesVersion) · PDF")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                }
                if isAdopter && ar.inCoolingOff {
                    Button(t("adoption.request.revoke24h", "Отозвать соглашение (окно 24 ч)"), role: .destructive) { showRevoke = true }
                        .disabled(model.busy)
                }
            }
        }
    }

    private func primaryLabel(_ title: String, systemImage: String) -> some View {
        HStack {
            if model.busy { ProgressView().tint(.white) }
            else { Label(title, systemImage: systemImage) }
        }
        .font(.headline).frame(maxWidth: .infinity).padding()
        .background(.tint, in: RoundedRectangle(cornerRadius: 16))
        .foregroundStyle(.white)
    }

    @MainActor
    private func speciesLabel(_ s: String) -> String {
        switch s {
        case "cat": return t("create.cat", "Кошка")
        case "dog": return t("create.dog", "Собака")
        default: return t("species.pet", "Питомец")
        }
    }
}
