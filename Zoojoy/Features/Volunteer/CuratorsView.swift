import SwiftUI

@MainActor
final class CuratorsListViewModel: ObservableObject {
    @Published var requests: [CuratorRequest] = []
    @Published var openCount = 0
    @Published var loading = false
    @Published var error: String?
    @Published var scope: CuratorScope = .open

    var meId: Int?

    /// Re-bucket from a cached full list for instant paint (open-count too).
    private func applyCache() {
        let all = CuratorsAPI.cachedAll()
        guard !all.isEmpty else { return }
        if requests.isEmpty { requests = CuratorsAPI.bucket(all, scope: scope, meId: meId) }
        openCount = CuratorsAPI.bucket(all, scope: .open, meId: meId).count
    }

    func load() async {
        loading = true
        error = nil
        applyCache()
        do {
            // One round-trip: fetch+cache the full role-aware list, then
            // bucket both the active scope and the open-count locally.
            _ = try await CuratorsAPI.listCuratorRequests(scope: scope, meId: meId)
            let all = CuratorsAPI.cachedAll()
            requests = CuratorsAPI.bucket(all, scope: scope, meId: meId)
            openCount = CuratorsAPI.bucket(all, scope: .open, meId: meId).count
        } catch {
            if requests.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func select(_ s: CuratorScope) async {
        scope = s
        // Re-bucket the cached list immediately so the tab switch is instant.
        requests = CuratorsAPI.bucket(CuratorsAPI.cachedAll(), scope: s, meId: meId)
        await load()
    }
}

/// "Куратор" — bucketed inbox of curator requests + a FAB to file a new
/// one. Public entry point for the curators domain.
struct CuratorsView: View {
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var model = CuratorsListViewModel()

    private var meId: Int? {
        if case let .signedIn(user) = auth.phase, user.id > 0 { return user.id }
        return nil
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 0) {
                    tabs
                    Divider()
                    content
                }

                NavigationLink {
                    NewCuratorRequestView()
                } label: {
                    Label(t("curators.newRequest", "Новый запрос"), systemImage: "square.and.pencil")
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 13)
                        .background(volCoral, in: Capsule())
                        .shadow(color: volCoral.opacity(0.35), radius: 10, y: 6)
                }
                .padding(.trailing, 20)
                .padding(.bottom, 20)
            }
            .navigationTitle(t("curators.title", "Куратор"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { NewCuratorRequestView() } label: {
                        Image(systemName: "plus").foregroundStyle(volCoral)
                    }
                }
            }
        }
        .task {
            model.meId = meId
            if model.requests.isEmpty { await model.load() }
        }
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CuratorScope.allCases) { s in
                    let active = s == model.scope
                    let badge = s == .open ? model.openCount : 0
                    Button { Task { await model.select(s) } } label: {
                        HStack(spacing: 6) {
                            Text(s.label).font(.system(size: 12, weight: .heavy))
                            if badge > 0 {
                                Text("\(badge)").font(.system(size: 10, weight: .black))
                                    .foregroundStyle(active ? volCoral : .white)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(active ? Color.white : volCoral, in: Capsule())
                            }
                        }
                        .foregroundStyle(active ? .white : .primary)
                        .padding(.horizontal, 16).frame(height: 36)
                        .background(active ? volCoral : Color(.secondarySystemGroupedBackground), in: Capsule())
                        .overlay(Capsule().stroke(active ? volCoral : Color.primary.opacity(0.1), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
    }

    @ViewBuilder private var content: some View {
        if model.loading && model.requests.isEmpty {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(0..<5, id: \.self) { _ in curatorRowSkeleton }
                }
                .padding(12)
                .shimmering()
            }
        } else if let error = model.error, model.requests.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }
        } else if model.requests.isEmpty {
            curatorEmpty
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(model.requests) { req in
                        NavigationLink {
                            CuratorRequestView(id: req.id)
                        } label: {
                            CuratorRequestRow(req: req)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .padding(.bottom, 90)
            }
            .refreshable { await model.load() }
        }
    }

    /// Cold-load placeholder mirroring the request row: avatar → name →
    /// badges → description preview.
    private var curatorRowSkeleton: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Circle().fill(Color(.systemGray5)).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        SkeletonBar(width: 140, height: 14)
                        Spacer(minLength: 8)
                        SkeletonBar(width: 44, height: 10)
                    }
                    HStack(spacing: 6) {
                        SkeletonBar(width: 84, height: 18, cornerRadius: 9)
                        SkeletonBar(width: 72, height: 18, cornerRadius: 9)
                    }
                }
            }
            SkeletonBar(width: nil, height: 12).padding(.top, 10)
            SkeletonBar(width: 200, height: 12).padding(.top, 6)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(volCoral.opacity(0.12), lineWidth: 1))
    }

    private var curatorEmpty: some View {
        VStack(spacing: 8) {
            Image(systemName: "lifepreserver").font(.system(size: 40))
                .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.60))
            Text(emptyCopy.title).font(.system(size: 16, weight: .black)).multilineTextAlignment(.center)
            Text(emptyCopy.sub).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let cta = emptyCopy.cta {
                NavigationLink { NewCuratorRequestView() } label: {
                    Text(cta).font(.system(size: 14, weight: .heavy)).foregroundStyle(.white)
                        .padding(.horizontal, 24).padding(.vertical, 12)
                        .background(volCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(.top, 8)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyCopy: (title: String, sub: String, cta: String?) {
        switch model.scope {
        case .open:     return (t("curators.empty.open.title", "Нет открытых запросов"), t("curators.empty.open.sub", "Когда кто-то попросит куратора — заявка появится здесь."), t("curators.createRequest", "Создать запрос"))
        case .assigned: return (t("curators.empty.assigned.title", "Вам пока ничего не назначено"), t("curators.empty.assigned.sub", "Возьмите запрос из вкладки «Открытые», чтобы начать."), nil)
        case .mine:     return (t("curators.empty.mine.title", "Вы ещё не отправляли запросы"), t("curators.empty.mine.sub", "Расскажите куратору о сложной ситуации — мы поможем."), t("curators.createRequest", "Создать запрос"))
        case .resolved: return (t("curators.empty.resolved.title", "Здесь пусто"), t("curators.empty.resolved.sub", "Завершённые запросы появятся в этой вкладке."), nil)
        }
    }
}

/// One curator request row in the inbox.
struct CuratorRequestRow: View {
    let req: CuratorRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VolPartyAvatar(party: req.requester, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(req.requester.name).font(.system(size: 14, weight: .heavy)).lineLimit(1)
                        Spacer(minLength: 8)
                        if let d = req.createdAt {
                            Text(d.ruAgo).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 6) {
                        VolBadge(text: req.reason.label, tint: req.reason.tint)
                        VolBadge(text: req.status.label, tint: req.status.tint)
                    }
                }
            }

            if !req.description.isEmpty {
                Text(req.description.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                    .padding(.top, 8)
            }

            if req.animalDetail != nil || req.shelterDetail != nil {
                Divider().padding(.vertical, 8)
                HStack(spacing: 12) {
                    if let a = req.animalDetail {
                        Label(a.title, systemImage: "heart.fill").font(.system(size: 11))
                            .foregroundStyle(.secondary).labelStyle(.titleAndIcon).lineLimit(1)
                    }
                    if let s = req.shelterDetail {
                        Label(s.name, systemImage: "house.fill").font(.system(size: 11))
                            .foregroundStyle(.secondary).labelStyle(.titleAndIcon).lineLimit(1)
                    }
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(volCoral.opacity(0.12), lineWidth: 1))
    }
}
