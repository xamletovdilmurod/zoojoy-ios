import SwiftUI

@MainActor
final class MissionApplicationsViewModel: ObservableObject {
    let missionId: Int

    @Published var apps: [MissionApplication] = []
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var busy = false

    init(missionId: Int) { self.missionId = missionId }

    private var cacheKey: String { "mission.\(missionId).applications" }

    func load() async {
        loading = true
        error = nil
        if apps.isEmpty, let cached: [MissionApplication] = ResponseCache.shared.list(for: cacheKey) {
            apps = cached
        }
        do {
            apps = try await VolunteerAPI.listMissionApplications(missionId: missionId, cacheKey: cacheKey)
        } catch {
            if apps.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    /// Accept one applicant — the rest auto-flip to declined and the
    /// mission becomes assigned. Optimistic: flip locally, then sync.
    func accept(_ appId: Int) async {
        let snapshot = apps
        actionError = nil
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            apps = apps.map { app in
                var next = app
                if app.id == appId {
                    next.status = .accepted
                } else if app.status == .pending {
                    next.status = .declined
                }
                return next
            }
        }
        do {
            _ = try await VolunteerAPI.acceptApplication(missionId: missionId, appId: appId)
            await load()
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { apps = snapshot }
            actionError = zjErrorMessage(error)
        }
    }
}

/// Mission owner's applicant queue. Public entry point used from the
/// owner actions on `MissionView`.
struct MissionApplicationsView: View {
    @StateObject private var model: MissionApplicationsViewModel
    @State private var confirmAccept: MissionApplication?

    init(missionId: Int) {
        _model = StateObject(wrappedValue: MissionApplicationsViewModel(missionId: missionId))
    }

    var body: some View {
        Group {
            if model.loading && model.apps.isEmpty {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(0..<4, id: \.self) { _ in applicantSkeleton }
                    }
                    .padding(16)
                    .shimmering()
                }
            } else if let error = model.error, model.apps.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if model.apps.isEmpty {
                ContentUnavailableView(t("volunteer.appsEmptyTitle", "Пока нет откликов"),
                                       systemImage: "tray",
                                       description: Text(t("volunteer.appsEmptyHint", "Когда волонтёры откликнутся, они появятся здесь.")))
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(model.apps) { app in
                            applicantCard(app)
                        }
                    }
                    .padding(16)
                }
                .refreshable { await model.load() }
            }
        }
        .navigationTitle(t("volunteer.applicationsNavTitle", "Отклики"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(t("volunteer.acceptAskTitle", "Принять волонтёра?"),
                            isPresented: Binding(get: { confirmAccept != nil }, set: { if !$0 { confirmAccept = nil } }),
                            titleVisibility: .visible) {
            if let app = confirmAccept {
                Button(t("volunteer.acceptNamed", "Принять {{name}}").replacingOccurrences(of: "{{name}}", with: app.user.name)) { Task { await model.accept(app.id) } }
                Button(t("common.cancel", "Отмена"), role: .cancel) {}
            }
        } message: {
            Text(t("volunteer.acceptDeclineRest", "Остальные отклики будут отклонены автоматически."))
        }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
        .task { if model.apps.isEmpty { await model.load() } }
    }

    /// Cold-load placeholder mirroring the applicant card.
    private var applicantSkeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Circle().fill(Color(.systemGray5)).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 7) {
                    SkeletonBar(width: 140, height: 14)
                    SkeletonBar(width: 90, height: 11)
                }
                Spacer(minLength: 0)
            }
            SkeletonBar(width: nil, height: 40, cornerRadius: 12)
            SkeletonBar(width: 120, height: 11)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(volCoral.opacity(0.12), lineWidth: 1))
    }

    private func applicantCard(_ app: MissionApplication) -> some View {
        let accepted = app.status == .accepted
        let declined = app.status == .declined
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VolUserAvatar(user: app.user)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.user.name).font(.system(size: 15, weight: .black))
                    Text("@\(app.user.username)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if accepted { VolBadge(text: t("volunteer.badgeAccepted", "ПРИНЯТ"), tint: Color(red: 0.06, green: 0.73, blue: 0.51), systemImage: "checkmark", solid: true) }
            }

            if !app.message.isEmpty {
                Text(app.message)
                    .font(.system(size: 13.5)).lineSpacing(3)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.top, 12)
            }

            if !accepted && !declined {
                Button { confirmAccept = app } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark")
                        Text(t("volunteer.acceptVolunteer", "Принять волонтёра")).font(.system(size: 13, weight: .black))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(volCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                .padding(.top, 12)
            }

            if let created = app.createdAt {
                Text(created.ruDateTime).font(.caption2).foregroundStyle(.secondary).padding(.top, 10)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(accepted ? Color(red: 0.06, green: 0.73, blue: 0.51) : volCoral.opacity(0.18),
                    lineWidth: accepted ? 1.5 : 1))
        .opacity(declined ? 0.55 : 1)
    }
}
