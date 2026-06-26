import SwiftUI

@MainActor
final class DevicesViewModel: ObservableObject {
    @Published var devices: [Device] = []
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?

    /// Only a trusted device may end the user's OTHER sessions.
    var callerIsTrusted: Bool { devices.contains { $0.isCurrent && $0.isTrusted } }

    func load() async {
        loading = true; error = nil
        if devices.isEmpty, let cached: [Device] = ResponseCache.shared.list(for: ProfileCacheKey.devices) {
            devices = cached
        }
        do { devices = try await ProfileAPI.listDevices() }
        catch { if devices.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }

    func kick(_ id: Int) async {
        let snapshot = devices
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            devices.removeAll { $0.id == id }
        }
        do { try await ProfileAPI.kickDevice(id: id) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { devices = snapshot }
            actionError = zjErrorMessage(error)
        }
    }
}

/// Active-session manager. The primary (oldest) device can kick other
/// sessions. Mirrors RN `app/profile/devices.tsx`.
struct DevicesView: View {
    @StateObject private var model = DevicesViewModel()
    @State private var pendingKick: Device?

    var body: some View {
        Group {
            if model.loading && model.devices.isEmpty {
                ScrollView { SkeletonList(count: 4, style: .card).padding(.top, 8) }
            } else if let error = model.error, model.devices.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if model.devices.isEmpty {
                ContentUnavailableView(t("profile.devices.empty", "Нет активных устройств"), systemImage: "iphone")
            } else {
                List {
                    Section {
                        Label(model.callerIsTrusted
                              ? t("profile.devices.trustedHint", "Это доверенное устройство — вы можете завершать любые другие сессии.")
                              : t("profile.devices.untrustedHint", "Завершать чужие сессии могут только доверенные устройства. Войдите снова на этом устройстве, чтобы сделать его доверенным."),
                              systemImage: "checkmark.shield")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(model.devices) { device in
                        row(device)
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.devices)
            }
        }
        .zjScreen()
        .navigationTitle(t("profile.devices", "Мои устройства"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .refreshable { await model.load() }
        .confirmationDialog(t("profile.devices.kickConfirm", "Отключить устройство?"), isPresented: .init(
            get: { pendingKick != nil }, set: { if !$0 { pendingKick = nil } }
        ), titleVisibility: .visible, presenting: pendingKick) { device in
            Button(t("profile.devices.kick", "Отключить"), role: .destructive) { Task { await model.kick(device.id) } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: { device in
            Text("\(device.deviceLabel.isEmpty ? t("profile.devices.unknown", "Неизвестное устройство") : device.deviceLabel) — \(device.ipAddress ?? "—")")
        }
        .alert(t("common.error", "Ошибка"), isPresented: .init(get: { model.actionError != nil },
                                            set: { if !$0 { model.actionError = nil } })) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: { Text(model.actionError ?? "") }
    }

    private func row(_ d: Device) -> some View {
        let canKick = d.canTerminate && !d.isCurrent
        return HStack(spacing: 12) {
            ProfileIconChip(systemName: d.source == "mobile" ? "iphone" : "desktopcomputer",
                            tint: d.source == "mobile" ? profileCoral : profileViolet, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(d.deviceLabel.isEmpty ? t("profile.devices.unknown", "Неизвестное устройство") : d.deviceLabel)
                    .font(.subheadline.weight(.heavy))
                Text("\(t("profile.devices.ip", "IP:")) \(d.ipAddress ?? "—")").font(.caption2).foregroundStyle(.secondary)
                if let last = d.lastSeen {
                    Text("\(t("profile.devices.lastSeen", "Активен:")) \(last.ruDateTime)").font(.caption2).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    if d.isCurrent {
                        tag(t("profile.devices.thisDevice", "ЭТО УСТРОЙСТВО"), color: .green)
                    }
                    if d.isTrusted {
                        tag(t("profile.devices.trusted", "ДОВЕРЕННОЕ"), color: profileViolet, systemImage: "checkmark.shield.fill")
                    }
                }
            }
            Spacer()
            if canKick {
                Button {
                    pendingKick = d
                } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }

    private func tag(_ text: String, color: Color, systemImage: String? = nil) -> some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 8)) }
            Text(text)
        }
        .font(.system(size: 10, weight: .black))
        .foregroundStyle(color)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
    }
}
