import SwiftUI

@MainActor
final class ClinicsViewModel: ObservableObject {
    @Published var clinics: [DirectoryCard] = []
    @Published var loading = false
    @Published var error: String?

    /// The API has no emergency-only flag yet, so we fetch category=vet
    /// and filter `isEmergency` client-side (mirrors the RN screen).
    func load() async {
        loading = true
        error = nil
        // Reuse the cached vet list (shared with the vet category screen)
        // for an instant paint, filtered to the emergency clinics.
        if clinics.isEmpty,
           let cached: [DirectoryCard] = ResponseCache.shared.list(
               for: DirectoryAPI.listCacheKey(category: "vet")) {
            clinics = cached.filter { $0.isEmergency }
        }
        do {
            let all = try await DirectoryAPI.list(category: "vet")
            clinics = all.filter { $0.isEmergency }
        } catch {
            if clinics.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// 24/7 clinics — vets whose `isEmergency` flag is set. Public entry
/// point for the emergency-clinics screen.
struct ClinicsView: View {
    @StateObject private var model = ClinicsViewModel()

    var body: some View {
        content
            .navigationTitle(t("clinics.title", "24/7 клиники"))
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: String.self) { slug in
                DirectoryEntryView(slug: slug)
            }
            .task { if model.clinics.isEmpty { await model.load() } }
            .sectionNavStack()
    }

    @ViewBuilder private var content: some View {
        Group {
        if model.loading && model.clinics.isEmpty {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(0..<6, id: \.self) { _ in dirCardSkeleton }
                }
                .padding(16)
                .shimmering()
            }
            .allowsHitTesting(false)
        } else if let error = model.error, model.clinics.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }
        } else if model.clinics.isEmpty {
            ScrollView {
                VStack(spacing: 16) {
                    DirEmptyState(
                        icon: "moon",
                        title: t("clinics.empty.title", "Пока нет 24/7 клиник в справочнике"),
                        subtitle: t("clinics.empty.subtitle", "Если вы знаете круглосуточную клинику — добавьте её, и мы покажем здесь."),
                        tint: .dirEmergency
                    )
                    NavigationLink {
                        DirectorySubmitView()
                    } label: {
                        Label(t("clinics.add", "Добавить"), systemImage: "plus")
                            .font(.system(size: 14, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 11)
                            .background(Color.dirCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 60)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(model.clinics.count) \(pluralRu(model.clinics.count, "круглосуточная клиника", "круглосуточные клиники", "круглосуточных клиник"))")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(model.clinics) { card in
                        NavigationLink(value: card.slug) {
                            ClinicRow(card: card)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .padding(.bottom, 24)
            }
            .refreshable { await model.load() }
        }
        }
        .zjScreen()
    }
}

/// One 24/7 clinic row — like the directory card but with an activity
/// 24/7 badge.
struct ClinicRow: View {
    let card: DirectoryCard

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            DirLogo(url: card.logoUrl, initial: String(card.name.prefix(1)))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(card.name)
                        .font(.system(size: 15, weight: .heavy))
                        .lineLimit(1)
                    if card.isVerified { DirVerifiedTick(size: 14) }
                    HStack(spacing: 3) {
                        Image(systemName: "waveform.path.ecg").font(.system(size: 9))
                        Text("24/7").font(.system(size: 10, weight: .heavy))
                    }
                    .foregroundStyle(Color.dirEmergency)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.dirEmergency.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Text("📍 \(card.city)")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                if !card.description.isEmpty {
                    Text(card.description)
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).padding(.top, 1)
                }
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.dirCoral.opacity(0.12), lineWidth: 1))
    }
}
