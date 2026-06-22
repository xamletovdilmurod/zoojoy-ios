import SwiftUI

@MainActor
final class NewCuratorRequestViewModel: ObservableObject {
    @Published var reason: CuratorReason = .difficultCase
    @Published var description = ""
    @Published var saving = false
    @Published var error: String?

    /// Optional links. Picked from the user's own animals
    /// (`fetchMyAnimals`) and the shelter list (`listShelters`); the
    /// selected id/slug feed straight into create.
    @Published var shelterId: Int? = nil
    @Published var animalSlug: String? = nil
    @Published var animalLabel: String? = nil
    @Published var shelterLabel: String? = nil

    var canSubmit: Bool { description.trimmingCharacters(in: .whitespaces).count >= 10 && !saving }
    var charCount: Int { description.trimmingCharacters(in: .whitespaces).count }

    func submit() async -> Int? {
        saving = true
        error = nil
        defer { saving = false }
        do {
            let row = try await CuratorsAPI.createCuratorRequest(
                reason: reason,
                description: description.trimmingCharacters(in: .whitespaces),
                shelterId: shelterId, animalSlug: animalSlug)
            return row.id
        } catch {
            self.error = zjErrorMessage(error)
            return nil
        }
    }
}

/// "Новый запрос" — file a curator request. Public entry point.
struct NewCuratorRequestView: View {
    @StateObject private var model = NewCuratorRequestViewModel()
    @State private var createdId: Int?
    @State private var showAnimalPicker = false
    @State private var showShelterPicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    reasonLabel(t("volunteer.curatorReasonLabel", "Причина"))
                    FlowLayout(spacing: 8) {
                        ForEach(CuratorReason.allCases) { r in
                            Button { model.reason = r } label: {
                                Text(r.label)
                                    .font(.system(size: 12, weight: .heavy))
                                    .foregroundStyle(model.reason == r ? .white : .primary)
                                    .padding(.horizontal, 13).padding(.vertical, 9)
                                    .background(model.reason == r ? volCoral : Color.zjGroupedElevated, in: Capsule())
                                    .overlay(Capsule().stroke(model.reason == r ? volCoral : Color.primary.opacity(0.1), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    reasonLabel(t("volunteer.descLabel", "Описание"))
                    TextField(t("volunteer.curatorDescPlaceholder", "Опишите ситуацию: что произошло, кто участвует, чем нужна помощь."),
                              text: $model.description, axis: .vertical)
                        .lineLimit(6...12)
                        .padding(14)
                        .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.06), lineWidth: 1))
                    Text("\(model.charCount) / 4000")
                        .font(.caption2).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }

                VStack(alignment: .leading, spacing: 6) {
                    optionalLabel(t("volunteer.curatorLinkedPet", "Связанный питомец"))
                    Button { showAnimalPicker = true } label: {
                        pickerRow(icon: "heart", placeholder: model.animalLabel ?? t("volunteer.curatorPickPet", "Выбрать питомца"),
                                  selected: model.animalLabel != nil) {
                            if model.animalSlug != nil { model.animalSlug = nil; model.animalLabel = nil }
                        }
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 6) {
                    optionalLabel(t("volunteer.curatorLinkedShelter", "Связанный приют"))
                    Button { showShelterPicker = true } label: {
                        pickerRow(icon: "house", placeholder: model.shelterLabel ?? t("volunteer.curatorPickShelter", "Выбрать приют"),
                                  selected: model.shelterLabel != nil) {
                            if model.shelterId != nil { model.shelterId = nil; model.shelterLabel = nil }
                        }
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    Task { if let id = await model.submit() { createdId = id } }
                } label: {
                    Group {
                        if model.saving { ProgressView().tint(.white) }
                        else { Text(model.canSubmit ? t("volunteer.curatorSubmit", "Отправить запрос") : t("volunteer.curatorDescribeMore", "Опишите ситуацию подробнее"))
                                .font(.system(size: 16, weight: .heavy)) }
                    }
                    .foregroundStyle(model.canSubmit || model.saving ? .white : Color(red: 0.79, green: 0.50, blue: 0.37))
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
                    .background(
                        model.canSubmit || model.saving
                            ? AnyShapeStyle(LinearGradient(colors: [Color(red: 1.0, green: 0.55, blue: 0.38), volCoral],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing))
                            : AnyShapeStyle(Color(red: 1.0, green: 0.95, blue: 0.92)),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                }
                .buttonStyle(.plain).disabled(!model.canSubmit)
                .padding(.top, 6)

                Text(t("volunteer.curatorHint", "Опишите ситуацию подробно — куратор увидит запрос сразу после отправки."))
                    .font(.caption2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).multilineTextAlignment(.center)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .zjScreen()
        .navigationTitle(t("volunteer.curatorNewRequestTitle", "Новый запрос"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $createdId) { id in
            CuratorRequestView(id: id)
        }
        .sheet(isPresented: $showAnimalPicker) {
            CuratorAnimalPicker { slug, title in
                model.animalSlug = slug
                model.animalLabel = title
            }
        }
        .sheet(isPresented: $showShelterPicker) {
            CuratorShelterPicker { id, name in
                model.shelterId = id
                model.shelterLabel = name
            }
        }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.error ?? "") }
    }

    private func reasonLabel(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .heavy)).kerning(0.5)
            .foregroundStyle(Color(red: 0.73, green: 0.30, blue: 0.30))
    }

    private func optionalLabel(_ text: String) -> some View {
        HStack(spacing: 6) {
            reasonLabel(text)
            Text(t("common.optional", "необязательно")).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func pickerRow(icon: String, placeholder: String,
                           selected: Bool = false,
                           onClear: @escaping () -> Void = {}) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(selected ? volCoral : .secondary)
                .frame(width: 36, height: 36)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(placeholder).font(.system(size: 14, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .primary : .secondary).lineLimit(1)
            Spacer(minLength: 0)
            if selected {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: "chevron.right").font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary.opacity(0.5))
            }
        }
        .padding(12)
        .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? volCoral.opacity(0.3) : Color.primary.opacity(0.06), lineWidth: 1))
    }
}

/// Picker sheet over the user's own animals. Cold load shows a skeleton;
/// tapping a row returns (slug, title) and dismisses.
private struct CuratorAnimalPicker: View {
    let onPick: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var animals: [Animal] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if loading && animals.isEmpty {
                    SkeletonList(count: 6, style: .card)
                } else if let error, animals.isEmpty {
                    LoadFailureView(message: error) { Task { await load() } }
                } else if animals.isEmpty {
                    ContentUnavailableView(t("volunteer.curatorNoPets", "Нет питомцев"), systemImage: "pawprint",
                                           description: Text(t("volunteer.curatorNoListings", "У вас пока нет объявлений.")))
                } else {
                    List(animals) { animal in
                        Button {
                            onPick(animal.slug, animal.title); dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                PetAsyncImage(url: animal.imageURL, species: animal.species)
                                    .frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Text(animal.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                                Spacer()
                            }
                        }
                        .zjRow()
                    }
                    .listStyle(.plain)
                }
            }
            .zjScreen()
            .navigationTitle(t("volunteer.curatorPickPet", "Выбрать питомца"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(t("common.close", "Закрыть")) { dismiss() } } }
        }
        .task { await load() }
    }

    private func load() async {
        loading = true; error = nil
        do { animals = try await AnimalsAPI.fetchMyAnimals().results }
        catch { if animals.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }
}

/// Picker sheet over the shelter directory. Cold load shows a skeleton;
/// tapping a row returns (id, name) and dismisses.
private struct CuratorShelterPicker: View {
    let onPick: (Int, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var shelters: [Shelter] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if loading && shelters.isEmpty {
                    SkeletonList(count: 6, style: .row)
                } else if let error, shelters.isEmpty {
                    LoadFailureView(message: error) { Task { await load() } }
                } else if shelters.isEmpty {
                    ContentUnavailableView(t("volunteer.curatorNoShelters", "Нет приютов"), systemImage: "house")
                } else {
                    List(shelters) { shelter in
                        Button {
                            onPick(shelter.id, shelter.name); dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "house.fill").foregroundStyle(volCoral)
                                    .frame(width: 40, height: 40)
                                    .background(volCoral.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(shelter.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                                    if !shelter.city.isEmpty {
                                        Text(shelter.city).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                            }
                        }
                        .zjRow()
                    }
                    .listStyle(.plain)
                }
            }
            .zjScreen()
            .navigationTitle(t("volunteer.curatorPickShelter", "Выбрать приют"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(t("common.close", "Закрыть")) { dismiss() } } }
        }
        .task { await load() }
    }

    private func load() async {
        loading = true; error = nil
        do { shelters = try await SheltersAPI.listShelters() }
        catch { if shelters.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }
}
