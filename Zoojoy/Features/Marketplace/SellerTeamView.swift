import SwiftUI

@MainActor
final class SellerTeamViewModel: ObservableObject {
    @Published var team: [TeamMember] = []
    @Published var seller: SellerDetail?
    @Published var email = ""
    @Published var loading = false
    @Published var inviting = false
    @Published var error: String?
    @Published var errorStatus: Int?
    @Published var alert: (title: String, message: String)?

    /// Owner = the dashboard resolves (workers get 403 there) AND the
    /// team list carries our own `isOwner` flag. We surface remove
    /// buttons only when an owner row exists for us; the backend is the
    /// real gate.
    var meIsOwner: Bool { team.contains { $0.isOwner } && seller != nil }

    private let cacheKey = "marketplace.team"
    private let dashKey = "marketplace.dashboard"

    func load() async {
        loading = true
        error = nil
        errorStatus = nil
        if team.isEmpty, let cached: [TeamMember] = ResponseCache.shared.list(for: cacheKey) {
            team = cached
        }
        if seller == nil, let cached: SellerDashboard = ResponseCache.shared.object(for: dashKey) {
            seller = cached.seller
        }
        do {
            team = try await MarketplaceAPI.listTeamCached(cacheKey: cacheKey)
        } catch {
            if team.isEmpty {
                self.error = zjErrorMessage(error)
                self.errorStatus = mktStatus(error)
            }
        }
        // Dashboard tells us the store name + whether we can manage.
        seller = (try? await MarketplaceAPI.getSellerDashboardCached(cacheKey: dashKey))?.seller
        loading = false
    }

    func invite() async {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let snapshot = team
        let optimistic = TeamMember(id: Int.random(in: Int.min ... -1),
                                    email: trimmed,
                                    displayName: trimmed)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            team.append(optimistic)
        }
        email = ""
        inviting = true
        defer { inviting = false }
        do {
            let member = try await MarketplaceAPI.inviteTeamMember(email: trimmed)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                team.removeAll { $0.id == optimistic.id }
                if !team.contains(where: { $0.id == member.id }) { team.append(member) }
            }
            alert = (t("publicProfile.done", "Готово"), t("marketplace.team.invited", "Сотрудник добавлен в команду."))
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { team = snapshot }
            alert = (t("common.error", "Ошибка"), zjErrorMessage(error))
        }
    }

    func remove(_ member: TeamMember) async {
        let snapshot = team
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            team.removeAll { $0.id == member.id }
        }
        do {
            try await MarketplaceAPI.removeTeamMember(workerId: member.id)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { team = snapshot }
            alert = (t("marketplace.team.removeFailed", "Не удалось удалить"), zjErrorMessage(error))
        }
    }
}

/// Команда магазина — owner invites / removes workers.
struct SellerTeamView: View {
    @StateObject private var model = SellerTeamViewModel()
    @State private var pendingRemove: TeamMember?

    var body: some View {
        Group {
            if model.errorStatus == 403 {
                forbiddenState
            } else {
                listContent
            }
        }
        .navigationTitle(t("marketplace.team.title", "Команда магазина"))
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .toolbar {
            if model.errorStatus != 403 {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(t("marketplace.team.title", "Команда магазина")).font(.headline)
                        Text("\(model.team.count) \(t("marketplace.team.workersPlusOwner", "сотрудников + владелец"))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task { if model.team.isEmpty { await model.load() } }
        .alert(t("marketplace.team.removeConfirmTitle", "Удалить из команды?"), isPresented: Binding(
            get: { pendingRemove != nil },
            set: { if !$0 { pendingRemove = nil } }
        )) {
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
            Button(t("common.delete", "Удалить"), role: .destructive) {
                if let m = pendingRemove { Task { await model.remove(m) } }
            }
        } message: {
            Text("«\(pendingRemove?.displayName ?? "")» \(t("marketplace.team.removeConfirmMessage", "больше не сможет управлять магазином."))")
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

    private var forbiddenState: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.2.fill").font(.system(size: 44)).foregroundStyle(Color.mktCoral)
            Text(t("marketplace.team.sellersOnly", "Раздел только для продавцов"))
                .font(.title3.weight(.heavy)).multilineTextAlignment(.center)
            NavigationLink {
                BecomeSellerView()
            } label: {
                Text(t("marketplace.becomeSeller", "Стать продавцом")).font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 24).padding(.vertical, 12)
                    .background(Color.mktCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(24)
    }

    private var listContent: some View {
        ScrollView {
            VStack(spacing: 12) {
                if model.meIsOwner { inviteForm }

                if let seller = model.seller {
                    ownerCard(seller)
                }

                if model.loading && model.team.isEmpty {
                    SkeletonList(count: 4, style: .row).padding(.top, 12)
                } else if let error = model.error, model.team.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else if model.team.filter({ !$0.isOwner }).isEmpty {
                    Text(model.meIsOwner
                         ? t("marketplace.team.emptyOwner", "В команде пока только вы. Пригласите сотрудника выше.")
                         : t("marketplace.team.emptyWorker", "В команде пока только вы."))
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding(24)
                } else {
                    ForEach(model.team.filter { !$0.isOwner }) { member in
                        memberRow(member)
                    }
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .refreshable { await model.load() }
    }

    private var inviteForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("marketplace.team.inviteHeader", "ПРИГЛАСИТЬ СОТРУДНИКА"))
                .font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                TextField(t("marketplace.team.emailPlaceholder", "email сотрудника"), text: $model.email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                Button {
                    Task { await model.invite() }
                } label: {
                    Group {
                        if model.inviting { ProgressView().tint(.white) }
                        else { Text(t("marketplace.team.invite", "Пригласить")).font(.subheadline.weight(.bold)) }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .foregroundStyle(.white)
                    .background(model.email.trimmingCharacters(in: .whitespaces).isEmpty
                                ? Color.gray : Color.mktCoral,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(model.inviting || model.email.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(t("marketplace.team.mustBeRegistered", "Пользователь должен быть зарегистрирован на Zoojoy."))
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
        )
    }

    private func ownerCard(_ seller: SellerDetail) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "rosette")
                .font(.title3).foregroundStyle(Color.mktCoral)
                .frame(width: 40, height: 40)
                .background(Color.mktCoral.opacity(0.2), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("\(seller.storeName) \(t("marketplace.team.ownerSuffix", "— владелец"))")
                    .font(.subheadline.weight(.heavy))
                Text(t("marketplace.team.fullAccess", "Полный доступ ко всему")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mktCoral.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.mktCoral.opacity(0.4), lineWidth: 2)
        )
    }

    private func memberRow(_ member: TeamMember) -> some View {
        HStack(spacing: 12) {
            Group {
                if let url = member.avatarURL {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { avatarFallback(member) }
                } else {
                    avatarFallback(member)
                }
            }
            .frame(width: 40, height: 40).clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(member.displayName).font(.subheadline.weight(.bold))
                Text(member.email).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if model.meIsOwner {
                Button {
                    pendingRemove = member
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3).foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
        )
    }

    private func avatarFallback(_ member: TeamMember) -> some View {
        ZStack {
            Color(red: 0xC4 / 255, green: 0xB5 / 255, blue: 0xFD / 255).opacity(0.4)
            Text(member.initial)
                .font(.headline.weight(.black))
                .foregroundStyle(Color(red: 0x7C / 255, green: 0x3A / 255, blue: 0xED / 255))
        }
    }
}
