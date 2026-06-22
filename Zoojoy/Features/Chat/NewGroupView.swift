import SwiftUI
import PhotosUI

@MainActor
final class NewGroupViewModel: ObservableObject {
    @Published var title = ""
    @Published var query = ""
    @Published var contacts: [SavedContact] = []
    @Published var picked: Set<Int> = []
    @Published var conversations: [Conversation] = []
    @Published var loading = false
    @Published var creating = false
    @Published var created = false
    @Published var error: String?
    @Published var avatarData: Data?

    func load() async {
        loading = true
        contacts = (try? await ChatAPI.listSavedContacts()) ?? []
        loading = false
    }

    var filtered: [SavedContact] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return contacts }
        return contacts.filter {
            let hay = "\($0.nickname ?? "") \($0.user.displayName ?? "") \($0.user.username ?? "")".lowercased()
            return hay.contains(needle)
        }
    }

    var canCreate: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && !picked.isEmpty && !creating
    }

    func toggle(_ id: Int) {
        if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
    }

    func create() async -> Int? {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        let memberIds = Array(picked)
        let snapshot = conversations
        var placeholder = Conversation(id: Int.min)
        placeholder.isGroup = true
        placeholder.title = trimmed
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            conversations.insert(placeholder, at: 0)
            creating = true
            created = true
        }
        do {
            let convo = try await ChatAPI.createGroup(title: trimmed,
                                                      memberIds: memberIds,
                                                      avatarData: avatarData)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                if let idx = conversations.firstIndex(of: placeholder) {
                    conversations[idx] = convo
                }
                creating = false
            }
            return convo.id
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                conversations = snapshot
                creating = false
                created = false
            }
            self.error = zjErrorMessage(error)
            return nil
        }
    }
}

struct NewGroupView: View {
    let onCreated: (Int) -> Void

    @StateObject private var model = NewGroupViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var avatarItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        PhotosPicker(selection: $avatarItem, matching: .images) {
                            ZStack {
                                if let data = model.avatarData, let ui = UIImage(data: data) {
                                    Image(uiImage: ui).resizable().scaledToFill()
                                } else {
                                    Color(red: 1, green: 0.88, blue: 0.82)
                                    Image(systemName: "camera").foregroundStyle(.pink)
                                }
                            }
                            .frame(width: 88, height: 88)
                            .clipShape(Circle())
                        }
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                Section(t("newGroup.name", "Название")) {
                    TextField(t("newGroup.namePlaceholder", "Команда Zoojoy"), text: $model.title)
                }
                if !model.picked.isEmpty {
                    Section(t("newGroup.selected", "Выбрано") + " (\(model.picked.count))") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(model.contacts.filter { model.picked.contains($0.user.id) }) { c in
                                    Button { model.toggle(c.user.id) } label: {
                                        HStack(spacing: 6) {
                                            Text(c.nickname ?? c.user.name).font(.caption.bold())
                                            Image(systemName: "xmark").font(.caption2)
                                        }
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(Color.pink.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                Section(t("newGroup.contacts", "Контакты")) {
                    if model.loading {
                        ProgressView()
                    } else if model.contacts.isEmpty {
                        Text(t("newGroup.noContacts", "У вас пока нет контактов.")).foregroundStyle(.secondary)
                    } else {
                        ForEach(model.filtered) { c in
                            Button { model.toggle(c.user.id) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: model.picked.contains(c.user.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(model.picked.contains(c.user.id) ? .pink : .secondary)
                                    ChatAvatar(url: c.user.avatarURL, fallback: c.nickname ?? c.user.name, size: 40)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(c.nickname ?? c.user.name).font(.headline)
                                        if let u = c.user.username { Text("@\(u)").font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .searchable(text: $model.query, prompt: t("chatList.searchContacts", "Поиск в контактах"))
            .navigationTitle(t("newGroup.title", "Новая группа"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("common.cancel", "Отмена")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("newGroup.create", "Создать")) {
                        Task { if let id = await model.create() { onCreated(id) } }
                    }
                    .disabled(!model.canCreate)
                }
            }
            .alert(t("publicProfile.failedTitle", "Не удалось"), isPresented: Binding(get: { model.error != nil },
                                                      set: { if !$0 { model.error = nil } })) {
                Button(t("common.ok", "OK"), role: .cancel) {}
            } message: { Text(model.error ?? "") }
            .zjScreen()
        }
        .task { await model.load() }
        .onChange(of: avatarItem) { _, item in
            Task { model.avatarData = try? await item?.loadTransferable(type: Data.self) }
        }
    }
}
