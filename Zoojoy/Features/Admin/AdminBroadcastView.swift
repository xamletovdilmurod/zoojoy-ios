import SwiftUI

@MainActor
final class AdminBroadcastViewModel: ObservableObject {
    @Published var title = ""
    @Published var body = ""
    @Published var url = ""
    @Published var excludeSelf = true
    @Published var sending = false
    @Published var error: String?
    @Published var result: BroadcastResult?

    var canSend: Bool {
        title.trimmingCharacters(in: .whitespaces).count >= 3 &&
        body.trimmingCharacters(in: .whitespaces).count >= 5
    }

    func send() async {
        sending = true; defer { sending = false }
        error = nil; result = nil
        do {
            let trimmedURL = url.trimmingCharacters(in: .whitespaces)
            let r = try await AdminAPI.sendBroadcast(
                title: title.trimmingCharacters(in: .whitespaces),
                body: body.trimmingCharacters(in: .whitespaces),
                url: trimmedURL,
                excludeSelf: excludeSelf)
            result = r
            title = ""; body = ""; url = ""
        } catch { self.error = zjErrorMessage(error) }
    }
}

/// Push broadcast composer — staff-only. Mandatory confirm before
/// firing because a broadcast can't be undone.
struct AdminBroadcastView: View {
    @StateObject private var model = AdminBroadcastViewModel()
    @State private var confirm = false

    var body: some View {
        Form {
            Section("Предпросмотр") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("Z")
                            .font(.caption2.bold()).foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(.pink, in: RoundedRectangle(cornerRadius: 5))
                        Text("ZOOJOY · СЕЙЧАС").font(.caption2.bold()).foregroundStyle(.secondary)
                    }
                    Text(model.title.isEmpty ? "Заголовок" : model.title)
                        .font(.subheadline.bold()).lineLimit(1)
                    Text(model.body.isEmpty ? "Текст уведомления…" : model.body)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                .padding(.vertical, 4)
            }

            Section("Заголовок") {
                TextField("Например: Новая функция доступна", text: $model.title)
                    .onChange(of: model.title) { if model.title.count > 200 { model.title = String(model.title.prefix(200)) } }
                Text("\(model.title.count)/200").font(.caption2).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            Section("Текст") {
                TextField("Что нового, что важно знать…", text: $model.body, axis: .vertical)
                    .lineLimit(3...8)
                    .onChange(of: model.body) { if model.body.count > 500 { model.body = String(model.body.prefix(500)) } }
                Text("\(model.body.count)/500").font(.caption2).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            Section {
                TextField("https://www.zoojoy.uz/…", text: $model.url)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
            } header: {
                Text("URL (необязательно)")
            } footer: {
                Text("Если задано — нажатие на push откроет эту ссылку.")
            }

            Section {
                Toggle("Не отправлять мне", isOn: $model.excludeSelf)
            } footer: {
                Text("Ваше устройство не получит этот push.")
            }

            Section {
                Button {
                    confirm = true
                } label: {
                    HStack {
                        if model.sending { ProgressView() } else { Image(systemName: "paperplane.fill") }
                        Text("Отправить всем").bold()
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(!model.canSend || model.sending)
            } footer: {
                Text("Push нельзя отозвать после отправки.")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .navigationTitle("Рассылка")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Отправить рассылку?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Отправить", role: .destructive) { Task { await model.send() } }
        } message: {
            Text("Push получит каждый зарегистрированный пользователь\(model.excludeSelf ? " (кроме вас)" : ""). Отменить отправку нельзя.")
        }
        .alert("Рассылка отправлена 📬", isPresented: Binding(
            get: { model.result != nil },
            set: { if !$0 { model.result = nil } }
        )) {
            Button("OK") { model.result = nil }
        } message: {
            if let r = model.result {
                Text("Push-уведомления: \(r.sentTo) устройств.\nВ инбоксе пользователей: \(r.inboxRows) записей.")
            }
        }
        .alert("Не удалось отправить", isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button("OK") { model.error = nil }
        } message: {
            if let error = model.error { Text(error) }
        }
    }
}
