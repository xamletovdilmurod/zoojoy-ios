import SwiftUI
import PhotosUI

@MainActor
final class EditAnimalViewModel: ObservableObject {
    @Published var detail: AnimalDetail?
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var busy = false
    @Published var savedOK = false

    @Published var title = ""
    @Published var description = ""
    @Published var breed = ""
    @Published var city = ""
    @Published var price = ""
    @Published var specialNeeds = ""
    @Published var isVaccinated = false
    @Published var isSterilized = false
    @Published var goodWithKids = false
    @Published var goodWithPets = false
    @Published var hypoallergenic = false
    @Published var energyLevel: String?
    @Published var microchip = ""

    @Published var pickerItems: [PhotosPickerItem] = []

    let slug: String
    init(slug: String) { self.slug = slug }

    func load() async {
        loading = true; error = nil
        do {
            let d = try await AnimalsAPI.fetchAnimal(slug: slug)
            detail = d
            title = d.title
            description = d.description
            breed = d.breed
            city = d.city
            price = d.price.map { String(Int($0)) } ?? ""
            specialNeeds = d.specialNeeds
            isVaccinated = d.isVaccinated
            isSterilized = d.isSterilized
            goodWithKids = d.goodWithKids
            goodWithPets = d.goodWithPets
            hypoallergenic = d.hypoallergenic
            energyLevel = d.energyLevel
            microchip = d.microchip ?? ""
        } catch { self.error = zjErrorMessage(error) }
        loading = false
    }

    func save() async -> Bool {
        busy = true; defer { busy = false }
        let patch = AnimalsAPI.AnimalPatch(
            title: title.trimmingCharacters(in: .whitespaces),
            description: description.trimmingCharacters(in: .whitespaces),
            price: price.isEmpty ? nil : Int(price),
            breed: breed.trimmingCharacters(in: .whitespaces),
            city: city.trimmingCharacters(in: .whitespaces).isEmpty
                ? "Ташкент" : city.trimmingCharacters(in: .whitespaces),
            isVaccinated: isVaccinated,
            isSterilized: isSterilized,
            specialNeeds: specialNeeds.trimmingCharacters(in: .whitespaces),
            goodWithKids: goodWithKids,
            goodWithPets: goodWithPets,
            hypoallergenic: hypoallergenic,
            energyLevel: energyLevel,
            microchip: microchip.trimmingCharacters(in: .whitespaces)
        )
        do { detail = try await AnimalsAPI.patchAnimal(slug: slug, patch); return true }
        catch { actionError = zjErrorMessage(error); return false }
    }

    func addPickedImages() async {
        let existing = detail?.images.count ?? 0
        let remaining = max(0, 5 - existing)
        guard remaining > 0 else {
            actionError = t("editAnimal.maxPhotos", "Максимум 5 фото. Удали одно, чтобы добавить новое.")
            pickerItems = []
            return
        }
        let loaded = await PhotoLoader.load(pickerItems, limit: remaining)
        pickerItems = []
        guard !loaded.isEmpty else { return }
        busy = true; defer { busy = false }
        do { detail = try await AnimalsAPI.addAnimalImages(slug: slug, images: loaded) }
        catch { actionError = zjErrorMessage(error) }
    }

    func removeImage(_ imageId: Int) async {
        guard (detail?.images.count ?? 0) > 1 else {
            actionError = t("editAnimal.needOnePhoto", "Нужно хотя бы одно фото.")
            return
        }
        busy = true
        do {
            try await AnimalsAPI.deleteAnimalImage(slug: slug, imageId: imageId)
            await load()
            busy = false
        } catch {
            actionError = zjErrorMessage(error)
            busy = false
        }
    }
}

/// Public entry point — edit an existing listing (fields + photos).
struct EditAnimalView: View {
    @StateObject private var model: EditAnimalViewModel
    var onSaved: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    init(slug: String, onSaved: @escaping () -> Void = {}) {
        _model = StateObject(wrappedValue: EditAnimalViewModel(slug: slug))
        self.onSaved = onSaved
    }

    var body: some View {
        Group {
            if let d = model.detail {
                form(d)
            } else if model.loading {
                ScrollView { SkeletonList(count: 5, style: .row) }
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                Color.clear
            }
        }
        .zjScreen()
        .overlay(alignment: .top) { savedToast }
        .navigationTitle(t("common.edit", "Редактировать"))
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .task { if model.detail == nil { await model.load() } }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
    }

    @ViewBuilder
    private var savedToast: some View {
        if model.savedOK {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.title3)
                Text(t("editAnimal.saved", "Изменения сохранены"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            .padding(.top, 10)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func form(_ d: AnimalDetail) -> some View {
        Form {
            Section("\(t("attachment.photo", "Фото")) (\(d.images.count)/5)") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(d.images) { img in
                            ZStack(alignment: .topTrailing) {
                                PetAsyncImage(url: img.url)
                                    .frame(width: 84, height: 84)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                Button {
                                    Task { await model.removeImage(img.id) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.white, .red)
                                }
                                .padding(2)
                                if img.isPrimary {
                                    Text(t("create.primaryBadge", "ГЛАВНОЕ")).font(.system(size: 8).bold())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 4).padding(.vertical, 2)
                                        .background(.pink, in: RoundedRectangle(cornerRadius: 4))
                                        .padding(4)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                                               alignment: .bottomLeading)
                                }
                            }
                        }
                    }
                }
                if d.images.count < 5 {
                    PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 5 - d.images.count,
                                 matching: .images) {
                        Label(t("editAnimal.addPhoto", "Добавить фото"), systemImage: "plus")
                    }
                    .onChange(of: model.pickerItems) { _, items in
                        if !items.isEmpty { Task { await model.addPickedImages() } }
                    }
                }
            }

            Section(t("volunteer.titleLabel", "Заголовок")) {
                TextField(t("volunteer.titleLabel", "Заголовок"), text: $model.title)
            }
            Section(t("volunteer.descLabel", "Описание")) {
                TextField(t("volunteer.descLabel", "Описание"), text: $model.description, axis: .vertical).lineLimit(4...10)
            }
            Section(t("create.breed", "Порода")) {
                TextField(t("create.breed", "Порода"), text: $model.breed)
            }
            Section(t("create.cityLabel", "Город")) {
                TextField(t("create.cityLabel", "Город"), text: $model.city)
            }
            if d.listingType == .sale {
                Section(t("editAnimal.priceLabel", "Цена (сум)")) {
                    TextField(t("editAnimal.price", "Цена"), text: $model.price).keyboardType(.numberPad)
                }
            }
            Section(t("create.specialNeeds", "Особые потребности")) {
                TextField(t("create.specialNeeds", "Особые потребности"), text: $model.specialNeeds, axis: .vertical)
                    .lineLimit(2...5)
            }

            Section(t("create.health", "Здоровье")) {
                Toggle(t("create.vaccinatedPlain", "Привит(а)"), isOn: $model.isVaccinated)
                Toggle(t("create.sterilizedPlain", "Стерилизован(а)"), isOn: $model.isSterilized)
                Toggle(t("create.hypoallergenic", "Гипоаллергенный"), isOn: $model.hypoallergenic)
                TextField(t("create.microchip", "Микрочип (номер)"), text: $model.microchip)
            }
            Section(t("create.temperament", "Характер и совместимость")) {
                Toggle(t("create.goodWithKids", "Ладит с детьми"), isOn: $model.goodWithKids)
                Toggle(t("create.goodWithPets", "Ладит с другими животными"), isOn: $model.goodWithPets)
                Picker(t("create.energyLevel", "Уровень энергии"), selection: $model.energyLevel) {
                    Text(t("create.energyNone", "—")).tag(String?.none)
                    Text(t("create.energyLow", "Низкий")).tag(String?.some("low"))
                    Text(t("create.energyMedium", "Средний")).tag(String?.some("medium"))
                    Text(t("create.energyHigh", "Высокий")).tag(String?.some("high"))
                }.pickerStyle(.segmented)
            }

            Section {
                Button {
                    Task {
                        if await model.save() {
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                model.savedOK = true
                            }
                            try? await Task.sleep(nanoseconds: 900_000_000)
                            onSaved()
                            dismiss()
                        }
                    }
                } label: {
                    HStack {
                        if model.busy { ProgressView() } else { Text(t("common.save", "Сохранить")).bold() }
                    }.frame(maxWidth: .infinity)
                }
                .disabled(model.busy || model.savedOK)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
