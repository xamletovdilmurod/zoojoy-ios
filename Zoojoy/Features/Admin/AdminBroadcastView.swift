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
            Section(t("admin.broadcast.preview", "Предпросмотр")) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("Z")
                            .font(.caption2.bold()).foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(.pink, in: RoundedRectangle(cornerRadius: 5))
                        Text(t("admin.broadcast.brandNow", "ZOOJOY · СЕЙЧАС")).font(.caption2.bold()).foregroundStyle(.secondary)
                    }
                    Text(model.title.isEmpty ? t("volunteer.titleLabel", "Заголовок") : model.title)
                        .font(.subheadline.bold()).lineLimit(1)
                    Text(model.body.isEmpty ? t("admin.broadcast.bodyPlaceholder", "Текст уведомления…") : model.body)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                .padding(.vertical, 4)
            }

            Section(t("volunteer.titleLabel", "Заголовок")) {
                TextField(t("admin.broadcast.titleFieldPlaceholder", "Например: Новая функция доступна"), text: $model.title)
                    .onChange(of: model.title) { if model.title.count > 200 { model.title = String(model.title.prefix(200)) } }
                Text("\(model.title.count)/200").font(.caption2).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            Section(t("admin.broadcast.textSection", "Текст")) {
                TextField(t("admin.broadcast.textFieldPlaceholder", "Что нового, что важно знать…"), text: $model.body, axis: .vertical)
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
                Text(t("admin.broadcast.urlSection", "URL (необязательно)"))
            } footer: {
                Text(t("admin.broadcast.urlFooter", "Если задано — нажатие на push откроет эту ссылку."))
            }

            Section {
                Toggle(t("admin.broadcast.excludeSelf", "Не отправлять мне"), isOn: $model.excludeSelf)
            } footer: {
                Text(t("admin.broadcast.excludeSelfFooter", "Ваше устройство не получит этот push."))
            }

            Section {
                Button {
                    confirm = true
                } label: {
                    HStack {
                        if model.sending { ProgressView() } else { Image(systemName: "paperplane.fill") }
                        Text(t("admin.broadcast.sendAll", "Отправить всем")).bold()
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(!model.canSend || model.sending)
            } footer: {
                Text(t("admin.broadcast.irreversibleFooter", "Push нельзя отозвать после отправки."))
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .navigationTitle(t("admin.broadcast.title", "Рассылка"))
        .navigationBarTitleDisplayMode(.inline)
        .zjScreen()
        .confirmationDialog(t("admin.broadcast.confirmTitle", "Отправить рассылку?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(t("publicProfile.send", "Отправить"), role: .destructive) { Task { await model.send() } }
        } message: {
            Text("\(t("admin.broadcast.confirmBody", "Push получит каждый зарегистрированный пользователь"))\(model.excludeSelf ? t("admin.broadcast.confirmExcludeSuffix", " (кроме вас)") : ""). \(t("admin.broadcast.confirmIrreversible", "Отменить отправку нельзя."))")
        }
        .alert(t("admin.broadcast.sentTitle", "Рассылка отправлена 📬"), isPresented: Binding(
            get: { model.result != nil },
            set: { if !$0 { model.result = nil } }
        )) {
            Button(t("common.ok", "OK")) { model.result = nil }
        } message: {
            if let r = model.result {
                Text("\(t("admin.broadcast.sentPushes", "Push-уведомления:")) \(r.sentTo) \(t("admin.broadcast.sentDevices", "устройств."))\n\(t("admin.broadcast.sentInbox", "В инбоксе пользователей:")) \(r.inboxRows) \(t("admin.broadcast.sentRows", "записей."))")
            }
        }
        .alert(t("admin.broadcast.failedTitle", "Не удалось отправить"), isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(t("common.ok", "OK")) { model.error = nil }
        } message: {
            if let error = model.error { Text(error) }
        }
    }
}
