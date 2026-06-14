import SwiftUI

/// Contacts — the user's saved contacts ("Добавлены в контакты"). The
/// RN screen reads `users/me/saved-contacts/`, opens a 1:1 chat via
/// `chat/conversations/start-direct/`, and removes via `unsaveContact`.
///
/// Those reads/writes and the conversation route all live in the Chat /
/// Social domains (ChatAPI / SocialAPI / ConversationView), so this view
/// renders the layout + search but defers the data + actions to those
/// modules as cross-domain hooks. Public entry point for the Contacts
/// screen.
struct ContactsView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var query = ""
    @State private var helpURL: URL?

    private var me: User? {
        if case let .signedIn(user) = auth.phase, user.id > 0 { return user }
        return nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchAndAdd
                content
            }
            .navigationTitle("Контакты")
            .navigationBarTitleDisplayMode(.large)
            .inAppBrowser(url: $helpURL)
        }
    }

    private var searchAndAdd: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(Color.dirWarm)
                TextField("Поиск по имени или @username", text: $query)
                    .font(.system(size: 14))
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(Color.dirWarm)
                    }
                }
            }
            .padding(.horizontal, 12).frame(height: 44)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.dirCoral.opacity(0.12), lineWidth: 1))

            Button {
                // TODO: cross-domain — open the user search screen
                // (/users/search) to add a contact.
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Color.white.opacity(0.22))
                        Image(systemName: "person.badge.plus").font(.system(size: 14)).foregroundStyle(.white)
                    }
                    .frame(width: 28, height: 28)
                    Text("Добавить контакт").font(.system(size: 14, weight: .heavy)).foregroundStyle(.white)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Color.dirCoral, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
    }

    @ViewBuilder private var content: some View {
        if me == nil {
            VStack(spacing: 14) {
                Spacer()
                DirEmptyState(
                    icon: "person.2",
                    title: "Войдите в аккаунт",
                    subtitle: "Сохраняйте людей, чтобы быстрее писать и приглашать в группы / каналы."
                )
                communityLink
                Spacer()
            }
        } else {
            // TODO: cross-domain — load the saved-contacts list via
            // ChatAPI.listSavedContacts(), render rows that open a DM
            // through ChatAPI.startDirect(username:) → ConversationView,
            // and remove via SocialAPI.unsaveContact(username:). The Chat
            // domain owns SavedContact + ConversationView.
            VStack(spacing: 14) {
                Spacer()
                DirEmptyState(
                    icon: "person.2",
                    title: "Здесь пока пусто",
                    subtitle: "Сохраняйте людей, чтобы быстрее писать и приглашать в группы / каналы."
                )
                communityLink
                Spacer()
            }
        }
    }

    private var communityLink: some View {
        Button {
            helpURL = URL(string: "https://www.zoojoy.uz/directory/")
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "globe").font(.system(size: 13))
                Text("Найти людей и организации").font(.system(size: 13, weight: .heavy))
            }
            .foregroundStyle(Color.dirCoral)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color.dirCoral.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
