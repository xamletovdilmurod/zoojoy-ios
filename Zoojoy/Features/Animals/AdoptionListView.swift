import SwiftUI

@MainActor
final class AdoptionListViewModel: ObservableObject {
    @Published var deals: [AdoptionDeal] = []
    @Published var requests: [AdoptionRequest] = []
    @Published var loading = false
    @Published var error: String?

    /// Live requests still in motion — surfaced first, sorted by recency.
    /// We no longer drop `signed`/`revoked`/`cancelled`: a finished request
    /// is still part of "мои заявки" and hiding it made the screen look
    /// broken for users whose only request had already closed.
    var openRequests: [AdoptionRequest] {
        requests.filter { [.pending, .approved, .declined, .underReview, .infoRequired].contains($0.status) }
    }

    /// Closed-out requests (signed / revoked / cancelled) — shown in a
    /// separate, lower "История заявок" section so they're never lost.
    var closedRequests: [AdoptionRequest] {
        requests.filter { [.signed, .revoked, .cancelled].contains($0.status) }
    }

    private let dealsKey = "adoption.deals"
    private let requestsKey = "adoption.requests.all"

    func load() async {
        loading = true; error = nil
        if deals.isEmpty, let cached: [AdoptionDeal] = ResponseCache.shared.list(for: dealsKey) {
            deals = cached
        }
        if requests.isEmpty, let cached: [AdoptionRequest] = ResponseCache.shared.list(for: requestsKey) {
            requests = cached
        }
        async let dealsTask: [AdoptionDeal] = APIClient.shared.requestListCached(
            "adoption-deals/", cacheKey: dealsKey)
        async let reqTask: [AdoptionRequest] = APIClient.shared.requestListCached(
            "adoption-requests/", query: ["role": "all"], cacheKey: requestsKey)
        do {
            deals = try await dealsTask
            requests = try await reqTask
        } catch {
            if deals.isEmpty && requests.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Public entry point — my adoption requests + active handover deals.
struct AdoptionListView: View {
    @StateObject private var model = AdoptionListViewModel()
    @EnvironmentObject private var auth: AuthStore

    private var myId: Int? {
        if case let .signedIn(user) = auth.phase { return user.id }
        return nil
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.deals.isEmpty && model.requests.isEmpty && model.loading {
                    ScrollView { SkeletonList(count: 6, style: .card) }
                } else if let error = model.error, model.deals.isEmpty && model.requests.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else if model.deals.isEmpty && model.requests.isEmpty {
                    ContentUnavailableView(
                        t("adoption.list.empty.title", "Заявок пока нет"), systemImage: "heart",
                        description: Text(t("adoption.list.empty.desc", "Когда вы подадите заявку на усыновление или отдадите питомца, она появится здесь."))
                    )
                } else {
                    List {
                        if !model.openRequests.isEmpty {
                            Section(t("adoption.list.section.requests", "Заявки на усыновление")) {
                                ForEach(model.openRequests) { req in
                                    NavigationLink {
                                        AdoptionRequestView(requestId: req.id)
                                    } label: {
                                        RequestRow(req: req, mine: myId == req.requester.id)
                                    }
                                }
                            }
                        }
                        if !model.deals.isEmpty {
                            Section(t("adoption.list.section.deals", "Активные сделки")) {
                                ForEach(model.deals) { deal in
                                    NavigationLink {
                                        AdoptionDealView(dealId: deal.id)
                                    } label: {
                                        DealRow(deal: deal, mine: myId == deal.receiver.id)
                                    }
                                }
                            }
                        }
                        if !model.closedRequests.isEmpty {
                            Section(t("adoption.list.section.history", "История заявок")) {
                                ForEach(model.closedRequests) { req in
                                    NavigationLink {
                                        AdoptionRequestView(requestId: req.id)
                                    } label: {
                                        RequestRow(req: req, mine: myId == req.requester.id)
                                    }
                                }
                            }
                        }
                    }
                    .refreshable { await model.load() }
                    .zjScreen()
                }
            }
            .navigationTitle(t("adoption.list.title", "Передачи питомцев"))
        }
        .task { await model.load() }
    }
}

// MARK: - Tier colors (shared)

func tierColor(_ tier: AdoptionPenalty) -> Color {
    switch tier {
    case .green: return .green
    case .yellow: return .yellow
    case .orange: return .orange
    case .red: return .red
    }
}

func statusColor(_ status: AdoptionRequestStatus) -> Color {
    switch status {
    case .pending, .infoRequired: return .yellow
    case .approved: return .green
    case .declined: return .red
    case .signed: return .pink
    case .revoked, .cancelled: return .gray
    case .underReview: return .blue
    }
}

private struct DealRow: View {
    let deal: AdoptionDeal
    let mine: Bool

    @MainActor private var cadence: String {
        if deal.isOnVacation { return t("adoption.deal.vacation", "Каникулы") }
        if deal.lastReportAt == nil { return t("adoption.deal.awaitingFirstReport", "Ждём первый отчёт") }
        switch deal.daysSinceLastReport {
        case 0: return t("chatDetail.today", "Сегодня")
        case 1: return t("chatDetail.yesterday", "Вчера")
        default: return "\(deal.daysSinceLastReport) \(t("adoption.deal.daysAgo", "дн. назад"))"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            PetAsyncImage(url: deal.animal.imageURL)
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(deal.animal.title).font(.headline).lineLimit(1)
                    Spacer()
                    Text(deal.penaltyLevel.label.uppercased())
                        .font(.system(size: 9).bold())
                        .foregroundStyle(tierColor(deal.penaltyLevel))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(tierColor(deal.penaltyLevel).opacity(0.15), in: Capsule())
                }
                Text("\(mine ? t("adoption.deal.role.adopter", "Я усыновитель") : t("adoption.deal.role.giver", "Я даритель")) · \(mine ? deal.giver.name : deal.receiver.name)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(tierColor(deal.penaltyLevel)).frame(width: 8, height: 8)
                    Text("\(t("adoption.deal.lastReport", "Последний отчёт")): \(cadence)").font(.caption2).foregroundStyle(.secondary)
                    Image(systemName: "film").font(.caption2).foregroundStyle(.secondary)
                    Text("\(deal.reportsCount)").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct RequestRow: View {
    let req: AdoptionRequest
    let mine: Bool
    private var counter: AdoptionParty { mine ? req.owner : req.requester }

    var body: some View {
        HStack(spacing: 12) {
            PetAsyncImage(url: req.animal.imageURL)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(req.animal.title).font(.headline).lineLimit(1)
                Text("\(mine ? t("adoption.request.role.adopting", "Я усыновляю") : t("adoption.request.role.from", "Заявка от")) · \(counter.name)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(req.status.label.uppercased())
                .font(.system(size: 9).bold())
                .foregroundStyle(statusColor(req.status))
                .padding(.horizontal, 6).padding(.vertical, 3)
                .overlay(Capsule().stroke(statusColor(req.status)))
        }
        .padding(.vertical, 4)
    }
}
