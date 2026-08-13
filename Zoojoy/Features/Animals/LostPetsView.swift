import SwiftUI
import PhotosUI

@MainActor
final class LostPetsViewModel: ObservableObject {
    @Published var reports: [LostPetReport] = []
    @Published var loading = false
    @Published var error: String?
    @Published var city: String?   // nil == all cities

    /// Only the all-cities default is cached for instant cold paint.
    private var cacheKey: String { "lostpets." + (city ?? "all") }

    func load() async {
        loading = true; error = nil
        if reports.isEmpty, let cached: [LostPetReport] = ResponseCache.shared.list(for: cacheKey) {
            reports = cached
        }
        do {
            reports = try await APIClient.shared.requestListCached(
                "lost-pets/", query: ["city": city], cacheKey: cacheKey)
        } catch { if reports.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }

    var cities: [String] {
        var set = Set<String>()
        for r in reports where !r.animal.city.isEmpty { set.insert(r.animal.city) }
        return set.sorted()
    }
}

/// Public entry point — active lost-pet reports, filterable by city.
struct LostAnimalsView: View {
    @StateObject private var model = LostPetsViewModel()
    @Namespace private var heroNS
    @StateObject private var matcher = LostPetMatcher()
    @State private var foundItem: PhotosPickerItem?
    @State private var showMatches = false

    var body: some View {
        Group {
            if model.reports.isEmpty && model.loading {
                ScrollView { SkeletonList(count: 6, style: .card) }
            } else if let error = model.error, model.reports.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if model.reports.isEmpty {
                ContentUnavailableView(t("lostPets.emptyAll", "Сейчас нет активных сообщений о пропаже"),
                                       systemImage: "magnifyingglass")
            } else {
                List(model.reports) { report in
                    NavigationLink {
                        AnimalDetailView(slug: report.animal.slug)
                            .zoomTarget(id: report.animal.id, in: heroNS)
                    } label: {
                        LostRow(report: report)
                    }
                    .zoomSource(id: report.animal.id, in: heroNS)
                    .zjRow()
                }
                .listStyle(.plain)
                .refreshable { await model.load() }
                .animation(.spring(response: 0.4, dampingFraction: 0.9), value: model.reports.map(\.id))
            }
        }
        .zjScreen()
        .navigationTitle(t("home.shortLostPets", "Потеряшки"))
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                PhotosPicker(selection: $foundItem, matching: .images) {
                    Label(t("lostMatch.findAction", "Я нашёл"), systemImage: "sparkle.magnifyingglass")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(t("lostPets.cityAll", "Все города")) { model.city = nil; Task { await model.load() } }
                    ForEach(model.cities, id: \.self) { c in
                        Button(c) { model.city = c; Task { await model.load() } }
                    }
                } label: {
                    Label(model.city ?? t("lostPets.cityAll", "Все города"), systemImage: "mappin.and.ellipse")
                }
            }
        }
        .onChange(of: foundItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    showMatches = true
                    await matcher.run(query: img, reports: model.reports)
                }
            }
        }
        .sheet(isPresented: $showMatches) { LostPetMatchResults(matcher: matcher) }
        .task { if model.reports.isEmpty { await model.load() } }
        .sectionNavStack()
    }
}

private struct LostRow: View {
    let report: LostPetReport

    var body: some View {
        HStack(spacing: 12) {
            PetAsyncImage(url: report.photoURL)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(t("lostPets.statusLost", "ИЩЕМ")).font(.caption2.bold()).foregroundStyle(.red)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.red.opacity(0.15), in: Capsule())
                    Text(report.createdAt.ruAgo).font(.caption2).foregroundStyle(.secondary)
                }
                Text(report.animal.title).font(.headline).lineLimit(1)
                if !report.lastSeenLabel.isEmpty {
                    Label(report.lastSeenLabel, systemImage: "mappin")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if report.rewardSum > 0 {
                    Label("\(rubFormat(report.rewardSum)) \(t("common.currencySum", "сум"))", systemImage: "rosette")
                        .font(.caption.bold()).foregroundStyle(.orange)
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}
