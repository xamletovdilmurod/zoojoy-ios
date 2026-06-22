import SwiftUI

@MainActor
final class GuardianViewModel: ObservableObject {
    @Published var animal: AnimalDetail?
    @Published var loading = false
    @Published var loadError: String?
    @Published var commitment = ""
    @Published var fieldError: String?
    @Published var busy = false
    @Published var submitted = false

    let slug: String
    init(slug: String) { self.slug = slug }

    func load() async {
        loading = true; loadError = nil
        if animal == nil, let cached: AnimalDetail = ResponseCache.shared.object(for: "animal.\(slug)") {
            animal = cached
        }
        do {
            animal = try await APIClient.shared.requestObjectCached(
                "animals/\(slug)/", cacheKey: "animal.\(slug)")
        } catch { if animal == nil { loadError = zjErrorMessage(error) } }
        loading = false
    }

    func submit() async {
        busy = true; fieldError = nil; defer { busy = false }
        do {
            _ = try await AnimalsAPI.becomeGuardian(
                slug: slug, commitment: commitment.trimmingCharacters(in: .whitespaces))
            submitted = true
        } catch { fieldError = zjErrorMessage(error) }
    }
}

/// Кураторство — commit ongoing support for a shelter animal.
struct GuardianView: View {
    @StateObject private var model: GuardianViewModel
    @Environment(\.dismiss) private var dismiss

    init(slug: String) {
        _model = StateObject(wrappedValue: GuardianViewModel(slug: slug))
    }

    var body: some View {
        Group {
            if let animal = model.animal {
                form(animal)
            } else if model.loading {
                ScrollView { SkeletonList(count: 4, style: .row) }
            } else if let error = model.loadError {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                Color.clear
            }
        }
        .navigationTitle(t("guardian.title", "Стать куратором"))
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .task { if model.animal == nil { await model.load() } }
        .alert(t("volunteer.applySentTitle", "Заявка отправлена"), isPresented: $model.submitted) {
            Button(t("common.ok", "OK")) { dismiss() }
        } message: { Text(t("guardian.applySentMessage", "Приют свяжется с вами, чтобы обсудить детали.")) }
    }

    @ViewBuilder
    private func form(_ animal: AnimalDetail) -> some View {
        Form {
            Section {
                HStack {
                    PetAsyncImage(url: animal.primaryImage.flatMap(URL.init(string:)))
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading) {
                        Text(t("guardian.badge", "КУРАТОРСТВО")).font(.caption2.bold()).foregroundStyle(.purple)
                        Text(t("guardian.helpAnimal", "Помощь животному") + " «\(animal.title)»").font(.headline)
                    }
                }
            }
            Section {
                Text(t("guardian.explainer", "Кураторство = вы помогаете конкретному животному, оставаясь дома. Это может быть регулярная сумма на корм, оплата лечения или волонтёрский труд.\n\nДеньги не идут через Zoojoy — после одобрения приют сам свяжется с вами."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section(t("guardian.commitmentHeader", "Что хотите взять на себя? *")) {
                TextField(t("guardian.commitmentPlaceholder", "Например: 200 000 сум на корм каждый месяц. Или: оплата плановой стерилизации."),
                          text: $model.commitment, axis: .vertical)
                    .lineLimit(4...8)
                if let err = model.fieldError {
                    Text(err).font(.caption).foregroundStyle(.red)
                } else {
                    Text(t("guardian.commitmentHint", "Приют увидит этот текст и ваши контакты из профиля."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Button {
                    Task { await model.submit() }
                } label: {
                    HStack {
                        if model.busy { ProgressView() }
                        else { Text("💜 " + t("guardian.submit", "Подать заявку приюту")).bold() }
                    }.frame(maxWidth: .infinity)
                }
                .disabled(model.busy ||
                          model.commitment.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .zjScreen()
    }
}
