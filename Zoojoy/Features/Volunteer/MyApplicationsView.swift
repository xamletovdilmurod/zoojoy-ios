import SwiftUI

@MainActor
final class MyApplicationsViewModel: ObservableObject {
    @Published var apps: [MissionApplication] = []
    @Published var loading = false
    @Published var error: String?

    /// Status display order matching the RN screen.
    private static let order: [ApplicationStatus] = [.accepted, .pending, .declined, .withdrawn]

    var groups: [(status: ApplicationStatus, items: [MissionApplication])] {
        Self.order.compactMap { s in
            let items = apps.filter { $0.status == s }
            return items.isEmpty ? nil : (s, items)
        }
    }

    func load() async {
        loading = true
        error = nil
        do {
            apps = try await VolunteerAPI.listMyApplications()
        } catch {
            self.error = zjErrorMessage(error)
        }
        loading = false
    }
}

/// "Мои отклики" — missions the volunteer applied to, grouped by status.
/// Public entry point.
struct MyApplicationsView: View {
    @StateObject private var model = MyApplicationsViewModel()

    var body: some View {
        Group {
            if model.loading && model.apps.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.error, model.apps.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if model.apps.isEmpty {
                ContentUnavailableView("Пока нет откликов",
                                       systemImage: "tray",
                                       description: Text("Откликнитесь на миссию — она появится здесь."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(model.groups, id: \.status) { group in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    VolBadge(text: group.status.label.uppercased(), tint: group.status.tint, solid: true)
                                    Text("\(group.items.count)").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                                }
                                ForEach(group.items) { app in
                                    NavigationLink {
                                        MissionView(id: app.mission.id)
                                    } label: {
                                        ApplicationRow(app: app)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(16)
                }
                .refreshable { await model.load() }
            }
        }
        .navigationTitle("Мои отклики")
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.apps.isEmpty { await model.load() } }
    }
}

/// One application row: mission thumb, title, kind · city.
struct ApplicationRow: View {
    let app: MissionApplication

    var body: some View {
        HStack(spacing: 12) {
            VolMissionThumb(mission: app.mission, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.mission.title).font(.system(size: 15, weight: .black)).lineLimit(1)
                Text(app.mission.kind.label + (app.mission.city.isEmpty ? "" : " · \(app.mission.city)"))
                    .font(.system(size: 11.5, weight: .bold)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(volCoral.opacity(0.12), lineWidth: 1))
    }
}
