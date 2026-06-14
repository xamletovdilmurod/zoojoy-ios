import SwiftUI

/// Top-level switch: splash while we validate the stored session, then
/// either the login flow or the signed-in tab bar. As more of the app
/// is ported, new tabs slot into `SignedInView`.
struct RootView: View {
    @EnvironmentObject private var auth: AuthStore

    var body: some View {
        switch auth.phase {
        case .loading:
            VStack(spacing: 16) {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.tint)
                ProgressView()
            }
        case .signedOut:
            LoginView()
        case let .signedIn(user):
            SignedInView(user: user)
        }
    }
}

struct SignedInView: View {
    let user: User
    @EnvironmentObject private var auth: AuthStore

    var body: some View {
        TabView {
            AnimalsListView()
                .tabItem { Label("Питомцы", systemImage: "pawprint.fill") }

            NavigationStack {
                ProfilePlaceholderView(user: user)
            }
            .tabItem { Label("Профиль", systemImage: "person.crop.circle") }
        }
    }
}

/// Stand-in until the real profile screen is ported — gives us a place
/// to log out and confirms the session round-trip works on device.
struct ProfilePlaceholderView: View {
    let user: User
    @EnvironmentObject private var auth: AuthStore

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    AsyncImage(url: user.avatarUrl.flatMap(URL.init(string:))) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "person.crop.circle.fill")
                            .resizable()
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 56, height: 56)
                    .clipShape(Circle())

                    VStack(alignment: .leading) {
                        Text(user.name).font(.headline)
                        if let email = user.email { Text(email).font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
            }
            Section {
                Button(role: .destructive) {
                    Task { await auth.logout() }
                } label: {
                    Text("Выйти")
                }
            }
        }
        .navigationTitle("Профиль")
    }
}
