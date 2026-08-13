import SwiftUI

/// The "download AI" banner at the top of the Zoya chat. Shows a download button,
/// live progress, or a "ready" chip depending on the on-device model state. Hidden
/// on devices too small to run a local model (they use server Zoya).
struct ZoyaModelBanner: View {
    @ObservedObject private var local = ZoyaLocalEngine.shared
    @ObservedObject private var store = ZoyaLocalEngine.shared.store
    @State private var confirmDownload = false

    var body: some View {
        content
            .confirmationDialog(
                t("zoya.dlConfirmTitle", "Скачать офлайн-ИИ?"),
                isPresented: $confirmDownload, titleVisibility: .visible
            ) {
                Button(String(format: t("zoya.dlConfirmAction", "Скачать · ~%@"), sizeText)) {
                    Task { await local.download() }
                }
                Button(t("common.cancel", "Отмена"), role: .cancel) {}
            } message: {
                Text(String(format: t("zoya.dlConfirmMsg",
                    "Модель ИИ займёт ~%@ и загрузится один раз. Загрузка может использовать мобильный трафик."),
                    sizeText))
            }
    }

    @ViewBuilder
    private var content: some View {
        switch store.state {
        case .unsupported:
            EmptyView()

        case .notDownloaded:
            banner(icon: "arrow.down.circle.fill", tint: .pink) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("zoya.dlTitle", "ИИ прямо на телефоне")).font(.subheadline.weight(.semibold))
                    Text("\(store.spec?.name ?? "Qwen") · ~\(sizeText) · \(t("zoya.dlSub", "без интернета"))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(t("zoya.dlAction", "Скачать")) { confirmDownload = true }
                    .buttonStyle(.borderedProminent).controlSize(.small).tint(.pink)
            }

        case .downloading(let p):
            banner(icon: "arrow.down.circle", tint: .pink) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(String(format: t("zoya.dlProgress", "Загрузка ИИ… %d%%"), Int(p * 100)))
                        .font(.caption.weight(.semibold))
                    ProgressView(value: p).tint(.pink)
                }
            }

        case .ready:
            if local.ready {
                banner(icon: "checkmark.seal.fill", tint: .green) {
                    Text(t("zoya.ready", "Офлайн-ИИ готов — отвечает на телефоне"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                banner(icon: "hourglass", tint: .secondary) {
                    Text(t("zoya.loading", "Запуск ИИ…")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    ProgressView().controlSize(.mini)
                }
            }

        case .failed:
            banner(icon: "exclamationmark.triangle.fill", tint: .orange) {
                Text(t("zoya.dlFailed", "Не удалось скачать модель")).font(.caption)
                Spacer()
                Button(t("common.retry", "Ещё раз")) { confirmDownload = true }.controlSize(.small)
            }
        }
    }

    private var sizeText: String {
        String(format: "%.1f ГБ", Double(store.spec?.approxBytes ?? 0) / 1_073_741_824)
    }

    @ViewBuilder
    private func banner<C: View>(icon: String, tint: Color, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint).font(.title3)
            content()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12).padding(.top, 8)
    }
}
