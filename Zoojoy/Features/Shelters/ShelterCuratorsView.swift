import SwiftUI

@MainActor
final class ShelterCuratorsViewModel: ObservableObject {
    @Published var requests: [CuratorRequest] = []
    @Published var loading = false
    @Published var busy = false
    @Published var error: String?
    @Published var scope: SheltersAPI.CuratorScope = .open

    let scopes: [(SheltersAPI.CuratorScope, String)] = [
        (.open, "Открытые"), (.assigned, "Мои"), (.mine, "Поданы мной"), (.resolved, "Решённые"),
    ]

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
        busy = true
        defer { busy = false }
        do {
            _ = try await SheltersAPI.assignCuratorRequest(id: request.id)
            await load(meId: meId)
        } catch {
            self.error = zjErrorMessage(error)
        }
    }

    func resolve(_ request: CuratorRequest, note: String, meId: Int?) async {
        busy = true
        defer { busy = false }
        do {
            _ = try await SheltersAPI.resolveCuratorRequest(id: request.id, note: note)
            await load(meId: meId)
        } catch {
            self.error = zjErrorMessage(error)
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
        .navigationTitle("Кураторы")
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.requests.isEmpty { await model.load(meId: meId) } }
        .onChange(of: model.scope) { _, _ in Task { await model.load(meId: meId) } }
        .alert("Закрыть обращение", isPresented: Binding(
            get: { resolveTarget != nil }, set: { if !$0 { resolveTarget = nil } }
        )) {
            TextField("Итог", text: $resolveNote)
            Button("Решено") {
                if let t = resolveTarget {
                    let note = resolveNote
                    Task { await model.resolve(t, note: note, meId: meId) }
                }
                resolveNote = ""
            }
            Button("Отмена", role: .cancel) { resolveNote = "" }
        }
    }

    private var listContent: some View {
        List {
            Picker("", selection: $model.scope) {
                ForEach(model.scopes, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)

            if model.requests.isEmpty {
                ContentUnavailableView("Обращений нет", systemImage: "person.2",
                    description: Text("Здесь появятся обращения к кураторам."))
                .listRowSeparator(.hidden)
            } else {
                ForEach(model.requests) { request in
                    curatorRow(request)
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
                Label("Куратор: \(assignee.name)", systemImage: "person.crop.circle")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                if request.status == .open {
                    Button("Взять себе") { Task { await model.assign(request, meId: meId) } }
                        .buttonStyle(.bordered).disabled(model.busy)
                }
                if request.status == .assigned {
                    Button("Закрыть") { resolveTarget = request }
                        .buttonStyle(.borderedProminent).disabled(model.busy)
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
