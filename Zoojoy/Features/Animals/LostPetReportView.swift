import SwiftUI
import PhotosUI
import CoreLocation

@MainActor
final class LostPetReportViewModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var existing: LostPetReport?
    @Published var loadingExisting = true

    @Published var label = ""
    @Published var notes = ""
    @Published var contact = ""
    @Published var reward = ""
    @Published var coords: CLLocationCoordinate2D?
    @Published var pickerItem: PhotosPickerItem?
    @Published var photo: AnimalsAPI.UploadImage?
    @Published var photoPreview: UIImage?

    @Published var busy = false
    @Published var error: String?
    @Published var doneMessage: String?

    let slug: String
    let city: String
    private let locationManager = CLLocationManager()

    init(slug: String, city: String) {
        self.slug = slug
        self.city = city
        super.init()
        locationManager.delegate = self
    }

    func loadExisting() async {
        loadingExisting = true
        do {
            let all = try await AnimalsAPI.listLostPets(city: city.isEmpty ? nil : city)
            existing = all.first { $0.animal.slug == slug && $0.status == .active }
        } catch { /* form path still works if lookup fails */ }
        loadingExisting = false
    }

    func loadPickedPhoto() async {
        guard let item = pickerItem,
              let data = try? await item.loadTransferable(type: Data.self) else { return }
        photo = .init(data: data, filename: "lost.jpg", mime: "image/jpeg")
        photoPreview = UIImage(data: data)
    }

    func captureLocation() {
        locationManager.requestWhenInUseAuthorization()
        locationManager.requestLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.first else { return }
        Task { @MainActor in self.coords = loc.coordinate }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    func submit() async -> Bool {
        let input = AnimalsAPI.LostPetReportInput(
            lastSeenLabel: label.trimmingCharacters(in: .whitespaces),
            lastSeenLat: coords?.latitude,
            lastSeenLon: coords?.longitude,
            lastSeenAt: Date(),
            notes: notes.trimmingCharacters(in: .whitespaces),
            contact: contact.trimmingCharacters(in: .whitespaces),
            rewardSum: Double(reward) ?? 0,
            photo: photo
        )
        busy = true
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            doneMessage = t("lostPets.report.notifying", "Уведомляем пользователей Zoojoy в вашем городе…")
        }
        do {
            let r = try await AnimalsAPI.reportLostPet(slug: slug, input)
            busy = false
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                doneMessage = "\(t("lostPets.report.notifiedPrefix", "Уведомлено")) \(r.notifiedCount) \(pluralRu(r.notifiedCount, "человек", "человека", "человек")) \(t("lostPets.report.inYourCity", "в вашем городе"))."
            }
            return true
        } catch {
            busy = false
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { doneMessage = nil }
            self.error = zjErrorMessage(error)
            return false
        }
    }

    func resolve(_ status: String) async -> Bool {
        guard let existing else { return false }
        let snapshot = existing
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { self.existing = nil }
        do { _ = try await AnimalsAPI.resolveLostPet(reportId: snapshot.id, status: status); return true }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { self.existing = snapshot }
            self.error = zjErrorMessage(error)
            return false
        }
    }
}

/// Owner files (or resolves) a city-wide lost-pet alert for this pet.
struct LostPetReportView: View {
    @StateObject private var model: LostPetReportViewModel
    let animalTitle: String
    let primaryImage: String?
    @Environment(\.dismiss) private var dismiss

    init(slug: String, animalTitle: String, city: String, primaryImage: String?) {
        _model = StateObject(wrappedValue: LostPetReportViewModel(slug: slug, city: city))
        self.animalTitle = animalTitle
        self.primaryImage = primaryImage
    }

    var body: some View {
        Form {
            if model.loadingExisting {
                Section {
                    SkeletonRow(avatar: true, lines: 2)
                    SkeletonBar(height: 18)
                    SkeletonBar(height: 80)
                }
                .shimmering()
                .listRowBackground(Color.clear)
            } else if let existing = model.existing {
                resolveSection(existing)
            } else {
                formSections
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(t("lostPets.report.navTitle", "Питомец потерялся"))
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .task { await model.loadExisting() }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.error ?? "") }
        .alert(t("lostPets.report.sentTitle", "Сообщение отправлено 📣"), isPresented: Binding(
            get: { model.doneMessage != nil }, set: { if !$0 { model.doneMessage = nil } }
        )) { Button(t("common.ok", "OK")) { dismiss() } } message: { Text(model.doneMessage ?? "") }
        .zjScreen()
    }

    @ViewBuilder
    private func resolveSection(_ existing: LostPetReport) -> some View {
        Section {
            Label(t("lostPets.report.activeAlert", "Активное сообщение о пропаже"), systemImage: "exclamationmark.triangle")
                .font(.headline).foregroundStyle(.red)
            Text("\(t("lostPets.report.notifiedPrefix", "Уведомлено")) \(existing.notifiedCount) \(t("lostPets.report.peopleWord", "человек"))")
                .font(.caption).foregroundStyle(.secondary)
            if !existing.lastSeenLabel.isEmpty {
                Text(existing.lastSeenLabel).font(.subheadline)
            }
        }
        Section {
            Button(t("lostPets.report.petFound", "Питомец нашёлся")) {
                Task { if await model.resolve("found") { dismiss() } }
            }.disabled(model.busy)
            Button(t("lostPets.report.cancelAlert", "Отменить сообщение"), role: .destructive) {
                Task { if await model.resolve("cancelled") { dismiss() } }
            }.disabled(model.busy)
        }
    }

    @ViewBuilder
    private var formSections: some View {
        Section {
            HStack {
                PetAsyncImage(url: primaryImage.flatMap(URL.init(string:)))
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading) {
                    Text(animalTitle).font(.headline)
                    Text("\(t("create.cityLabel", "Город")): \(model.city)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        Section(t("lostPets.report.lastSeenSection", "Где видели последний раз")) {
            TextField(t("lostPets.report.lastSeenPlaceholder", "Например: у школы №12, Чиланзар, ~15:00"), text: $model.label)
            Button {
                model.captureLocation()
            } label: {
                let coordsLabel: String = {
                    if let c = model.coords {
                        return "\(t("lostPets.report.coordsSaved", "Координаты сохранены")) (\(String(format: "%.4f", c.latitude)), \(String(format: "%.4f", c.longitude)))"
                    }
                    return t("lostPets.report.saveCoords", "Сохранить мои координаты")
                }()
                Label(coordsLabel, systemImage: "mappin.and.ellipse")
                    .foregroundStyle(model.coords != nil ? .green : .pink)
            }
        }
        Section(t("volunteer.descLabel", "Описание")) {
            TextField(t("lostPets.report.notesPlaceholder", "Особые приметы, ошейник, реакция на кличку…"),
                      text: $model.notes, axis: .vertical).lineLimit(3...6)
        }
        Section(t("volunteer.contactSection", "Связь")) {
            TextField(t("lostPets.report.contactPlaceholder", "Телефон или @telegram"), text: $model.contact)
        }
        Section(t("lostPets.report.rewardSection", "Награда (опционально, в сумах)")) {
            TextField(t("lostPets.report.rewardPlaceholder", "Например: 500 000"), text: $model.reward).keyboardType(.numberPad)
        }
        Section(t("lostPets.report.photoSection", "Фото (опционально)")) {
            PhotosPicker(selection: $model.pickerItem, matching: .images) {
                Label(model.photo == nil ? t("lostPets.report.addPhoto", "Добавить фото") : t("lostPets.report.replacePhoto", "Заменить фото"),
                      systemImage: "photo")
            }
            .onChange(of: model.pickerItem) { _, _ in Task { await model.loadPickedPhoto() } }
            if let preview = model.photoPreview {
                Image(uiImage: preview).resizable().scaledToFill()
                    .frame(height: 160).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        Section {
            Button {
                Task { _ = await model.submit() }
            } label: {
                HStack {
                    if model.busy { ProgressView() }
                    else { Label(t("lostPets.report.notifyCity", "Сообщить городу"), systemImage: "paperplane.fill").bold() }
                }.frame(maxWidth: .infinity)
            }
            .disabled(model.busy ||
                      (model.label.trimmingCharacters(in: .whitespaces).isEmpty
                       && model.notes.trimmingCharacters(in: .whitespaces).isEmpty))
        } footer: {
            Text("\(t("lostPets.report.footerPrefix", "Получат push все пользователи Zoojoy в городе")) \(model.city.isEmpty ? t("lostPets.report.yourCity", "вашего города") : model.city).")
        }
    }
}
