import SwiftUI

@MainActor
final class ShelterDonationsViewModel: ObservableObject {
    @Published var response: ShelterDonationsResponse?
    @Published var loading = false
    @Published var error: String?
    @Published var amountText = ""

    func load() async {
        loading = true
        error = nil
        if response == nil, let cached: ShelterDonationsResponse = ResponseCache.shared.object(for: SheltersAPI.CacheKey.donations) {
            response = cached
        }
        do {
            response = try await SheltersAPI.getMyShelterDonations()
        } catch {
            if response == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    var received: [Donation] { (response?.donations ?? []).filter { $0.status == .received } }
    var totalReceived: Int { Int(received.reduce(0) { $0 + $1.amountValue }) }
    var goal: Int { response?.shelter.donationGoalUzs ?? 0 }
    var pct: Int { goal > 0 ? min(100, Int((Double(totalReceived) / Double(goal)) * 100)) : 0 }

    var monthlyReceived: Int {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        return Int(received.filter { ($0.createdAt ?? .distantPast) >= cutoff }
            .reduce(0) { $0 + $1.amountValue })
    }

    var newDonors30d: Int {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        var keys = Set<String>()
        for d in received where (d.createdAt ?? .distantPast) >= cutoff {
            keys.insert(d.donorId.map { "u:\($0)" } ?? "g:\(d.donorNamePublic)")
        }
        return keys.count
    }

    var averageDonation: Int {
        received.isEmpty ? 0 : totalReceived / received.count
    }

    var amount: Int? {
        let digits = amountText.filter(\.isNumber)
        guard let v = Int(digits), v > 0 else { return nil }
        return v
    }
}

/// Staff donations screen — total received, goal progress, stats, QR with
/// optional pre-filled amount, and recent donations. Mirrors
/// `app/(shelter)/donations.tsx`.
struct ShelterDonationsView: View {
    @StateObject private var model = ShelterDonationsViewModel()

    var body: some View {
        Group {
            if let response = model.response {
                content(response)
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                donationsSkeleton
            }
        }
        .navigationTitle(t("shelter.donations.title", "Донаты"))
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .task { if model.response == nil { await model.load() } }
    }

    private var donationsSkeleton: some View {
        ScrollView {
            VStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.systemGray5)).frame(height: 88)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.systemGray5)).frame(height: 64)
                SkeletonList(count: 5, style: .row)
            }
            .padding()
            .shimmering()
        }
    }

    private func content(_ response: ShelterDonationsResponse) -> some View {
        List {
            Section { heroCard }

            Section {
                HStack {
                    statTile("calendar", t("shelter.donations.stat.month", "За месяц"), shelterFmt(model.monthlyReceived))
                    Divider()
                    statTile("person.badge.plus", t("shelter.donations.stat.new", "Новые"), "\(model.newDonors30d)")
                    Divider()
                    statTile("chart.line.uptrend.xyaxis", t("shelter.donations.stat.average", "Средний"), shelterFmt(model.averageDonation))
                }
                .frame(height: 64)
            }

            Section(t("shelter.donations.qrSection", "QR-код приюта")) {
                qrCard(response)
            }

            Section(t("shelter.donations.recentSection", "Последние пожертвования")) {
                if response.donations.isEmpty {
                    ShelterEmptyState(icon: "heart", title: t("shelter.donations.empty.title", "Пока пусто"),
                                      message: t("shelter.donations.empty.message", "Поделитесь QR — первые пожертвования появятся здесь."))
                } else {
                    ForEach(response.donations) { donation in
                        donationRow(donation)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.load() }
        .zjScreen()
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(shelterFmt(model.totalReceived)).font(.largeTitle.bold())
                Text(t("shelter.donations.currencySum", "сум")).font(.title3).foregroundStyle(.secondary)
            }
            Text(t("shelter.donations.receivedAllTime", "получено за всё время")).font(.caption).foregroundStyle(.secondary)
            if model.goal > 0 {
                ProgressView(value: Double(model.pct), total: 100)
                    .tint(.pink)
                Text("\(model.pct)\(t("shelter.donations.goalProgress", "% от цели · "))\(shelterFmt(model.goal)) \(t("shelter.donations.currencySum", "сум"))")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(t("shelter.donations.goalUnset", "Цель сбора пока не задана — попросите куратора настроить её в профиле приюта."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func statTile(_ icon: String, _ label: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(.tint)
            Text(value).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func qrCard(_ response: ShelterDonationsResponse) -> some View {
        VStack(spacing: 12) {
            AsyncImage(url: SheltersAPI.donationQrURL(shelterId: response.shelter.id, amount: model.amount)) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                ProgressView()
            }
            .frame(width: 220, height: 220)
            .id(model.amount ?? -1)

            Text(t("shelter.donations.qrHint", "Покажите QR жертвователю — оплата пройдёт через Zoojoy."))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)

            TextField(t("shelter.donations.amountPlaceholder", "Сумма (необязательно)"), text: $model.amountText)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)

            ShareLink(item: "\(response.shelter.name)\(t("shelter.donations.shareSuffix", " — QR для пожертвований"))\n\(SheltersAPI.donationQrURL(shelterId: response.shelter.id, amount: model.amount).absoluteString)") {
                Label(t("publicProfile.share", "Поделиться"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
    }

    private func donationRow(_ donation: Donation) -> some View {
        HStack(spacing: 12) {
            ShelterAvatar(url: nil, name: donation.isAnonymous ? "?" : donation.donorLabel, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(donation.donorLabel).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(shelterRelativeTime(donation.createdAt)).font(.caption2).foregroundStyle(.secondary)
                if !donation.message.isEmpty {
                    Text("«\(donation.message)»").font(.caption).italic()
                        .foregroundStyle(.secondary).lineLimit(3)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(shelterFmt(Int(donation.amountValue)))
                    .font(.subheadline.weight(.bold)).foregroundStyle(.pink)
                Text(donation.currency).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
