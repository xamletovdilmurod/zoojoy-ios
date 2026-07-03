import SwiftUI

@MainActor
final class DirectoryViewModel: ObservableObject {
    @Published var categories: [DirectoryCategory] = []
    @Published var loading = false
    @Published var error: String?

    func load() async {
        loading = true
        error = nil
        if categories.isEmpty,
           let cached: [DirectoryCategory] = ResponseCache.shared.list(for: DirectoryAPI.categoriesCacheKey) {
            categories = cached
        }
        do {
            categories = try await DirectoryAPI.listCategories()
        } catch {
            if categories.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Directory landing — emoji tiles with counts. Tap a tile to browse the
/// list for that category. Public entry point for the Directory domain.
struct DirectoryView: View {
    @StateObject private var model = DirectoryViewModel()

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    @State private var showMap = false

    var body: some View {
        content
            .navigationTitle(t("home.directoryTitle", "Справочник"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showMap = true } label: {
                        Image(systemName: "map.fill")
                    }
                    .accessibilityLabel(t("directory.mapTitle", "Карта мест"))
                }
            }
            .navigationDestination(isPresented: $showMap) { DirectoryMapView() }
            .navigationDestination(for: String.self) { category in
                DirectoryCategoryView(category: category)
            }
            .sectionNavStack()
            .task { if model.categories.isEmpty { await model.load() } }
    }

    @ViewBuilder private var content: some View {
        Group {
            if model.loading && model.categories.isEmpty {
                skeleton
            } else if let error = model.error, model.categories.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(t("directory.subtitle", "Ветеринары, передержки, груминг, сообщества"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(model.categories) { c in
                            NavigationLink(value: c.value) {
                                tile(c)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    submitCTA
                }
                .padding(16)
                .padding(.bottom, 24)
                }
                .refreshable { await model.load() }
            }
        }
        .zjScreen()
    }

    private func tile(_ c: DirectoryCategory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(c.emoji).font(.system(size: 28))
            Text(c.label)
                .font(.system(size: 14, weight: .heavy))
                .lineLimit(1)
            Text(c.sub)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Text("\(c.count) \(pluralRu(c.count, "запись", "записи", "записей"))")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(Color.dirCoral)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 120, alignment: .top)
        .padding(12)
        .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.dirCoral.opacity(0.12), lineWidth: 1))
    }

    /// Cold-load grid placeholder — mirrors the six tile cards so the
    /// real data swaps in without a layout shift.
    private var skeleton: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SkeletonBar(width: 240, height: 14)
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(0..<6, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(.systemGray5)).frame(width: 32, height: 32)
                            SkeletonBar(width: 90, height: 14)
                            SkeletonBar(width: 60, height: 10)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: 120, alignment: .top)
                        .padding(12)
                        .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
            }
            .padding(16)
            .shimmering()
        }
        .allowsHitTesting(false)
    }

    private var submitCTA: some View {
        NavigationLink {
            DirectorySubmitView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill").font(.system(size: 22))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("directory.submitCTA.title", "Знаете место, которого здесь нет?"))
                        .font(.system(size: 15, weight: .heavy))
                    Text(t("directory.submitCTA.subtitle", "Предложите его — мы проверим и добавим"))
                        .font(.system(size: 11))
                        .opacity(0.85)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(Color.dirCoral, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
