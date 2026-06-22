import SwiftUI
import PhotosUI

@MainActor
final class ShelterAnimalEditViewModel: ObservableObject {
    let slug: String?
    var isNew: Bool { slug == nil }

    @Published var title = ""
    @Published var species = "dog"          // cat | dog | other
    @Published var breed = ""
    @Published var ageText = ""
    @Published var gender = "male"          // male | female
    @Published var descriptionText = ""
    @Published var status = "active"        // active | closed

    @Published var existingImages: [AnimalDetail.AnimalImage] = []
    @Published var newPickerItems: [PhotosPickerItem] = []

    @Published var loading = false
    @Published var saving = false
    @Published var deleting = false
    @Published var error: String?
    @Published var done = false

    init(slug: String?) { self.slug = slug }

    var imageCount: Int { existingImages.count + newPickerItems.count }

    func load() async {
        guard let slug else { return }
        loading = true
        do {
            let detail = try await AnimalsAPI.fetchAnimal(slug: slug)
            title = detail.title
            species = detail.species.rawValue
            breed = detail.breed
            ageText = detail.ageMonths.map(String.init) ?? ""
            gender = detail.gender
            descriptionText = detail.description
            status = detail.status == "closed" ? "closed" : "active"
            existingImages = detail.images
        } catch {
            self.error = zjErrorMessage(error)
        }
        loading = false
    }

    func save() async {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            error = t("shelters.edit.titleRequired", "Введите имя / заголовок.")
            return
        }
        saving = true
        defer { saving = false }
        let images = await PhotoLoader.load(newPickerItems, limit: 5)
        do {
            if isNew {
                guard !images.isEmpty else {
                    error = t("shelters.edit.photoRequired", "Добавьте хотя бы одну фотографию питомца — без фото карточка не будет опубликована.")
                    return
                }
                _ = try await AnimalsAPI.createAnimal(.init(
                    title: trimmed, species: species, breed: breed.isEmpty ? nil : breed,
                    ageMonths: Int(ageText), gender: gender, size: nil, color: nil,
                    description: descriptionText, listingType: "adoption", price: nil,
                    city: "Ташкент", isVaccinated: false, isSterilized: false,
                    specialNeeds: nil, images: images))
            } else if let slug {
                _ = try await AnimalsAPI.patchAnimal(slug: slug, .init(
                    title: trimmed, description: descriptionText, price: nil, status: status,
                    listingType: nil, breed: breed.isEmpty ? nil : breed, city: nil,
                    ageMonths: Int(ageText), isVaccinated: nil, isSterilized: nil, specialNeeds: nil))
                if !images.isEmpty {
                    _ = try await AnimalsAPI.addAnimalImages(slug: slug, images: images)
                }
            }
            done = true
        } catch {
            self.error = zjErrorMessage(error)
        }
    }

    func deleteImage(_ image: AnimalDetail.AnimalImage) async {
        guard let slug, existingImages.count > 1 else {
            if existingImages.count <= 1 { error = t("shelters.edit.oneePhotoMin", "Нужно хотя бы одно фото.") }
            return
        }
        do {
            try await AnimalsAPI.deleteAnimalImage(slug: slug, imageId: image.id)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                existingImages.removeAll { $0.id == image.id }
            }
        } catch {
            self.error = zjErrorMessage(error)
        }
    }

    func deleteAnimal() async {
        guard let slug else { return }
        deleting = true
        defer { deleting = false }
        do {
            try await AnimalsAPI.deleteAnimal(slug: slug)
            done = true
        } catch {
            self.error = zjErrorMessage(error)
        }
    }
}

/// Create or edit a shelter animal card. `slug == nil` is the create
/// flow (`animals/new.tsx`); a slug is the edit flow
/// (`animals/[id]/edit.tsx`). City / listing type are fixed for shelter
/// cards (Ташкент / adoption) per the RN create screen.
struct ShelterAnimalEditView: View {
    @StateObject private var model: ShelterAnimalEditViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    init(slug: String?) {
        _model = StateObject(wrappedValue: ShelterAnimalEditViewModel(slug: slug))
    }

    private var speciesOptions: [(String, String)] {
        [("dog", t("create.dog", "Собака")),
         ("cat", t("create.cat", "Кошка")),
         ("other", t("create.otherSpecies", "Другое"))]
    }
    private var genderOptions: [(String, String)] {
        [("male", t("create.male", "Мальчик")),
         ("female", t("create.female", "Девочка"))]
    }

    var body: some View {
        Form {
            photoSection

            Section {
                TextField(t("shelters.edit.titleField", "Имя / заголовок"), text: $model.title)
                Picker(t("create.speciesLabel", "Вид"), selection: $model.species) {
                    ForEach(speciesOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                TextField(t("create.breed", "Порода"), text: $model.breed)
                TextField(t("shelters.edit.ageMonths", "Возраст (мес.)"), text: $model.ageText)
                    .keyboardType(.numberPad)
                Picker(t("create.genderLabel", "Пол"), selection: $model.gender) {
                    ForEach(genderOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
            }

            Section(t("volunteer.descLabel", "Описание")) {
                TextEditor(text: $model.descriptionText)
                    .frame(minHeight: 120)
            }

            if !model.isNew {
                Section(t("shelters.edit.statusLabel", "Статус")) {
                    Picker(t("shelters.edit.statusLabel", "Статус"), selection: $model.status) {
                        Text(t("shelters.edit.statusActive", "Активно")).tag("active")
                        Text(t("catalog.archive", "Архив")).tag("closed")
                    }
                    .pickerStyle(.segmented)
                }
            }

            Section {
                Button {
                    Task { await model.save() }
                } label: {
                    HStack {
                        if model.saving { ProgressView() }
                        Text(model.isNew ? t("shelters.edit.create", "Создать") : t("common.save", "Сохранить"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(model.saving)
            }

            if !model.isNew {
                Section {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        HStack {
                            if model.deleting { ProgressView() }
                            Label(t("shelters.edit.deleteCard", "Удалить карточку"), systemImage: "trash")
                        }
                    }
                    .disabled(model.deleting)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(model.isNew ? t("shelters.edit.newPet", "Новый питомец") : t("common.edit", "Редактировать"))
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .task { if !model.isNew && model.existingImages.isEmpty { await model.load() } }
        .onChange(of: model.done) { _, done in if done { dismiss() } }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: {
            Text(model.error ?? "")
        }
        .confirmationDialog(t("shelters.edit.deleteCardConfirm", "Удалить карточку?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(t("common.delete", "Удалить"), role: .destructive) { Task { await model.deleteAnimal() } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(t("shelters.edit.deleteCardMessage", "Питомец будет удалён из каталога. Это действие нельзя отменить."))
        }
        .zjScreen()
    }

    private var photoSection: some View {
        Section(t("shelters.edit.photoCount", "Фото") + " (\(model.imageCount)/5)") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(model.existingImages.enumerated()), id: \.element.id) { idx, image in
                        ZStack(alignment: .topLeading) {
                            PetAsyncImage(url: image.url)
                                .frame(width: 80, height: 80)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            if image.isPrimary {
                                Text(t("create.primaryBadge", "ГЛАВНОЕ"))
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4).padding(.vertical, 2)
                                    .background(.pink, in: Capsule())
                                    .padding(3)
                            }
                            Button {
                                Task { await model.deleteImage(image) }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.white, .red)
                            }
                            .offset(x: 64, y: -6)
                        }
                    }
                    if model.imageCount < 5 {
                        PhotosPicker(selection: $model.newPickerItems,
                                     maxSelectionCount: 5 - model.imageCount,
                                     matching: .images) {
                            VStack(spacing: 4) {
                                Image(systemName: "plus")
                                Text(t("create.addPhoto", "Добавить")).font(.caption2)
                            }
                            .frame(width: 80, height: 80)
                            .foregroundStyle(.tint)
                            .background(Color.zjElevated,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            if !model.newPickerItems.isEmpty {
                Text(t("shelters.edit.newSelected", "Выбрано новых:") + " \(model.newPickerItems.count)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
