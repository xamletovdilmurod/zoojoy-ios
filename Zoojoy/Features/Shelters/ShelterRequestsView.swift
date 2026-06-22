import SwiftUI

/// Per-status tint shared by the request list pills + detail hero.
extension ShelterRequestStatus {
    var tone: Color {
        switch self {
        case .pending: return .orange
        case .underReview: return .indigo
        case .infoRequired: return .pink
        case .approved: return .green
        case .declined, .signed, .revoked, .cancelled: return .secondary
        }
    }
}

@MainActor
final class ShelterRequestsViewModel: ObservableObject {
    @Published var requests: [ShelterRequest] = []
    @Published var loading = false
    @Published var error: String?
    @Published var filter: Filter = .all

    enum Filter: String, CaseIterable, Identifiable {
        case all, pending, underReview, infoRequired, approved, declined, signed
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return t("catalog.all", "Все")
            case .pending: return t("shelterRequests.filter.new", "Новые")
            case .underReview: return t("volunteer.status.pending", "На рассмотрении")
            case .infoRequired: return t("shelterRequests.filter.infoRequired", "Нужна инфо")
            case .approved: return t("shelterRequests.filter.approved", "Одобрены")
            case .declined: return t("shelterRequests.filter.declined", "Отклонены")
            case .signed: return t("shelterRequests.filter.completed", "Завершены")
            }
        }
        func matches(_ r: ShelterRequest) -> Bool {
            switch self {
            case .all: return true
            case .pending: return r.status == .pending
            case .underReview: return r.status == .underReview
            case .infoRequired: return r.status == .infoRequired
            case .approved: return r.status == .approved
            case .declined: return r.status == .declined
            case .signed: return r.status == .signed || r.status == .revoked || r.status == .cancelled
            }
        }
    }

    var filtered: [ShelterRequest] {
        requests.filter(filter.matches).sorted { a, b in
            if a.isPriority != b.isPriority { return a.isPriority }
            return a.sortDate > b.sortDate
        }
    }

    func count(_ f: Filter) -> Int { requests.filter(f.matches).count }

    func load() async {
        loading = true
        error = nil
        if requests.isEmpty, let cached: [ShelterRequest] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.requests) {
            requests = cached
        }
        do {
            requests = try await SheltersAPI.getMyShelterAdoptionRequests()
        } catch {
            if requests.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Shelter adoption-request triage queue. Mirrors
/// `app/(shelter)/requests/index.tsx`.
struct ShelterRequestsView: View {
    @StateObject private var model = ShelterRequestsViewModel()

    var body: some View {
        Group {
            if model.loading && model.requests.isEmpty {
                ScrollView { SkeletonList(count: 6, style: .row).padding(.top, 8) }
            } else if let error = model.error, model.requests.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                listContent
            }
        }
        .zjScreen()
        .navigationTitle(t("profileOwner.statRequests", "Заявки"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.requests.isEmpty { await model.load() } }
    }

    private var listContent: some View {
        List {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ShelterRequestsViewModel.Filter.allCases) { f in
                        Button {
                            model.filter = f
                        } label: {
                            Text("\(f.label) · \(model.count(f))")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(model.filter == f ? Color.accentColor : Color.zjElevated,
                                            in: Capsule())
                                .foregroundStyle(model.filter == f ? .white : .primary)
                        }
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            .listRowSeparator(.hidden)
            .zjRow()

            if model.filtered.isEmpty {
                ContentUnavailableView(t("shelterRequests.empty.title", "Заявок пока нет"), systemImage: "tray",
                    description: Text(t("shelterRequests.empty.description", "Когда усыновители заинтересуются вашими питомцами, их заявки появятся здесь.")))
                .listRowSeparator(.hidden)
                .zjRow()
            } else {
                ForEach(model.filtered) { request in
                    NavigationLink {
                        ShelterRequestDetailView(id: request.id)
                    } label: {
                        ShelterRequestRow(request: request)
                    }
                    .zjRow()
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await model.load() }
    }
}

struct ShelterRequestRow: View {
    let request: ShelterRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ShelterAvatar(url: request.requester.avatarURL, name: request.requester.name, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.requester.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(shelterRelativeTime(request.sortDate)).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                if request.isPriority {
                    Image(systemName: "flame.fill").foregroundStyle(.orange)
                }
                ShelterStatusPill(text: request.status.label, color: request.status.tone)
            }
            HStack(spacing: 10) {
                PetAsyncImage(url: request.animal.imageURL)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.animal.title).font(.caption.weight(.semibold)).lineLimit(1)
                    Text(request.introMessage.isEmpty ? t("shelterRequests.noMessage", "Без сообщения") : request.introMessage)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
