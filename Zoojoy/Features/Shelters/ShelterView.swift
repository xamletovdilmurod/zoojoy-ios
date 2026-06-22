import SwiftUI

@MainActor
final class ShelterViewModel: ObservableObject {
    @Published var shelter: Shelter?
    @Published var loading = false
    @Published var error: String?

    @Published var startingChat = false
    @Published var chatError: String?
    @Published var openedConversationId: Int?

    let slug: String
    init(slug: String) { self.slug = slug }

    func load() async {
        loading = true
        error = nil
        if shelter == nil, let cached: Shelter = ResponseCache.shared.object(for: SheltersAPI.CacheKey.shelter(slug)) {
            shelter = cached
        }
        do {
            shelter = try await SheltersAPI.getShelter(slug: slug)
        } catch {
            if shelter == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func messageShelter() async {
        guard let username = shelter?.adminUsername, !username.isEmpty else { return }
        startingChat = true
        chatError = nil
        do {
            let convo = try await ChatAPI.startDirect(username: username)
            openedConversationId = convo.id
        } catch {
            chatError = zjErrorMessage(error)
        }
        startingChat = false
    }
}

struct ShelterView: View {
    @StateObject private var model: ShelterViewModel
    @State private var tab: Tab = .animals
    @State private var donateOpen = false
    @Namespace private var heroNS

    enum Tab: Hashable { case animals, stories, about }

    init(slug: String) {
        _model = StateObject(wrappedValue: ShelterViewModel(slug: slug))
    }

    var body: some View {
        Group {
            if let shelter = model.shelter {
                content(shelter)
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                detailSkeleton
            }
        }
        .navigationTitle(model.shelter?.name ?? t("volunteer.shelterFallback", "Приют"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.shelter == nil { await model.load() } }
        .sheet(isPresented: $donateOpen) {
            if let shelter = model.shelter {
                ShelterDonationQRSheet(shelterId: shelter.id, name: shelter.name)
            }
        }
        .navigationDestination(item: Binding(
            get: { model.openedConversationId },
            set: { model.openedConversationId = $0 }
        )) { conversationId in
            ConversationView(conversationId: conversationId)
        }
        .alert(t("shelter.chatFailed", "Не удалось открыть чат"), isPresented: Binding(
            get: { model.chatError != nil },
            set: { if !$0 { model.chatError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.chatError ?? "")
        }
    }

    /// Tab title with a trailing count when non-zero (mirrors the RN
    /// `Питомцы · N` / `Истории · N` tab pills).
    private func tabLabel(_ title: String, _ count: Int) -> String {
        count > 0 ? "\(title) · \(count)" : title
    }

    /// Cold-load placeholder: a faux cover + header card + tab strip so the
    /// detail looks already-built before the payload lands.
    private var detailSkeleton: some View {
        ScrollView {
            VStack(spacing: 16) {
                Rectangle().fill(Color(.systemGray5)).frame(height: 160)
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(.systemGray5)).frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBar(width: 160, height: 18)
                        SkeletonBar(width: 100, height: 12)
                        SkeletonBar(width: 130, height: 12)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal)
                SkeletonBar(height: 32).padding(.horizontal)
                SkeletonList(count: 4, style: .card)
            }
            .padding(.vertical)
            .shimmering()
        }
    }

    private func content(_ shelter: Shelter) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                header(shelter)

                Picker("", selection: $tab) {
                    Text(tabLabel(t("shelter.tab.animals", "Питомцы"), shelter.animalsCount)).tag(Tab.animals)
                    Text(tabLabel(t("shelter.tab.stories", "Истории"), shelter.storiesCount ?? 0)).tag(Tab.stories)
                    Text(t("shelter.tab.about", "О приюте")).tag(Tab.about)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                switch tab {
                case .animals: animalsTab(shelter)
                case .stories: storiesTab(shelter)
                case .about: aboutTab(shelter)
                }
            }
            .padding(.vertical)
        }
        .refreshable { await model.load() }
        .zjScreen()
    }

    private func header(_ shelter: Shelter) -> some View {
        VStack(spacing: 12) {
            PetAsyncImage(url: shelter.coverURL)
                .frame(height: 160)
                .frame(maxWidth: .infinity)
                .clipped()
                .background(Color.zjElevated)

            HStack(alignment: .top, spacing: 12) {
                ShelterAvatar(url: shelter.logoURL, name: shelter.name, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(shelter.name).font(.title3.bold())
                        if shelter.isVerified {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(.blue)
                        }
                    }
                    HStack(spacing: 6) {
                        Label(shelter.city, systemImage: "mappin.and.ellipse")
                            .font(.caption).foregroundStyle(.secondary)
                        if let rating = shelter.rating, rating > 0 {
                            Label(String(format: "%.1f", rating), systemImage: "star.fill")
                                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                        }
                    }
                    HStack(spacing: 12) {
                        ShelterStat(icon: "heart.fill", value: "\(shelter.animalsCount)", label: t("shelter.stat.pets", "питомцев"))
                        ShelterStat(icon: "film.fill", value: "\(shelter.storiesCount ?? 0)", label: t("shelter.stat.stories", "историй"))
                    }
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal)
        }
    }

    private func animalsTab(_ shelter: Shelter) -> some View {
        let animals = shelter.recentAnimals ?? []
        return Group {
            if animals.isEmpty {
                ShelterEmptyState(icon: "heart", title: t("shelter.animalsEmpty.title", "Нет активных карточек"),
                                  message: t("shelter.animalsEmpty.message", "Сейчас в приюте нет активных карточек питомцев."))
                    .padding(.horizontal)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(animals) { animal in
                        NavigationLink {
                            AnimalDetailView(slug: animal.slug)
                                .zoomTarget(id: animal.id, in: heroNS)
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                PetAsyncImage(url: animal.imageURL)
                                    .aspectRatio(1, contentMode: .fill)
                                    .frame(maxWidth: .infinity)
                                    .clipped()
                                LinearGradient(colors: [.clear, .black.opacity(0.55)],
                                               startPoint: .center, endPoint: .bottom)
                                Text(animal.title)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .padding(6)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .zoomSource(id: animal.id, in: heroNS)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func storiesTab(_ shelter: Shelter) -> some View {
        let stories = shelter.recentStories ?? []
        return Group {
            if stories.isEmpty {
                ShelterEmptyState(icon: "film", title: t("shelter.storiesEmpty.title", "Историй пока нет"),
                                  message: t("shelter.storiesEmpty.message", "Подпишитесь — узнаете первыми, когда они появятся."))
                    .padding(.horizontal)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                    ForEach(stories) { story in
                        ZStack(alignment: .bottomLeading) {
                            PetAsyncImage(url: story.previewURL)
                                .aspectRatio(9.0 / 14.0, contentMode: .fill)
                                .frame(maxWidth: .infinity)
                                .clipped()
                            LinearGradient(colors: [.clear, .black.opacity(0.7)],
                                           startPoint: .center, endPoint: .bottom)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(story.caption.isEmpty ? t("shelter.story.noCaption", "Без подписи") : story.caption)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                Text(story.author.name)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.white.opacity(0.7))
                                    .lineLimit(1)
                            }
                            .padding(8)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func aboutTab(_ shelter: Shelter) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(shelter.description.isEmpty ? t("shelter.descriptionSoon", "Описание скоро появится.") : shelter.description)
                .font(.subheadline)

            if !shelter.servicesRu.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("shelter.servicesHeader", "УСЛУГИ")).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    FlowChips(items: shelter.servicesRu)
                }
            }

            if !shelter.address.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "mappin.and.ellipse").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("shelter.addressHeader", "АДРЕС")).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        Text(shelter.address).font(.subheadline)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(t("shelter.contactHeader", "СВЯЗАТЬСЯ")).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                if shelter.adminUsername != nil {
                    Button {
                        Task { await model.messageShelter() }
                    } label: {
                        HStack {
                            if model.startingChat {
                                ProgressView().tint(.white)
                            } else {
                                Label(t("shelter.messageShelter", "Написать приюту"), systemImage: "message.fill")
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.startingChat)
                }
                Button {
                    donateOpen = true
                } label: {
                    Label(t("shelter.support", "Поддержать приют"), systemImage: "heart.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)

                contactLink(label: t("volunteer.call", "Позвонить"), icon: "phone.fill",
                            url: shelter.phone.isEmpty ? nil : URL(string: "tel:\(shelter.phone)"))
                contactLink(label: "Telegram", icon: "paperplane.fill", url: URL(string: shelter.telegramUrl))
                contactLink(label: "Instagram", icon: "camera.fill", url: URL(string: shelter.instagramUrl))
                contactLink(label: "Facebook", icon: "f.circle.fill", url: URL(string: shelter.facebook))
                contactLink(label: t("shelter.website", "Сайт"), icon: "globe", url: URL(string: shelter.website))
            }
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func contactLink(label: String, icon: String, url: URL?) -> some View {
        if let url, !(url.absoluteString.isEmpty) {
            Link(destination: url) {
                Label(label, systemImage: icon)
                    .font(.subheadline.weight(.semibold))
            }
        }
    }
}

/// Simple wrapping chip row for the services list.
struct FlowChips: View {
    let items: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows(), id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row, id: \.self) { item in
                        Label(item, systemImage: "checkmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                }
            }
        }
    }

    /// Greedily chunk into rows of up to three to approximate wrapping.
    private func rows() -> [[String]] {
        stride(from: 0, to: items.count, by: 3).map {
            Array(items[$0..<min($0 + 3, items.count)])
        }
    }
}
