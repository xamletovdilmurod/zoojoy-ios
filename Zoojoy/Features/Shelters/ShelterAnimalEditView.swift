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
            error = "Введите имя / заголовок."
            return
        }
        saving = true
        defer { saving = false }
        let images = await PhotoLoader.load(newPickerItems, limit: 5)
        do {
            if isNew {
                guard !images.isEmpty else {
                    error = "Добавьте хотя бы одну фотографию питомца — без фото карточка не будет опубликована."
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
            if existingImages.count <= 1 { error = "Нужно хотя бы одно фото." }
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

    private let speciesOptions = [("dog", "Собака"), ("cat", "Кошка"), ("other", "Другое")]
    private let genderOptions = [("male", "Мальчик"), ("female", "Девочка")]

    var body: some View {
        Form {
            photoSection

            Section {
                TextField("Имя / заголовок", text: $model.title)
                Picker("Вид", selection: $model.species) {
                    ForEach(speciesOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                TextField("Порода", text: $model.breed)
                TextField("Возраст (мес.)", text: $model.ageText)
                    .keyboardType(.numberPad)
                Picker("Пол", selection: $model.gender) {
                    ForEach(genderOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
            }

            Section("Описание") {
                TextEditor(text: $model.descriptionText)
                    .frame(minHeight: 120)
            }

            if !model.isNew {
                Section("Статус") {
                    Picker("Статус", selection: $model.status) {
                        Text("Активно").tag("active")
                        Text("Архив").tag("closed")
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
                        Text(model.isNew ? "Создать" : "Сохранить")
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
                            Label("Удалить карточку", systemImage: "trash")
                        }
                    }
                    .disabled(model.deleting)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(model.isNew ? "Новый питомец" : "Редактировать")
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .task { if !model.isNew && model.existingImages.isEmpty { await model.load() } }
        .onChange(of: model.done) { _, done in if done { dismiss() } }
        .alert("Ошибка", isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.error ?? "")
        }
        .confirmationDialog("Удалить карточку?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { Task { await model.deleteAnimal() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Питомец будет удалён из каталога. Это действие нельзя отменить.")
        }
    }

    private var photoSection: some View {
        Section("Фото (\(model.imageCount)/5)") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(model.existingImages.enumerated()), id: \.element.id) { idx, image in
                        ZStack(alignment: .topLeading) {
                            PetAsyncImage(url: image.url)
                                .frame(width: 80, height: 80)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            if image.isPrimary {
                                Text("ГЛАВНОЕ")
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
                                Text("Добавить").font(.caption2)
                            }
                            .frame(width: 80, height: 80)
                            .foregroundStyle(.tint)
                            .background(Color(.secondarySystemBackground),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            if !model.newPickerItems.isEmpty {
                Text("Выбрано новых: \(model.newPickerItems.count)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
