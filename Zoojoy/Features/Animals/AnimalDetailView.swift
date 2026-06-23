import SwiftUI
import UIKit

@MainActor
final class AnimalDetailViewModel: ObservableObject {
    @Published var detail: AnimalDetail?
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var actionBusy = false

    let slug: String
    init(slug: String) { self.slug = slug }

    private var cacheKey: String { "animal.\(slug)" }

    func load() async {
        loading = true; error = nil
        if detail == nil, let cached: AnimalDetail = ResponseCache.shared.object(for: cacheKey) {
            detail = cached
        }
        do {
            detail = try await APIClient.shared.requestObjectCached(
                "animals/\(slug)/", cacheKey: cacheKey)
        } catch { if detail == nil { self.error = zjErrorMessage(error) } }
        loading = false
    }

    /// Opens (or resumes) the animal-anchored chat with the owner.
    func startConversation() async -> Int? {
        actionBusy = true; defer { actionBusy = false }
        do { return try await ChatAPI.startConversation(animalSlug: slug).id }
        catch { actionError = zjErrorMessage(error); return nil }
    }

    func toggleSave() async {
        guard let d = detail else { return }
        do {
            let saved = try await AnimalsAPI.toggleSave(slug: slug)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                detail = d.withSaved(saved)
            }
        } catch { actionError = zjErrorMessage(error) }
    }

    func setStatus(_ status: String) async {
        guard let d = detail else { return }
        let snapshot = d
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            detail = d.withStatus(status)
        }
        do { _ = try await AnimalsAPI.setAnimalStatus(slug: slug, status: status) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { detail = snapshot }
            actionError = zjErrorMessage(error)
        }
    }

    func delete() async -> Bool {
        actionBusy = true; defer { actionBusy = false }
        do { try await AnimalsAPI.deleteAnimal(slug: slug); return true }
        catch { actionError = zjErrorMessage(error); return false }
    }
}

private extension AnimalDetail {
    func withSaved(_ saved: Bool) -> AnimalDetail {
        AnimalDetail(id: id, slug: slug, title: title, species: species, breed: breed,
                     ageMonths: ageMonths, gender: gender, listingType: listingType, price: price,
                     status: status, city: city, isVaccinated: isVaccinated, isSterilized: isSterilized,
                     goodWithKids: goodWithKids, goodWithPets: goodWithPets, hypoallergenic: hypoallergenic,
                     energyLevel: energyLevel, microchip: microchip,
                     viewsCount: viewsCount, primaryImage: primaryImage, isSaved: saved, owner: owner,
                     createdAt: createdAt, description: description, specialNeeds: specialNeeds,
                     images: images, updatedAt: updatedAt, shelter: shelter,
                     interestedChatsCount: interestedChatsCount, lostReport: lostReport)
    }

    func withStatus(_ newStatus: String) -> AnimalDetail {
        AnimalDetail(id: id, slug: slug, title: title, species: species, breed: breed,
                     ageMonths: ageMonths, gender: gender, listingType: listingType, price: price,
                     status: newStatus, city: city, isVaccinated: isVaccinated, isSterilized: isSterilized,
                     goodWithKids: goodWithKids, goodWithPets: goodWithPets, hypoallergenic: hypoallergenic,
                     energyLevel: energyLevel, microchip: microchip,
                     viewsCount: viewsCount, primaryImage: primaryImage, isSaved: isSaved, owner: owner,
                     createdAt: createdAt, description: description, specialNeeds: specialNeeds,
                     images: images, updatedAt: updatedAt, shelter: shelter,
                     interestedChatsCount: interestedChatsCount, lostReport: lostReport)
    }
}

/// Public entry point for the animal detail screen.
struct AnimalDetailView: View {
    let slug: String
    @StateObject private var model: AnimalDetailViewModel
    @EnvironmentObject private var auth: AuthStore

    @State private var showDeleteConfirm = false
    @State private var showCloseConfirm = false
    @State private var deleted = false
    @State private var openConversationId: Int?
    @Environment(\.dismiss) private var dismiss
    /// Non-nil inside the UIKit shell: pushes the owner chat through the router
    /// so the tab bar slides away. Nil in a plain SwiftUI stack → `$openConversationId`.
    @Environment(\.router) private var router

    init(slug: String) {
        self.slug = slug
        _model = StateObject(wrappedValue: AnimalDetailViewModel(slug: slug))
    }

    private var currentUserId: Int? {
        if case let .signedIn(user) = auth.phase { return user.id }
        return nil
    }
    private var isOwner: Bool {
        guard let d = model.detail else { return false }
        return currentUserId == d.owner.id
    }

    private var shareURL: URL {
        let encoded = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
        return URL(string: "https://www.zoojoy.uz/animals/\(encoded)/")
            ?? URL(string: "https://www.zoojoy.uz")
            ?? URL(fileURLWithPath: "/")
    }
    private func shareMessage(_ d: AnimalDetail) -> String {
        let tail = d.description.isEmpty ? "" : "\n" + String(d.description.prefix(120))
        return "🐾 \(d.title) " + t("animalDetail.shareLooksForHome", "ищет дом!") + tail
    }

    var body: some View {
        Group {
            if let d = model.detail {
                content(d)
            } else if model.loading {
                detailSkeleton
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                Color.clear
            }
        }
        .zjScreen()
        .navigationTitle(model.detail?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.detail == nil { await model.load() } }
        .navigationDestination(item: $openConversationId) { id in
            ConversationView(conversationId: id)
        }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil },
            set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
        .onChange(of: deleted) { _, gone in if gone { dismiss() } }
    }

    private var detailSkeleton: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RoundedRectangle(cornerRadius: 0).fill(Color(.systemGray5)).frame(height: 320)
                VStack(alignment: .leading, spacing: 12) {
                    SkeletonBar(width: 220, height: 26)
                    HStack(spacing: 8) {
                        SkeletonBar(width: 90, height: 28); SkeletonBar(width: 90, height: 28)
                    }
                    SkeletonBar(height: 14); SkeletonBar(height: 14); SkeletonBar(width: 200, height: 14)
                    SkeletonBar(height: 72)
                }
                .padding(.horizontal)
            }
            .shimmering()
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func content(_ d: AnimalDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GalleryView(urls: d.gallery, closed: d.isClosed, listingType: d.listingType,
                            species: d.species)

                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(d.title).font(.largeTitle.bold())
                        Text(d.headerLine).foregroundStyle(.secondary)
                    }

                    factChips(d)

                    if let report = d.lostReport, report.status == .active {
                        LostAlertCard(report: report)
                    }

                    if !d.description.isEmpty {
                        Text(d.description).font(.body)
                    }

                    if !d.specialNeeds.isEmpty {
                        specialNeedsCard(d.specialNeeds)
                    }

                    ownerCard(d)

                    actions(d)
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: shareURL, subject: Text(d.title),
                          message: Text(shareMessage(d))) {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            if !isOwner && !d.isClosed {
                ToolbarItem(placement: .topBarTrailing) {
                    HeartBurstButton(isSaved: d.isSaved) {
                        Task { await model.toggleSave() }
                    }
                }
            }
        }
        .confirmationDialog(t("animalDetail.deleteConfirmTitle", "Удалить объявление?"), isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button(t("common.delete", "Удалить"), role: .destructive) {
                Task { if await model.delete() { deleted = true } }
            }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: { Text(t("animalDetail.deleteConfirmBody", "Это действие нельзя отменить.")) }
        .confirmationDialog(
            d.listingType == .sale ? t("animalDetail.markSoldTitle", "Пометить как продано?") : t("animalDetail.markAdoptedTitle", "Пометить как пристроено?"),
            isPresented: $showCloseConfirm, titleVisibility: .visible
        ) {
            Button(t("common.yes", "Да")) { Task { await model.setStatus("closed") } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: { Text(t("animalDetail.closeConfirmBody", "Объявление скроется из поиска, можно будет снова открыть.")) }
    }

    @ViewBuilder
    private func factChips(_ d: AnimalDetail) -> some View {
        FlowLayout(spacing: 8) {
            if d.isVaccinated { Chip(text: t("animalDetail.chipVaccinated", "✓ Привит"), color: .green) }
            if d.isSterilized { Chip(text: t("animalDetail.chipSterilized", "✓ Стерилизован"), color: .blue) }
            if d.goodWithKids { Chip(text: t("animalDetail.chipGoodWithKids", "👶 Ладит с детьми"), color: .pink) }
            if d.goodWithPets { Chip(text: t("animalDetail.chipGoodWithPets", "🐾 Ладит с животными"), color: .purple) }
            if d.hypoallergenic { Chip(text: t("animalDetail.chipHypoallergenic", "🌿 Гипоаллергенный"), color: .teal) }
            energyLevelChip(d.energyLevel)
            if let chip = d.microchip, !chip.isEmpty {
                Chip(text: "🔖 \(t("animalDetail.chipMicrochip", "Чип"))", color: .indigo)
                    .accessibilityLabel(Text("\(t("animalDetail.chipMicrochip", "Чип")): \(chip)"))
            }
            if d.listingType == .sale, let price = d.price {
                Chip(text: "\(rubFormat(price)) \(t("animalDetail.currencySum", "сум"))", color: .orange)
            } else if d.listingType == .free {
                Chip(text: t("catalog.free", "Бесплатно"), color: .green)
            }
        }
    }

    @ViewBuilder
    private func energyLevelChip(_ level: String?) -> some View {
        switch level {
        case "low": Chip(text: t("animalDetail.chipEnergyLow", "🔋 Энергия: низкая"), color: .gray)
        case "medium": Chip(text: t("animalDetail.chipEnergyMedium", "🔋 Энергия: средняя"), color: .blue)
        case "high": Chip(text: t("animalDetail.chipEnergyHigh", "⚡️ Энергия: высокая"), color: .orange)
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func specialNeedsCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t("animalDetail.specialNeedsHeader", "⚠️ ОСОБЕННОСТИ")).font(.caption.bold()).foregroundStyle(.orange)
            Text(text).font(.subheadline)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func ownerCard(_ d: AnimalDetail) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: d.owner.avatarUrl.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    Color.pink.opacity(0.15)
                    Text(String(d.owner.displayName.prefix(1)).uppercased())
                        .font(.headline).foregroundStyle(.pink)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading) {
                Text(d.owner.displayName).font(.headline)
                Text(d.city).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(Color.zjElevated, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func actions(_ d: AnimalDetail) -> some View {
        VStack(spacing: 10) {
            if isOwner {
                VStack(spacing: 8) {
                    RouterLink {
                        EditAnimalView(slug: slug) { Task { await model.load() } }
                    } label: { ActionRow(systemImage: "pencil", title: t("common.edit", "Редактировать")) }

                    if !d.isClosed {
                        Button { showCloseConfirm = true } label: {
                            ActionRow(systemImage: "house",
                                      title: d.listingType == .sale ? t("animalDetail.markSold", "Продано") : t("animalDetail.markAdopted", "Пристроен"))
                        }
                    } else {
                        Button { Task { await model.setStatus("active") } } label: {
                            ActionRow(systemImage: "arrow.clockwise", title: t("animalDetail.reopen", "Открыть снова"))
                        }
                    }
                    Button(role: .destructive) { showDeleteConfirm = true } label: {
                        ActionRow(systemImage: "trash", title: t("animalDetail.deleteListing", "Удалить объявление"), tint: .red)
                    }
                }
            } else if d.isClosed {
                VStack(spacing: 6) {
                    Image(systemName: "house").font(.title2)
                    Text(t("animalDetail.alreadyHome", "Уже нашёл дом")).font(.headline)
                    Text(d.listingType == .sale ? t("animalDetail.petSold", "Этот питомец продан") : t("animalDetail.petAdopted", "Этот питомец пристроен"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding()
                .background(Color.zjElevated, in: RoundedRectangle(cornerRadius: 16))
            } else if currentUserId != nil, currentUserId != d.owner.id {
                Button {
                    Task {
                        if let id = await model.startConversation() {
                            if let router { router.push(ConversationView(conversationId: id)) }
                            else { openConversationId = id }
                        }
                    }
                } label: {
                    HStack {
                        if model.actionBusy { ProgressView().tint(.white) }
                        else { Label(t("animalDetail.writeToOwner", "Написать владельцу"), systemImage: "message") }
                    }
                    .font(.headline).frame(maxWidth: .infinity).padding()
                    .background(.tint, in: RoundedRectangle(cornerRadius: 16))
                    .foregroundStyle(.white)
                }
                .disabled(model.actionBusy)
                if let n = d.interestedChatsCount, n > 0 {
                    let noun = pluralRu(n, t("animalDetail.peopleOne", "человек"),
                                        t("animalDetail.peopleFew", "человека"),
                                        t("animalDetail.peopleMany", "человек"))
                    Text("🐾 \(n) \(noun) \(t("animalDetail.alreadyChatting", "уже общается с владельцем"))")
                        .font(.caption.bold()).foregroundStyle(.pink)
                        .frame(maxWidth: .infinity)
                }
            }

            if d.shelter != nil, currentUserId != nil, currentUserId != d.owner.id {
                RouterLink {
                    GuardianView(slug: slug)
                } label: {
                    Label(t("animalDetail.becomeGuardian", "💜 Стать куратором"), systemImage: "heart")
                        .font(.headline).frame(maxWidth: .infinity).padding()
                        .background(Color.purple, in: RoundedRectangle(cornerRadius: 16))
                        .foregroundStyle(.white)
                }
            }

            RouterLink {
                PetDiaryView(slug: slug, animalTitle: d.title, primaryImage: d.primaryImage,
                             ownerId: d.owner.id)
            } label: {
                Label(t("animalDetail.petDiary", "Дневник питомца"), systemImage: "book")
                    .font(.headline).frame(maxWidth: .infinity).padding()
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.pink.opacity(0.4)))
                    .foregroundStyle(.pink)
            }

            if isOwner {
                RouterLink {
                    LostPetReportView(slug: slug, animalTitle: d.title,
                                      city: d.city, primaryImage: d.primaryImage)
                } label: {
                    Label(t("animalDetail.petLost", "Питомец потерялся"), systemImage: "exclamationmark.triangle")
                        .font(.headline).frame(maxWidth: .infinity).padding()
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.red.opacity(0.4)))
                        .foregroundStyle(.red)
                }
            }
        }
    }
}

// MARK: - Gallery

private struct GalleryView: View {
    let urls: [String]
    let closed: Bool
    let listingType: ListingType
    let species: Species
    @State private var index = 0
    /// Tapping a photo opens the full-screen swipeable gallery lightbox on it.
    @State private var lightbox: ImageGalleryItem?

    var body: some View {
        ZStack {
            if urls.isEmpty {
                ZStack {
                    Color.zjElevated
                    Text("🐾").font(.system(size: 72))
                }
                .frame(height: 320)
            } else {
                TabView(selection: $index) {
                    ForEach(Array(urls.enumerated()), id: \.offset) { i, u in
                        PetAsyncImage(url: URL(string: u), species: species)
                            .frame(maxWidth: .infinity)
                            .frame(height: 320).clipped()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                lightbox = ImageGalleryItem(
                                    items: urls.map { ImageViewerItem(url: URL(string: $0)) },
                                    index: i)
                            }
                            .tag(i)
                    }
                }
                .frame(height: 320)
                .tabViewStyle(.page(indexDisplayMode: urls.count > 1 ? .automatic : .never))
            }
            if closed {
                // Non-interactive so a tap still reaches the photo below.
                ZStack {
                    Color.black.opacity(0.45)
                    Text(listingType == .sale ? t("animalDetail.soldBadge", "ПРОДАНО") : t("animalDetail.adoptedBadge", "ПРИСТРОЕН"))
                        .font(.headline.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(Color.black.opacity(0.6), in: Capsule())
                        .rotationEffect(.degrees(-6))
                }
                .allowsHitTesting(false)
            }
        }
        .frame(height: 320)
        .imageGallery(item: $lightbox)
    }
}

// MARK: - Lost alert card

private struct LostAlertCard: View {
    let report: LostPetReport

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.white)
                Text(t("animalDetail.lostBadge", "ПОТЕРЯЛСЯ")).font(.subheadline.bold()).foregroundStyle(.white)
                Spacer()
                if report.rewardSum > 0 {
                    Text("💰 \(rubFormat(report.rewardSum)) \(t("animalDetail.currencySum", "сум"))")
                        .font(.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.white.opacity(0.25), in: Capsule())
                }
            }
            .padding()
            .background(LinearGradient(colors: [.orange, .red.opacity(0.8)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))

            VStack(alignment: .leading, spacing: 10) {
                if !report.lastSeenLabel.isEmpty {
                    row(icon: "mappin.and.ellipse", title: t("animalDetail.lostLastSeen", "Последний раз видели"), value: report.lastSeenLabel)
                }
                if let at = report.lastSeenAt {
                    row(icon: "clock", title: t("animalDetail.lostWhen", "Когда"), value: at.ruDateTime)
                }
                if !report.notes.isEmpty {
                    row(icon: "doc.text", title: t("animalDetail.lostNotes", "Приметы / заметка"), value: report.notes)
                }
                if !report.contact.isEmpty {
                    contactButton(report.contact)
                }
            }
            .padding()
            .background(Color.orange.opacity(0.08))
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.orange.opacity(0.45)))
    }

    @ViewBuilder
    private func row(icon: String, title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(.orange).font(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased()).font(.caption2.bold()).foregroundStyle(.orange)
                Text(value).font(.subheadline)
            }
        }
    }

    @ViewBuilder
    private func contactButton(_ contact: String) -> some View {
        let phone = contact.filter { $0.isNumber || $0 == "+" }
        let isPhone = phone.count >= 7
        Button {
            if isPhone, let url = URL(string: "tel:\(phone)") { UIApplication.shared.open(url) }
        } label: {
            Label(isPhone ? "\(t("volunteer.call", "Позвонить")) · \(contact)" : contact,
                  systemImage: isPhone ? "phone.fill" : "person")
                .font(.subheadline.bold()).foregroundStyle(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                .background(Color.orange, in: RoundedRectangle(cornerRadius: 14))
        }
        .disabled(!isPhone)
    }
}

// MARK: - Small reusable bits

private struct Chip: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption.bold()).foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct ActionRow: View {
    let systemImage: String
    let title: String
    var tint: Color = .primary
    var body: some View {
        HStack {
            Image(systemName: systemImage)
            Text(title).font(.subheadline.bold())
            Spacer()
        }
        .foregroundStyle(tint)
        .padding()
        .frame(maxWidth: .infinity)
        .background(Color.zjElevated, in: RoundedRectangle(cornerRadius: 14))
    }
}
