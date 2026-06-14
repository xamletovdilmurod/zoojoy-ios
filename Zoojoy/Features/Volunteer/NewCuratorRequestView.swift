import SwiftUI

@MainActor
final class NewCuratorRequestViewModel: ObservableObject {
    @Published var reason: CuratorReason = .difficultCase
    @Published var description = ""
    @Published var saving = false
    @Published var error: String?

    /// Optional links. The RN pickers pull from cross-domain shelter /
    /// animal APIs (out of this domain), so they're left as TODO; the
    /// selected ids/slug would feed straight into create.
    var shelterId: Int? = nil
    var animalSlug: String? = nil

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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    reasonLabel("Причина")
                    FlowLayout(spacing: 8) {
                        ForEach(CuratorReason.allCases) { r in
                            Button { model.reason = r } label: {
                                Text(r.label)
                                    .font(.system(size: 12, weight: .heavy))
                                    .foregroundStyle(model.reason == r ? .white : .primary)
                                    .padding(.horizontal, 13).padding(.vertical, 9)
                                    .background(model.reason == r ? volCoral : Color(.secondarySystemGroupedBackground), in: Capsule())
                                    .overlay(Capsule().stroke(model.reason == r ? volCoral : Color.primary.opacity(0.1), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    reasonLabel("Описание")
                    TextField("Опишите ситуацию: что произошло, кто участвует, чем нужна помощь.",
                              text: $model.description, axis: .vertical)
                        .lineLimit(6...12)
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.06), lineWidth: 1))
                    Text("\(model.charCount) / 4000")
                        .font(.caption2).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }

                VStack(alignment: .leading, spacing: 6) {
                    optionalLabel("Связанный питомец")
                    // TODO: cross-domain — animal picker (fetchMyAnimals / shelter dashboard).
                    Button {} label: { pickerRow(icon: "heart", placeholder: "Выбрать питомца") }
                        .buttonStyle(.plain).disabled(true)
                }

                VStack(alignment: .leading, spacing: 6) {
                    optionalLabel("Связанный приют")
                    // TODO: cross-domain — shelter picker (listShelters).
                    Button {} label: { pickerRow(icon: "house", placeholder: "Выбрать приют") }
                        .buttonStyle(.plain).disabled(true)
                }

                Button {
                    Task { if let id = await model.submit() { createdId = id } }
                } label: {
                    Group {
                        if model.saving { ProgressView().tint(.white) }
                        else { Text(model.canSubmit ? "Отправить запрос" : "Опишите ситуацию подробнее")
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

                Text("Опишите ситуацию подробно — куратор увидит запрос сразу после отправки.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).multilineTextAlignment(.center)
            }
            .padding(16)
        }
        .navigationTitle("Новый запрос")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $createdId) { id in
            CuratorRequestView(id: id)
        }
        .alert("Ошибка", isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(model.error ?? "") }
    }

    private func reasonLabel(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .heavy)).kerning(0.5)
            .foregroundStyle(Color(red: 0.73, green: 0.30, blue: 0.30))
    }

    private func optionalLabel(_ text: String) -> some View {
        HStack(spacing: 6) {
            reasonLabel(text)
            Text("необязательно").font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func pickerRow(icon: String, placeholder: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(placeholder).font(.system(size: 14)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary.opacity(0.5))
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }
}
