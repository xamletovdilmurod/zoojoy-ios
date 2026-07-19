import SwiftUI
import PhotosUI
import Vision

/// On-device lost-pet matcher. Given a "found pet" photo, ranks the active lost
/// reports by visual similarity using Apple's built-in image feature prints —
/// fully on-device, no server, no trained model. The found photo never leaves
/// the phone until the user chooses to open a report.
@MainActor
final class LostPetMatcher: ObservableObject {
    @Published var running = false
    @Published var ranked: [Scored] = []
    @Published var queryImage: UIImage?

    struct Scored: Identifiable {
        let report: LostPetReport
        let distance: Float
        var id: Int { report.id }
    }

    func run(query: UIImage, reports: [LostPetReport]) async {
        running = true
        queryImage = query
        ranked = []
        defer { running = false }
        guard let qfp = try? ImageFingerprint.compute(query) else { return }
        var scored: [Scored] = []
        for r in reports {
            guard let url = r.photoURL,
                  let img = await Self.loadImage(url),
                  let fp = try? ImageFingerprint.compute(img) else { continue }
            scored.append(Scored(report: r, distance: ImageFingerprint.distance(qfp, fp)))
        }
        ranked = scored.sorted { $0.distance < $1.distance }
    }

    private static func loadImage(_ url: URL) async -> UIImage? {
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return UIImage(data: data)
    }
}

/// Results sheet: the found photo on top, active reports ranked most-similar first.
struct LostPetMatchResults: View {
    @ObservedObject var matcher: LostPetMatcher

    var body: some View {
        NavigationStack {
            Group {
                if matcher.running {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text(t("lostMatch.searching", "Ищем похожих питомцев…"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if matcher.ranked.isEmpty {
                    ContentUnavailableView(t("lostMatch.none", "Активных сообщений о пропаже нет"),
                                           systemImage: "magnifyingglass")
                } else {
                    List {
                        if let q = matcher.queryImage {
                            Section {
                                HStack(spacing: 12) {
                                    Image(uiImage: q).resizable().scaledToFill()
                                        .frame(width: 64, height: 64)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    Text(t("lostMatch.yourPhoto", "Ваше фото — самые похожие сверху"))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Section {
                            ForEach(Array(matcher.ranked.enumerated()), id: \.element.id) { idx, s in
                                NavigationLink {
                                    AnimalDetailView(slug: s.report.animal.slug)
                                } label: {
                                    matchRow(s.report, rank: idx)
                                }
                            }
                        } header: {
                            Text(t("lostMatch.candidates", "Возможные совпадения"))
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(t("lostMatch.title", "Похожие питомцы"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func matchRow(_ report: LostPetReport, rank: Int) -> some View {
        HStack(spacing: 12) {
            PetAsyncImage(url: report.photoURL)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                if rank == 0 {
                    Label(t("lostMatch.bestMatch", "Наиболее похоже"), systemImage: "sparkles")
                        .font(.caption2.bold()).foregroundStyle(.green)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.green.opacity(0.15), in: Capsule())
                }
                Text(report.animal.title).font(.headline).lineLimit(1)
                if !report.lastSeenLabel.isEmpty {
                    Label(report.lastSeenLabel, systemImage: "mappin")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}
