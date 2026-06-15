import SwiftUI
import PhotosUI

@MainActor
final class NewAnimalViewModel: ObservableObject {
    @Published var species: String?            // cat | dog | other
    @Published var title = ""
    @Published var breed = ""
    @Published var ageMonths = ""
    @Published var gender: String?             // male | female
    @Published var size = "medium"             // small | medium | large
    @Published var color = ""
    @Published var description = ""
    @Published var specialNeeds = ""
    @Published var isVaccinated = false
    @Published var isSterilized = false
    @Published var listingType = "free"        // adoption | free | sale | lost
    @Published var price = ""
    @Published var city = "Ташкент"

    @Published var pickerItems: [PhotosPickerItem] = []
    @Published var images: [AnimalsAPI.UploadImage] = []
    @Published var previews: [UIImage] = []

    @Published var busy = false
    @Published var error: String?

    func loadPickedImages() async {
        let loaded = await PhotoLoader.load(pickerItems, limit: 5)
        images = loaded
        previews = loaded.compactMap { UIImage(data: $0.data) }
    }

    /// Validates the given step. Returns an error string when blocked.
    func validate(step: Int) -> String? {
        switch step {
        case 1: return species == nil ? "Выбери вид животного" : nil
        case 2:
            if title.trimmingCharacters(in: .whitespaces).isEmpty { return "Введи имя / заголовок" }
            if gender == nil { return "Укажи пол" }
            return nil
        case 4:
            if listingType == "sale" && price.isEmpty { return "Укажи цену" }
            if images.isEmpty { return "Добавь хотя бы одно фото питомца." }
            return nil
        default: return nil
        }
    }

    func submit() async -> AnimalDetail? {
        guard let species, let gender else { return nil }
        busy = true; defer { busy = false }
        let payload = AnimalsAPI.NewAnimalPayload(
            title: title.trimmingCharacters(in: .whitespaces),
            species: species,
            breed: breed.trimmingCharacters(in: .whitespaces).nilIfEmpty,
            ageMonths: Int(ageMonths),
            gender: gender,
            size: size,
            color: color.trimmingCharacters(in: .whitespaces).nilIfEmpty,
            description: description.trimmingCharacters(in: .whitespaces),
            // "lost" is a UI-only flow; the card is created as `free`,
            // the lost report is filed on the next screen.
            listingType: listingType == "lost" ? "free" : listingType,
            price: listingType == "sale" ? Int(price) : nil,
            city: city.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? "Ташкент",
            isVaccinated: isVaccinated,
            isSterilized: isSterilized,
            specialNeeds: specialNeeds.trimmingCharacters(in: .whitespaces).nilIfEmpty,
            images: images
        )
        do { return try await AnimalsAPI.createAnimal(payload) }
        catch { self.error = zjErrorMessage(error); return nil }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Public entry point — 4-step new-listing wizard with photo upload.
struct NewAnimalView: View {
    @StateObject private var model = NewAnimalViewModel()
    @State private var step = 1
    @State private var validationMessage: String?
    @Environment(\.dismiss) private var dismiss

    /// Set to the created slug when listing_type was "lost", so the
    /// caller can route into the lost report after dismissal.
    var onCreatedLost: ((String) -> Void)? = nil

    /// Fired with the freshly-created listing so the caller can drop it
    /// into the feed instantly (optimistic) and show a thank-you toast.
    var onCreated: ((AnimalDetail) -> Void)? = nil

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ProgressView(value: Double(step), total: 4).padding(.horizontal).padding(.top, 8)
                Form {
                    switch step {
                    case 1: stepSpecies
                    case 2: stepBasics
                    case 3: stepStory
                    default: stepPhotosAndType
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                footer
            }
            .dismissKeyboardOnTap()
            .navigationTitle("Новое объявление")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(step == 1 ? "Отмена" : "Назад") {
                        if step == 1 { dismiss() }
                        else { withAnimation(.easeInOut(duration: 0.3)) { step -= 1 } }
                    }
                }
            }
            .alert("Подожди-ка", isPresented: Binding(
                get: { validationMessage != nil }, set: { if !$0 { validationMessage = nil } }
            )) { Button("OK", role: .cancel) {} } message: { Text(validationMessage ?? "") }
            .alert("Ошибка", isPresented: Binding(
                get: { model.error != nil }, set: { if !$0 { model.error = nil } }
            )) { Button("OK", role: .cancel) {} } message: { Text(model.error ?? "") }
        }
    }

    // MARK: Steps

    private var stepSpecies: some View {
        Section("Кто ищет дом?") {
            Picker("Вид животного", selection: $model.species) {
                Text("Не выбрано").tag(String?.none)
                Text("Собака").tag(String?.some("dog"))
                Text("Кошка").tag(String?.some("cat"))
                Text("Другое").tag(String?.some("other"))
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private var stepBasics: some View {
        Group {
            Section("Познакомимся") {
                TextField("Имя / заголовок*", text: $model.title)
                TextField("Порода (метис, британская…)", text: $model.breed)
                TextField("Возраст (месяцев)", text: $model.ageMonths)
                    .keyboardType(.numberPad)
            }
            Section("Пол*") {
                Picker("Пол", selection: $model.gender) {
                    Text("—").tag(String?.none)
                    Text("Мальчик").tag(String?.some("male"))
                    Text("Девочка").tag(String?.some("female"))
                }.pickerStyle(.segmented)
            }
            Section("Размер") {
                Picker("Размер", selection: $model.size) {
                    Text("Мал.").tag("small")
                    Text("Сред.").tag("medium")
                    Text("Больш.").tag("large")
                }.pickerStyle(.segmented)
            }
            Section("Цвет / окрас") {
                TextField("Рыжий, чёрно-белый…", text: $model.color)
            }
        }
    }

    private var stepStory: some View {
        Group {
            Section("Описание") {
                TextField("Характер, привычки, чем любит заниматься…",
                          text: $model.description, axis: .vertical)
                    .lineLimit(5...10)
            }
            Section("Особые потребности") {
                TextField("Диета, лекарства, особенности…",
                          text: $model.specialNeeds, axis: .vertical)
                    .lineLimit(2...5)
            }
            Section("Здоровье") {
                Toggle("Привит(а)", isOn: $model.isVaccinated)
                Toggle("Стерилизован(а)", isOn: $model.isSterilized)
            }
        }
    }

    private var stepPhotosAndType: some View {
        Group {
            Section("Фото* (\(model.images.count)/5) — первое станет главным") {
                PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 5,
                             matching: .images) {
                    Label("Выбрать фото", systemImage: "photo.on.rectangle")
                }
                .onChange(of: model.pickerItems) { _, _ in
                    Task { await model.loadPickedImages() }
                }
                if !model.previews.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(Array(model.previews.enumerated()), id: \.offset) { i, img in
                                ZStack(alignment: .topLeading) {
                                    Image(uiImage: img).resizable().scaledToFill()
                                        .frame(width: 84, height: 84)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                    if i == 0 {
                                        Text("ГЛАВНОЕ").font(.system(size: 8).bold())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 4).padding(.vertical, 2)
                                            .background(.pink, in: RoundedRectangle(cornerRadius: 4))
                                            .padding(4)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Section("Тип объявления") {
                Picker("Тип", selection: $model.listingType) {
                    Text("Усыновление").tag("adoption")
                    Text("Бесплатно").tag("free")
                    Text("Продажа").tag("sale")
                    Text("Потерялся").tag("lost")
                }.pickerStyle(.inline).labelsHidden()
            }
            if model.listingType == "lost" {
                Section {
                    Text("После публикации откроется форма о пропаже: где видели в последний раз, контакты и вознаграждение. Пуш-оповещение уйдёт всем в вашем городе.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if model.listingType == "sale" {
                Section("Цена (сум)*") {
                    TextField("2 500 000", text: $model.price).keyboardType(.numberPad)
                }
            }
            Section("Город") {
                TextField("Ташкент", text: $model.city)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        Button {
            if let msg = model.validate(step: step) { validationMessage = msg; return }
            if step < 4 { withAnimation(.easeInOut(duration: 0.3)) { step += 1 }; return }
            Task {
                if let created = await model.submit() {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        if model.listingType == "lost" {
                            onCreatedLost?(created.slug)
                        } else {
                            onCreated?(created)
                        }
                        dismiss()
                    }
                }
            }
        } label: {
            HStack {
                if model.busy { ProgressView().tint(.white) }
                else {
                    Text(step < 4 ? "Далее"
                         : model.listingType == "lost" ? "Далее: о пропаже" : "Опубликовать")
                }
            }
            .font(.headline).frame(maxWidth: .infinity).padding()
            .background(.tint, in: RoundedRectangle(cornerRadius: 16))
            .foregroundStyle(.white)
        }
        .disabled(model.busy)
        .padding()
    }
}
