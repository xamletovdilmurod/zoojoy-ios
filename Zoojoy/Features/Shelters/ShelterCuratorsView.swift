import SwiftUI

@MainActor
final class ShelterCuratorsViewModel: ObservableObject {
    @Published var requests: [CuratorRequest] = []
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var scope: SheltersAPI.CuratorScope = .open

    var scopes: [(SheltersAPI.CuratorScope, String)] {
        [
            (.open, t("curators.scope.open", "Открытые")),
            (.assigned, t("curators.scope.assigned", "Мои")),
            (.mine, t("curators.scope.mine", "Поданы мной")),
            (.resolved, t("curators.scope.resolved", "Решённые")),
        ]
    }

    func scopeId(_ s: SheltersAPI.CuratorScope) -> Int {
        switch s { case .open: return 0; case .assigned: return 1; case .mine: return 2; case .resolved: return 3 }
    }

    func load(meId: Int?) async {
        loading = true
        error = nil
        if requests.isEmpty, let cached: [CuratorRequest] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.curators) {
            requests = SheltersAPI.bucketCuratorRequests(cached, scope: scope, meId: meId)
        }
        do {
            requests = try await SheltersAPI.listCuratorRequests(scope: scope, meId: meId)
        } catch {
            if requests.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func assign(_ request: CuratorRequest, meId: Int?) async {
        guard let index = requests.firstIndex(where: { $0.id == request.id }) else { return }
        let snapshot = requests
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            requests.remove(at: index)
        }
        do {
            _ = try await SheltersAPI.assignCuratorRequest(id: request.id)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { requests = snapshot }
            actionError = zjErrorMessage(error)
        }
    }

    func resolve(_ request: CuratorRequest, note: String, meId: Int?) async {
        guard let index = requests.firstIndex(where: { $0.id == request.id }) else { return }
        let snapshot = requests
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            requests.remove(at: index)
        }
        do {
            _ = try await SheltersAPI.resolveCuratorRequest(id: request.id, note: note)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { requests = snapshot }
            actionError = zjErrorMessage(error)
        }
    }
}

/// Curator request inbox (the shared `/curators` route the shelter tab
/// redirects into). Four client-side scopes; staff can assign open
/// requests to themselves and resolve assigned ones.
struct ShelterCuratorsView: View {
    @StateObject private var model = ShelterCuratorsViewModel()
    @EnvironmentObject private var auth: AuthStore
    @State private var resolveTarget: CuratorRequest?
    @State private var resolveNote = ""

    private var meId: Int? {
        if case let .signedIn(user) = auth.phase, user.id > 0 { return user.id }
        return nil
    }

    var body: some View {
        Group {
            if model.loading && model.requests.isEmpty {
                ScrollView { SkeletonList(count: 5, style: .row).padding(.top, 8) }
            } else if let error = model.error, model.requests.isEmpty {
                LoadFailureView(message: error) { Task { await model.load(meId: meId) } }
            } else {
                listContent
            }
        }
        .zjScreen()
        .navigationTitle(t("curators.title", "Кураторы"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.requests.isEmpty { await model.load(meId: meId) } }
        .onChange(of: model.scope) { _, _ in Task { await model.load(meId: meId) } }
        .alert(t("curators.resolve.title", "Закрыть обращение"), isPresented: Binding(
            get: { resolveTarget != nil }, set: { if !$0 { resolveTarget = nil } }
        )) {
            TextField(t("curators.resolve.note", "Итог"), text: $resolveNote)
            Button(t("curators.resolve.done", "Решено")) {
                if let target = resolveTarget {
                    let note = resolveNote
                    Task { await model.resolve(target, note: note, meId: meId) }
                }
                resolveNote = ""
            }
            Button(t("common.cancel", "Отмена"), role: .cancel) { resolveNote = "" }
        }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
    }

    private var listContent: some View {
        List {
            Picker("", selection: $model.scope) {
                ForEach(model.scopes, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            .zjRow()

            if model.requests.isEmpty {
                ContentUnavailableView(t("curators.empty.title", "Обращений нет"), systemImage: "person.2",
                    description: Text(t("curators.empty.subtitle", "Здесь появятся обращения к кураторам.")))
                .listRowSeparator(.hidden)
                .zjRow()
            } else {
                ForEach(model.requests) { request in
                    curatorRow(request)
                        .zjRow()
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await model.load(meId: meId) }
    }

    private func curatorRow(_ request: CuratorRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ShelterAvatar(url: request.requester.avatarURL, name: request.requester.name, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.requester.name).font(.subheadline.weight(.semibold))
                    Text(request.reason.label).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                ShelterStatusPill(text: request.status.label, color: statusColor(request.status))
            }
            if !request.description.isEmpty {
                Text(request.description).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            if let shelter = request.shelterDetail {
                Label(shelter.name, systemImage: "house").font(.caption2).foregroundStyle(.secondary)
            }
            if let animal = request.animalDetail {
                Label(animal.title, systemImage: "pawprint").font(.caption2).foregroundStyle(.secondary)
            }
            if let assignee = request.assignedTo {
                Label(t("curators.assignedTo", "Куратор:") + " \(assignee.name)", systemImage: "person.crop.circle")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                if request.status == .open {
                    Button(t("curators.action.takeSelf", "Взять себе")) { Task { await model.assign(request, meId: meId) } }
                        .buttonStyle(.bordered)
                }
                if request.status == .assigned {
                    Button(t("curators.action.close", "Закрыть")) { resolveTarget = request }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func statusColor(_ status: CuratorStatus) -> Color {
        switch status {
        case .open: return .orange
        case .assigned: return .indigo
        case .resolved: return .green
        case .closed: return .secondary
        }
    }
}
