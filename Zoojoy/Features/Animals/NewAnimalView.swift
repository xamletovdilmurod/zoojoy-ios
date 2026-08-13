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
    @Published var goodWithKids = false
    @Published var goodWithPets = false
    @Published var hypoallergenic = false
    @Published var energyLevel: String?        // low | medium | high
    @Published var microchip = ""
    @Published var listingType = "free"        // adoption | free | sale | lost
    @Published var price = ""
    @Published var city = "Ташкент"

    @Published var pickerItems: [PhotosPickerItem] = []
    @Published var images: [AnimalsAPI.UploadImage] = []
    @Published var previews: [UIImage] = []

    // On-device identifier suggestion from the primary photo (non-destructive).
    @Published var suggestedSpecies: String?
    @Published var suggestedBreed: String?
    // On-device advisory photo check (never blocks; server stays authoritative).
    @Published var moderationNote: String?

    @Published var busy = false
    @Published var error: String?

    func loadPickedImages() async {
        let loaded = await PhotoLoader.load(pickerItems, limit: 5)
        images = loaded
        previews = loaded.compactMap { UIImage(data: $0.data) }
        guard let hero = previews.first else {
            suggestedSpecies = nil; suggestedBreed = nil; moderationNote = nil
            return
        }
        if let guess = await PetIdentifier.identify(hero) {
            suggestedSpecies = guess.species
            suggestedBreed = guess.breed
        } else {
            suggestedSpecies = nil; suggestedBreed = nil
        }
        moderationNote = (await Moderation.check(hero)).advice
    }

    /// Validates the given step. Returns an error string when blocked.
    func validate(step: Int) -> String? {
        switch step {
        case 1: return species == nil ? t("create.whoHomeSub", "Выбери вид животного") : nil
        case 2:
            if title.trimmingCharacters(in: .whitespaces).isEmpty { return t("create.needTitle", "Введи имя / заголовок") }
            if gender == nil { return t("create.needGender", "Укажи пол") }
            return nil
        case 4:
            if listingType == "sale" && price.isEmpty { return t("create.needPrice", "Укажи цену") }
            if images.isEmpty { return t("create.needPhoto", "Добавь хотя бы одно фото питомца.") }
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
            goodWithKids: goodWithKids,
            goodWithPets: goodWithPets,
            hypoallergenic: hypoallergenic,
            energyLevel: energyLevel,
            microchip: microchip.trimmingCharacters(in: .whitespaces).nilIfEmpty,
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
    @Environment(\.router) private var router

    /// Set to the created slug when listing_type was "lost", so the
    /// caller can route into the lost report after dismissal.
    var onCreatedLost: ((String) -> Void)? = nil

    /// Fired with the freshly-created listing so the caller can drop it
    /// into the feed instantly (optimistic) and show a thank-you toast.
    var onCreated: ((AnimalDetail) -> Void)? = nil

    /// Fired as the wizard closes (cancel or after create), so the caller
    /// can clear any "creating…" state it set before opening.
    var onClose: (() -> Void)? = nil

    /// Close via the outer router when pushed (a slide-in page), else fall
    /// back to the SwiftUI dismiss when presented as a sheet.
    private func close() {
        onClose?()
        if let router { router.pop() } else { dismiss() }
    }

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
                .zjScreen()
                footer
            }
            .dismissKeyboardOnTap()
            .navigationTitle(t("create.newListing", "Новое объявление"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(step == 1 ? t("common.cancel", "Отмена") : t("common.back", "Назад")) {
                        if step == 1 { close() }
                        else { withAnimation(.easeInOut(duration: 0.3)) { step -= 1 } }
                    }
                }
            }
            .alert(t("create.wait", "Подожди-ка"), isPresented: Binding(
                get: { validationMessage != nil }, set: { if !$0 { validationMessage = nil } }
            )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(validationMessage ?? "") }
            .alert(t("common.error", "Ошибка"), isPresented: Binding(
                get: { model.error != nil }, set: { if !$0 { model.error = nil } }
            )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.error ?? "") }
        }
    }

    // MARK: Steps

    private var stepSpecies: some View {
        Section(t("create.whoHome", "Кто ищет дом?")) {
            Picker(t("create.speciesLabel", "Вид животного"), selection: $model.species) {
                Text(t("create.notSelected", "Не выбрано")).tag(String?.none)
                Text(t("create.dog", "Собака")).tag(String?.some("dog"))
                Text(t("create.cat", "Кошка")).tag(String?.some("cat"))
                Text(t("create.otherSpecies", "Другое")).tag(String?.some("other"))
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private var stepBasics: some View {
        Group {
            Section(t("create.getAcquainted", "Познакомимся")) {
                TextField(t("create.titleLabel", "Имя / заголовок*"), text: $model.title)
                TextField(t("create.breedHint", "Порода (метис, британская…)"), text: $model.breed)
                TextField(t("create.ageMonths", "Возраст (месяцев)"), text: $model.ageMonths)
                    .keyboardType(.numberPad)
            }
            Section(t("create.gender", "Пол*")) {
                Picker(t("create.genderLabel", "Пол"), selection: $model.gender) {
                    Text(t("create.genderNone", "—")).tag(String?.none)
                    Text(t("create.maleShort", "Мальчик")).tag(String?.some("male"))
                    Text(t("create.femaleShort", "Девочка")).tag(String?.some("female"))
                }.pickerStyle(.segmented)
            }
            Section(t("create.size", "Размер")) {
                Picker(t("create.size", "Размер"), selection: $model.size) {
                    Text(t("create.small", "Мал.")).tag("small")
                    Text(t("create.medium", "Сред.")).tag("medium")
                    Text(t("create.large", "Больш.")).tag("large")
                }.pickerStyle(.segmented)
            }
            Section(t("create.color", "Цвет / окрас")) {
                TextField(t("create.colorHint", "Рыжий, чёрно-белый…"), text: $model.color)
            }
        }
    }

    private var stepStory: some View {
        Group {
            Section(t("volunteer.descLabel", "Описание")) {
                TextField(t("create.descHint", "Характер, привычки, чем любит заниматься…"),
                          text: $model.description, axis: .vertical)
                    .lineLimit(5...10)
            }
            Section(t("create.specialNeeds", "Особые потребности")) {
                TextField(t("create.specialNeedsHint", "Диета, лекарства, особенности…"),
                          text: $model.specialNeeds, axis: .vertical)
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
        }
    }

    private var stepPhotosAndType: some View {
        Group {
            Section("\(t("create.photoLabel", "Фото*")) (\(model.images.count)/5) — \(t("create.firstIsPrimary", "первое станет главным"))") {
                PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 5,
                             matching: .images) {
                    Label(t("create.pickPhoto", "Выбрать фото"), systemImage: "photo.on.rectangle")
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
                                        Text(t("create.primaryBadge", "ГЛАВНОЕ")).font(.system(size: 8).bold())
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
                if let breed = model.suggestedBreed {
                    Button {
                        model.breed = breed
                        if let sp = model.suggestedSpecies, model.species != sp { model.species = sp }
                        model.suggestedBreed = nil
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles").foregroundStyle(.pink)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t("create.aiGuessLabel", "Похоже на породу")).font(.caption).foregroundStyle(.secondary)
                                Text(breed).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            }
                            Spacer()
                            Text(t("create.aiFill", "Заполнить")).font(.caption.weight(.bold)).foregroundStyle(.pink)
                        }
                    }
                    .buttonStyle(.plain)
                }
                if let note = model.moderationNote {
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Section(t("create.listingLabel", "Тип объявления")) {
                Picker(t("create.listingTypeLabel", "Тип"), selection: $model.listingType) {
                    Text(t("catalog.adoption", "Усыновление")).tag("adoption")
                    Text(t("catalog.free", "Бесплатно")).tag("free")
                    Text(t("catalog.sale", "Продажа")).tag("sale")
                    Text(t("create.lost", "Потерялся")).tag("lost")
                }.pickerStyle(.inline).labelsHidden()
            }
            if model.listingType == "lost" {
                Section {
                    Text(t("create.lostNote", "После публикации откроется форма о пропаже: где видели в последний раз, контакты и вознаграждение. Пуш-оповещение уйдёт всем в вашем городе."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if model.listingType == "sale" {
                Section(t("create.priceLabel", "Цена (сум)*")) {
                    TextField("2 500 000", text: $model.price).keyboardType(.numberPad)
                }
            }
            Section(t("create.cityLabel", "Город")) {
                TextField(t("create.cityHint", "Ташкент"), text: $model.city)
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
                        close()
                    }
                }
            }
        } label: {
            HStack {
                if model.busy { ProgressView().tint(.white) }
                else {
                    Text(step < 4 ? t("common.next", "Далее")
                         : model.listingType == "lost" ? t("create.nextLost", "Далее: о пропаже") : t("volunteer.publish", "Опубликовать"))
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
