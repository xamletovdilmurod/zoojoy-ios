import SwiftUI

/// Full-screen, zoomable photo viewer — pinch + double-tap to zoom, drag
/// to pan while zoomed, swipe-down to dismiss. The SwiftUI port of the
/// RN chat image lightbox the message bubble opens on photo tap.
///
/// Adoption:
///
///     @State private var photo: ImageViewerItem?
///     …
///     .imageViewer(item: $photo)
///     Image(...).onTapGesture { photo = ImageViewerItem(url: imageURL, local: localURL) }
///
/// `local` (a just-picked / cached `file://` URL) is preferred so the
/// user's own freshly-sent photo opens instantly without a network
/// round-trip; it falls back to `url`.

// MARK: - Item

struct ImageViewerItem: Identifiable, Equatable {
    let id = UUID()
    var url: URL?
    var local: URL?
    var caption: String?

    init(url: URL?, local: URL? = nil, caption: String? = nil) {
        self.url = url
        self.local = local
        self.caption = caption
    }

    /// Prefer a real local file, then the on-disk chat-media cache slot (keyed
    /// by the STABLE resource id, so it survives the signed URL rotating /
    /// expiring), and only fall back to the network URL for a photo that was
    /// never cached. This is why a re-entered photo opens instantly instead of
    /// graying out behind an expired `secure-chat-media` signature.
    var resolved: URL? {
        if let local, local.isFileURL { return local }
        if let url, let cached = ChatMediaCache.cached(for: url, kind: .photo) { return cached }
        return url
    }
}

// MARK: - Viewer

struct ImageViewer: View {
    let item: ImageViewerItem
    var onClose: () -> Void

    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var drag: CGSize = .zero
    @State private var dismissProgress: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.opacity(1 - dismissProgress * 0.6).ignoresSafeArea()

            AsyncImage(url: item.resolved) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                case .failure:
                    Image(systemName: "photo")
                        .font(.system(size: 48)).foregroundStyle(.white.opacity(0.6))
                default:
                    ProgressView().tint(.white)
                }
            }
            .scaleEffect(scale * pinch)
            .offset(x: offset.width + drag.width,
                    y: offset.height + drag.height)
            .gesture(magnification)
            .simultaneousGesture(panOrDismiss)
            .onTapGesture(count: 2) { toggleZoom() }

            if let caption = item.caption, !caption.isEmpty, dismissProgress < 0.05 {
                VStack {
                    Spacer()
                    Text(caption)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(.black.opacity(0.35))
                }
                .ignoresSafeArea(edges: .bottom)
                .transition(.opacity)
            }

            VStack {
                HStack {
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding()
                }
                Spacer()
            }
            .opacity(1 - dismissProgress)
        }
        .statusBarHidden()
    }

    private var magnification: some Gesture {
        MagnificationGesture()
            .updating($pinch) { value, state, _ in state = value }
            .onEnded { value in
                scale = min(max(scale * value, 1), 5)
                if scale <= 1 { withAnimation(.spring) { offset = .zero } }
            }
    }

    /// While zoomed-in, a drag pans the image. At natural scale a
    /// downward drag dims + slides the photo and dismisses on release —
    /// the standard photo-viewer swipe-down-to-close gesture.
    private var panOrDismiss: some Gesture {
        DragGesture()
            .updating($drag) { value, state, _ in
                state = value.translation
            }
            .onChanged { value in
                if scale <= 1 {
                    dismissProgress = min(1, max(0, value.translation.height / 240))
                }
            }
            .onEnded { value in
                if scale > 1 {
                    offset.width += value.translation.width
                    offset.height += value.translation.height
                } else if value.translation.height > 120 {
                    onClose()
                } else {
                    withAnimation(.easeOut(duration: 0.2)) { dismissProgress = 0 }
                }
            }
    }

    private func toggleZoom() {
        withAnimation(.spring) {
            if scale > 1 { scale = 1; offset = .zero }
            else { scale = 2.5 }
        }
    }
}

// MARK: - Modifier

private struct ImageViewerModifier: ViewModifier {
    @Binding var item: ImageViewerItem?
    var zoomID: AnyHashable? = nil
    var zoomNS: Namespace.ID? = nil

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $item) { current in
            viewer(current)
        }
    }

    @ViewBuilder
    private func viewer(_ current: ImageViewerItem) -> some View {
        if let zoomID, let zoomNS {
            ImageViewer(item: current) { item = nil }
                .zoomTarget(id: zoomID, in: zoomNS)
        } else {
            ImageViewer(item: current) { item = nil }
        }
    }
}

// MARK: - Paged gallery viewer

/// A set of photos opened as a swipeable lightbox, starting at `index`.
struct ImageGalleryItem: Identifiable, Equatable {
    let id = UUID()
    var items: [ImageViewerItem]
    var index: Int
}

/// Full-screen gallery: horizontal-swipe between photos (paged), pinch /
/// double-tap to zoom each, pan while zoomed. Close via the ✕ button.
struct ImageGalleryViewer: View {
    let gallery: ImageGalleryItem
    var onClose: () -> Void
    @State private var index: Int

    init(gallery: ImageGalleryItem, onClose: @escaping () -> Void) {
        self.gallery = gallery
        self.onClose = onClose
        _index = State(initialValue: min(max(gallery.index, 0), max(gallery.items.count - 1, 0)))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $index) {
                ForEach(Array(gallery.items.enumerated()), id: \.offset) { i, item in
                    ZoomableImagePage(item: item).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: gallery.items.count > 1 ? .automatic : .never))
            .indexViewStyle(.page(backgroundDisplayMode: .interactive))

            VStack {
                HStack {
                    if gallery.items.count > 1 {
                        Text("\(index + 1) / \(gallery.items.count)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
                .padding()
                Spacer()
            }
        }
        .statusBarHidden()
    }
}

/// One zoomable page inside the gallery. The pan gesture is attached ONLY
/// when zoomed, so at natural scale the parent `TabView` keeps the
/// horizontal swipe for paging.
private struct ZoomableImagePage: View {
    let item: ImageViewerItem
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var panDrag: CGSize = .zero

    var body: some View {
        let img = AsyncImage(url: item.resolved) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFit()
            case .failure:
                Image(systemName: "photo").font(.system(size: 48)).foregroundStyle(.white.opacity(0.6))
            default: ProgressView().tint(.white)
            }
        }
        .scaleEffect(scale * pinch)
        .offset(x: offset.width + panDrag.width, y: offset.height + panDrag.height)
        .gesture(magnification)
        .onTapGesture(count: 2) { toggleZoom() }

        Group {
            if scale > 1 { img.gesture(panGesture) } else { img }
        }
    }

    private var magnification: some Gesture {
        MagnificationGesture()
            .updating($pinch) { value, state, _ in state = value }
            .onEnded { value in
                scale = min(max(scale * value, 1), 5)
                if scale <= 1 { withAnimation(.spring) { offset = .zero } }
            }
    }

    private var panGesture: some Gesture {
        DragGesture()
            .updating($panDrag) { value, state, _ in state = value.translation }
            .onEnded { value in
                offset.width += value.translation.width
                offset.height += value.translation.height
            }
    }

    private func toggleZoom() {
        withAnimation(.spring) {
            if scale > 1 { scale = 1; offset = .zero } else { scale = 2.5 }
        }
    }
}

private struct ImageGalleryModifier: ViewModifier {
    @Binding var item: ImageGalleryItem?
    func body(content: Content) -> some View {
        content.fullScreenCover(item: $item) { current in
            ImageGalleryViewer(gallery: current) { item = nil }
        }
    }
}

extension View {
    /// Present a full-screen zoomable photo viewer whenever the bound
    /// `ImageViewerItem?` becomes non-nil; clears it on dismiss.
    func imageViewer(item: Binding<ImageViewerItem?>) -> some View {
        modifier(ImageViewerModifier(item: item))
    }

    /// Present a swipeable multi-photo gallery lightbox.
    func imageGallery(item: Binding<ImageGalleryItem?>) -> some View {
        modifier(ImageGalleryModifier(item: item))
    }

    /// Same, but the viewer zooms out of a matching `zoomSource(id:in:)`
    /// on the tapped thumbnail (iOS 18+; a standard cover below).
    func imageViewer(item: Binding<ImageViewerItem?>,
                     zoomID: some Hashable, in namespace: Namespace.ID) -> some View {
        modifier(ImageViewerModifier(item: item, zoomID: AnyHashable(zoomID), zoomNS: namespace))
    }
}
