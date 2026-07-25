import SwiftUI
import Photos
import AVFoundation

/// Telegram's screpka/paperclip sheet: an inline recents grid with circular
/// multi-select bubbles, a camera cell, and a horizontal shortcut row at the
/// bottom (Галерея / Камера / Файл / Геопозиция / Контакт / Кружок). Tapping
/// photos toggles selection; a blue send button appears with the count and
/// fires `onSend` with the chosen assets (sent as one album when >1).
///
/// The conversation view owns the actual send + the non-gallery pickers, so
/// this stays a pure surface: it reports a shortcut choice via `onSelect` or a
/// gallery selection via `onSend`.
struct TelegramAttachSheet: View {
    let onSelect: (AttachOption) -> Void
    let onSend: ([PHAsset], String?) -> Void
    @Environment(\.dismiss) private var dismiss

    @StateObject private var library = PhotoLibraryModel()
    /// Selected assets in tap order — the order becomes the album order.
    @State private var selectedIDs: [String] = []
    /// Which media the grid shows — switched from the «Недавние ▾» menu.
    @State private var filter: MediaFilter = .all
    /// Optional caption typed once items are selected (rides the album).
    @State private var caption: String = ""

    // ── Telegram-style hold-and-drag multi-select ──────────────────────
    // Visible cell frames (assetID → frame in the "grid" space) so a pan can
    // hit-test which photo is under the finger. A HORIZONTAL sweep selects;
    // a vertical drag scrolls (mirrors TGMediaPickerSelectionGestureRecognizer).
    @State private var cellFrames: [String: CGRect] = [:]
    @State private var dragActive = false        // a horizontal select-sweep is in progress
    @State private var dragFailed = false        // this drag was a vertical scroll — ignore
    @State private var dragSelecting = true      // sweep sets cells to selected (true) or cleared

    private let gap: CGFloat = 1   // Telegram uses 1pt gutters between grid cells
    private let columns = 3

    // The non-gallery shortcuts shown in the bottom row (gallery itself is the
    // grid above, so it reads as the active surface, not a button).
    private let shortcuts: [AttachOption] = [.camera, .video, .file, .location, .contact, .circle]

    var body: some View {
        VStack(spacing: 0) {
            header
            content
            // Once something is selected, the shortcut row becomes a caption +
            // send bar (Telegram-style); empty selection keeps the shortcuts.
            if selectedIDs.isEmpty {
                bottomBar
            } else {
                captionBar
            }
        }
        .background(Color.zjBackground.ignoresSafeArea())
        .presentationDetents([.fraction(0.62), .large])
        .presentationDragIndicator(.visible)   // Telegram's 36×5 grab pill
        .presentationBackground(Color.zjBackground)
        .task { library.load(filter: filter) }
    }

    // MARK: - Caption + send bar

    private var captionBar: some View {
        HStack(spacing: 10) {
            TextField(t("attachment.caption", "Подпись…"), text: $caption, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.zjElevated,
                            in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Button {
                let chosen = selectedIDs.compactMap { id in
                    library.assets.first { $0.localIdentifier == id }
                }
                let cap = caption.trimmingCharacters(in: .whitespacesAndNewlines)
                dismiss()
                onSend(chosen, cap.isEmpty ? nil : cap)
            } label: {
                ZStack {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white)
                        .offset(x: -1)
                        .frame(width: 48, height: 48)
                        .background(Color(red: 0.0, green: 0.533, blue: 1.0), in: Circle())   // #0088FF
                    // Telegram count pill on the send button: accent fill, white
                    // number, ringed in the bar background so it reads over the
                    // same-colour circle.
                    Text("\(selectedIDs.count)")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(Color(red: 0.0, green: 0.533, blue: 1.0), in: Circle())
                        .overlay(Circle().stroke(Color.zjBackground, lineWidth: 2))
                        .offset(x: 18, y: -16)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.zjBackground)
        .overlay(alignment: .top) { Divider().opacity(0.5) }
    }

    // MARK: - Header

    /// X to close + a tappable «Недавние ▾» menu that filters the grid to
    /// Фото / Видео / all. No grabber bar (the "white eyebrow").
    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 32, height: 32)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            Spacer()
            Menu {
                Button { setFilter(.all) }    label: { Label(MediaFilter.all.title, systemImage: "square.grid.2x2") }
                Button { setFilter(.photos) } label: { Label(MediaFilter.photos.title, systemImage: "photo") }
                Button { setFilter(.videos) } label: { Label(MediaFilter.videos.title, systemImage: "video") }
            } label: {
                HStack(spacing: 4) {
                    Text(filter.title).font(.headline)
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(.primary)
            }
            Spacer()
            // Symmetry spacer so the menu stays centered.
            Color.clear.frame(width: 32, height: 32)
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private func setFilter(_ f: MediaFilter) {
        guard f != filter else { return }
        filter = f
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { selectedIDs.removeAll() }
        library.load(filter: f)
    }

    // MARK: - Grid

    @ViewBuilder
    private var content: some View {
        switch library.status {
        case .denied, .restricted:
            permissionDenied
        default:
            gridScroll
        }
    }

    private var gridScroll: some View {
        GeometryReader { geo in
            let side = (geo.size.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            let cols = Array(repeating: GridItem(.fixed(side), spacing: gap), count: columns)
            ScrollView {
                LazyVGrid(columns: cols, spacing: gap) {
                    cameraCell(side: side)
                    ForEach(library.assets, id: \.localIdentifier) { asset in
                        GalleryCell(
                            asset: asset,
                            library: library,
                            order: order(of: asset),
                            side: side,
                            onTap: { toggle(asset) }
                        )
                        .background(GeometryReader { p in
                            Color.clear.preference(key: CellFramesKey.self,
                                                   value: [asset.localIdentifier: p.frame(in: .named("grid"))])
                        })
                    }
                }
                .simultaneousGesture(selectionDrag)
            }
            .coordinateSpace(name: "grid")
            .onPreferenceChange(CellFramesKey.self) { cellFrames = $0 }
        }
    }

    /// Telegram hold-and-drag: a HORIZONTAL sweep across cells selects (or
    /// clears) each photo it passes over; a vertical drag is left to the scroll
    /// view. The first cell's state decides whether the sweep adds or removes.
    private var selectionDrag: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("grid"))
            .onChanged { v in
                if dragFailed { return }
                if !dragActive {
                    let dx = abs(v.translation.width), dy = abs(v.translation.height)
                    if dy > dx { dragFailed = true; return }        // vertical → scroll, not select
                    guard dx >= 8 else { return }
                    let startID = assetID(at: v.startLocation)
                    dragSelecting = startID.map { !selectedIDs.contains($0) } ?? true
                    dragActive = true
                    if let s = startID { dragSet(s, selecting: dragSelecting) }
                }
                if let id = assetID(at: v.location) { dragSet(id, selecting: dragSelecting) }
            }
            .onEnded { _ in dragActive = false; dragFailed = false }
    }

    /// The photo whose (grid-space) frame contains a point, if any.
    private func assetID(at point: CGPoint) -> String? {
        cellFrames.first { $0.value.contains(point) }?.key
    }

    /// Force a photo to the sweep's target state (respecting the 10-item cap).
    private func dragSet(_ id: String, selecting: Bool) {
        let isSel = selectedIDs.contains(id)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            if selecting, !isSel, selectedIDs.count < 10 {
                selectedIDs.append(id)
                UISelectionFeedbackGenerator().selectionChanged()
            } else if !selecting, isSel {
                selectedIDs.removeAll { $0 == id }
                UISelectionFeedbackGenerator().selectionChanged()
            }
        }
    }

    private func cameraCell(side: CGFloat) -> some View {
        Button {
            dismiss()
            onSelect(.camera)
        } label: {
            ZStack {
                Color.zjElevated
                VStack(spacing: 6) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 26, weight: .semibold))
                    Text(t("attachment.camera", "Камера"))
                        .font(.caption2.weight(.medium))
                }
                .foregroundStyle(.primary)
            }
            .frame(width: side, height: side)
            .clipped()
        }
        .buttonStyle(.plain)
    }

    private var permissionDenied: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(t("attachment.noAccess", "Нет доступа к галерее"))
                .font(.headline)
            Text(t("attachment.noAccessHint", "Разрешите доступ к фото в Настройках, чтобы отправлять снимки."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(t("attachment.openSettings", "Открыть Настройки")) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 32)
    }

    // MARK: - Bottom shortcut row

    private var bottomBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 26) {
                shortcutTile(label: t("attachment.gallery", "Галерея"),
                             icon: "photo.fill.on.rectangle.fill",
                             tint: Color(red: 0.66, green: 0.33, blue: 0.97),
                             active: true) { }
                ForEach(shortcuts) { opt in
                    shortcutTile(label: label(for: opt), icon: opt.icon, tint: opt.tint, active: false) {
                        dismiss()
                        onSelect(opt)
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
        }
        .background(Color.zjBackground)
        .overlay(alignment: .top) { Divider().opacity(0.5) }
    }

    private func shortcutTile(label: String, icon: String, tint: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(active ? tint : Color(red: 0.585, green: 0.585, blue: 0.585))   // #959595
                Text(label)
                    .font(.system(size: 10, weight: active ? .medium : .regular))
                    .foregroundStyle(active ? tint : Color(red: 0.585, green: 0.585, blue: 0.585))
                    .lineLimit(1)
            }
            .frame(width: 64)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Selection

    private func order(of asset: PHAsset) -> Int? {
        guard let idx = selectedIDs.firstIndex(of: asset.localIdentifier) else { return nil }
        return idx + 1
    }

    private func toggle(_ asset: PHAsset) {
        // Haptic only on a real selection change — a tap rejected by the 10-item
        // cap shouldn't feel like a successful pick.
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            if let idx = selectedIDs.firstIndex(of: asset.localIdentifier) {
                selectedIDs.remove(at: idx)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else if selectedIDs.count < 10 {
                selectedIDs.append(asset.localIdentifier)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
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
}

// MARK: - Gallery cell

/// Visible cell frames (assetID → frame in the grid coordinate space), so the
/// select-sweep pan can find which photo is under the finger.
private struct CellFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// One photo/video thumbnail with a Telegram selection bubble (an empty
/// white-ringed circle, or a filled blue circle carrying the 1-based pick
/// order). Selecting dims + insets the thumbnail so the tap reads.
private struct GalleryCell: View {
    let asset: PHAsset
    let library: PhotoLibraryModel
    let order: Int?
    let side: CGFloat
    let onTap: () -> Void

    @State private var thumb: UIImage?

    private var selected: Bool { order != nil }

    var body: some View {
        // A Button (not .onTapGesture) so taps reliably register inside the
        // LazyVGrid/ScrollView — onTapGesture was being swallowed there.
        Button(action: onTap) {
            ZStack {
                Color(.tertiarySystemFill)
                if let thumb {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFill()
                        .frame(width: side, height: side)
                        .clipped()
                }
            }
            .frame(width: side, height: side)
            .clipped()
            .scaleEffect(selected ? 0.86 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selected)
            .overlay(alignment: .bottomLeading) { durationBadge }
            .overlay(alignment: .topTrailing) { selectionBubble }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: side) { load() }
    }

    private var selectionBubble: some View {
        // Telegram media-picker badge: 27pt circle, white ring + soft shadow,
        // accent #0088FF fill with the numbered pick order (SF Rounded), empty
        // (ring only) when unselected. Inset 3pt from the top-right.
        ZStack {
            if selected {
                Circle().fill(Color(red: 0.0, green: 0.533, blue: 1.0))
                    .overlay(Circle().stroke(.white, lineWidth: 1.5))
                Text("\(order ?? 0)")
                    .font(.system(size: (order ?? 0) < 10 ? 16 : 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
            } else {
                Circle().stroke(.white, lineWidth: 1.5)
            }
        }
        .frame(width: 27, height: 27)
        .shadow(color: .black.opacity(0.22), radius: 2.5)
        .padding(3)
    }

    @ViewBuilder
    private var durationBadge: some View {
        if asset.mediaType == .video {
            Text(VoiceMessageView.fmt(Int(asset.duration.rounded())))
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(.black.opacity(0.55), in: Capsule())
                .padding(5)
        }
    }

    private func load() {
        let scale = UIScreen.main.scale
        let target = CGSize(width: side * scale, height: side * scale)
        library.requestThumbnail(asset, size: target) { img in
            if let img { thumb = img }
        }
    }
}

// MARK: - Media filter

/// Which media the «Недавние ▾» menu shows. RU titles stay Russian.
enum MediaFilter {
    case all, photos, videos

    var title: String {
        switch self {
        case .all:    return "Недавние"
        case .photos: return "Фото"
        case .videos: return "Видео"
        }
    }

    var predicate: NSPredicate {
        switch self {
        case .all:
            return NSPredicate(format: "mediaType == %d || mediaType == %d",
                               PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        case .photos:
            return NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        case .videos:
            return NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        }
    }
}

// MARK: - Photo library model

/// Fetches recent photos/videos (per the active filter) from the device
/// library and vends thumbnails through a caching image manager. Requests
/// read access on first `load()`; publishes the authorization status so the
/// sheet can show a "grant access" fallback when denied.
@MainActor
final class PhotoLibraryModel: ObservableObject {
    @Published var assets: [PHAsset] = []
    @Published var status: PHAuthorizationStatus = .notDetermined

    private var filter: MediaFilter = .all
    private let imageManager = PHCachingImageManager()

    func load(filter: MediaFilter) {
        self.filter = filter
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        status = current
        switch current {
        case .authorized, .limited:
            fetch()
        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] new in
                Task { @MainActor in
                    self?.status = new
                    if new == .authorized || new == .limited { self?.fetch() }
                }
            }
        default:
            break
        }
    }

    private func fetch() {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.predicate = filter.predicate
        opts.fetchLimit = 300
        let result = PHAsset.fetchAssets(with: opts)
        var arr: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in arr.append(asset) }
        assets = arr
    }

    func requestThumbnail(_ asset: PHAsset, size: CGSize, completion: @escaping (UIImage?) -> Void) {
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = true
        imageManager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: opts) { image, _ in
            DispatchQueue.main.async { completion(image) }
        }
    }
}
