import SwiftUI

/// Telegram-style attachment panel — the screpka/paperclip menu. A bottom
/// sheet of liquid-glass action tiles that animate in with a staggered
/// spring entrance, mirroring `components/chat/AttachmentSheet.tsx`.
///
/// Six options (RU labels), each wired by the caller to send the matching
/// message type:
///   • «Фото/Видео»            — PhotosPicker (images + videos)
///   • «Файл»                  — fileImporter
///   • «Геопозиция»            — in-app MapKit picker → static location msg
///   • «Транслировать геопозицию» — live-location share (start/stop)
///   • «Контакт»               — CNContactPicker → contact message
///   • «Кружок»                — circle video recorder
///
/// The panel itself only reports the chosen action; the conversation view
/// owns the actual pickers + send calls so this stays a pure surface.
enum AttachOption: String, CaseIterable, Identifiable {
    case camera, video, photoVideo, file, location, liveLocation, contact, circle

    var id: String { rawValue }

    var label: String {
        switch self {
        case .camera:       return "Камера"
        case .video:        return "Видео"
        case .photoVideo:   return "Фото/Видео"
        case .file:         return "Файл"
        case .location:     return "Геопозиция"
        case .liveLocation: return "Трансляция"
        case .contact:      return "Контакт"
        case .circle:       return "Кружок"
        }
    }

    var icon: String {
        switch self {
        case .camera:       return "camera.fill"
        case .video:        return "video.fill"
        case .photoVideo:   return "photo.on.rectangle.angled"
        case .file:         return "doc.fill"
        case .location:     return "mappin.and.ellipse"
        case .liveLocation: return "location.fill.viewfinder"
        case .contact:      return "person.crop.circle.fill"
        case .circle:       return "video.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .camera:       return Color(red: 0.98, green: 0.45, blue: 0.09)
        case .video:        return Color(red: 0.93, green: 0.27, blue: 0.40)
        case .photoVideo:   return Color(red: 0.66, green: 0.33, blue: 0.97)
        case .file:         return Color(red: 0.23, green: 0.51, blue: 0.96)
        case .location:     return Color(red: 0.06, green: 0.72, blue: 0.51)
        case .liveLocation: return Color(red: 0.02, green: 0.78, blue: 0.93)
        case .contact:      return Color(red: 0.05, green: 0.65, blue: 0.91)
        case .circle:       return Color(red: 0.94, green: 0.32, blue: 0.31)
        }
    }
}

/// The glass attachment panel, presented as a `.sheet` with a fitted
/// detent so it reads as a Telegram bottom drawer. Each tile springs in
/// with a per-index delay for the staggered entrance.
struct AttachmentPanel: View {
    let onSelect: (AttachOption) -> Void
    @Environment(\.dismiss) private var dismiss

    /// Drives the staggered entrance — flips to true on appear so each
    /// tile animates from a small/offset state into place.
    @State private var shown = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 3)

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.secondary.opacity(0.4))
                .frame(width: 40, height: 5)
                .padding(.top, 8)
                .padding(.bottom, 14)

            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(Array(AttachOption.allCases.enumerated()), id: \.element.id) { idx, opt in
                    tile(opt)
                        .opacity(shown ? 1 : 0)
                        .scaleEffect(shown ? 1 : 0.6)
                        .offset(y: shown ? 0 : 24)
                        .animation(
                            .spring(response: 0.42, dampingFraction: 0.7)
                                .delay(Double(idx) * 0.045),
                            value: shown)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity)
        .background(panelBackground)
        .presentationDetents([.height(260)])
        .presentationDragIndicator(.hidden)
        .presentationBackground(.clear)
        .onAppear { shown = true }
    }

    @ViewBuilder
    private var panelBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape).ignoresSafeArea()
        } else {
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                .ignoresSafeArea()
        }
    }

    @MainActor
    private func label(for opt: AttachOption) -> String {
        switch opt {
        case .camera:       return t("attachment.camera", "Камера")
        case .video:        return t("attachment.video", "Видео")
        case .photoVideo:   return t("attachment.photoVideo", "Фото/Видео")
        case .file:         return t("chatDetail.fileLabel", "Файл")
        case .location:     return t("attachment.location", "Геопозиция")
        case .liveLocation: return t("attachment.liveLocation", "Трансляция")
        case .contact:      return t("attachment.contact", "Контакт")
        case .circle:       return t("attachment.circle", "Кружок")
        }
    }

    private func tile(_ opt: AttachOption) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            // Let the tap's own press animation settle, then close + report.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                dismiss()
                onSelect(opt)
            }
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(opt.tint.gradient)
                        .frame(width: 58, height: 58)
                        .shadow(color: opt.tint.opacity(0.4), radius: 8, y: 4)
                    Image(systemName: opt.icon)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text(label(for: opt))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(AttachTileButtonStyle())
    }
}

/// Subtle press-squish so the glass tiles feel tactile, matching the RN
/// `Tile` spring-scale on press.
private struct AttachTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
