import SwiftUI
import PhotosUI

enum ProductEditMode {
    case create
    case edit(MyProduct)
}

@MainActor
final class ProductEditViewModel: ObservableObject {
    let mode: ProductEditMode

    @Published var title: String
    @Published var description: String
    @Published var price: String
    @Published var animalType: String
    @Published var category: String
    @Published var status: String
    @Published var inStock: Bool

    @Published var existing: [ProductImage]
    @Published var pickerItems: [PhotosPickerItem] = []
    @Published var newImages: [MarketplaceAPI.UploadImage] = []

    @Published var busy = false
    @Published var fieldErrors: [String: String] = [:]
    @Published var alertError: String?
    @Published var didSave = false

    init(mode: ProductEditMode) {
        self.mode = mode
        switch mode {
        case .create:
            title = ""; description = ""; price = ""
            animalType = "universal"; category = "other"; status = "active"
            inStock = true; existing = []
        case let .edit(p):
            title = p.title
            description = p.description
            price = p.priceUzs > 0 ? String(p.priceUzs) : ""
            animalType = p.animalType
            category = p.category
            status = p.status
            inStock = p.inStock
            existing = p.images
        }
    }

    var navTitle: String {
        if case .edit = mode { return t("marketplace.edit.titleEdit", "Изменить товар") }
        return t("marketplace.edit.titleNew", "Новый товар")
    }
    var submitLabel: String {
        if case .edit = mode { return t("marketplace.edit.submitEdit", "Сохранить изменения") }
        return t("marketplace.edit.submitNew", "Создать товар")
    }

    func loadPicked() async {
        let loaded = await MktPhotoLoader.load(pickerItems)
        newImages.append(contentsOf: loaded)
        pickerItems = []
    }

    func removeNew(at index: Int) {
        guard newImages.indices.contains(index) else { return }
        newImages.remove(at: index)
    }

    func removeExisting(_ image: ProductImage) async {
        let snapshot = existing
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            existing.removeAll { $0.id == image.id }
        }
        do {
            try await MarketplaceAPI.deleteMyProductImage(imageId: image.id)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { existing = snapshot }
            alertError = zjErrorMessage(error)
        }
    }

    func submit() async {
        fieldErrors = [:]
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let priceValue = Int(price.trimmingCharacters(in: .whitespaces)) ?? 0
        // Surface the required-field problems inline before the round-trip —
        // the server flattens its per-field errors into one alert string, so
        // we catch the obvious cases here to keep the labels actionable.
        var errs: [String: String] = [:]
        if trimmedTitle.isEmpty { errs["title"] = t("marketplace.edit.errTitle", "Укажите название.") }
        if priceValue <= 0 { errs["price_uzs"] = t("marketplace.edit.errPrice", "Укажите цену больше нуля.") }
        if trimmedDesc.isEmpty { errs["description"] = t("marketplace.edit.errDescription", "Добавьте описание.") }
        guard errs.isEmpty else { fieldErrors = errs; return }

        busy = true
        defer { busy = false }
        let input = MarketplaceAPI.ProductInput(
            title: trimmedTitle,
            description: trimmedDesc,
            priceUzs: priceValue,
            animalType: animalType,
            category: category,
            status: status,
            inStock: inStock
        )
        do {
            switch mode {
            case .create:
                _ = try await MarketplaceAPI.createMyProduct(input, images: newImages)
            case let .edit(p):
                _ = try await MarketplaceAPI.updateMyProduct(id: p.id, input, images: newImages)
            }
            newImages = []
            didSave = true
        } catch {
            alertError = zjErrorMessage(error)
        }
    }
}

/// Shared product editor — used for both create and edit. Text fields,
/// segmented selectors, in-stock toggle, and a multi-image picker
/// (existing thumbnails get one-tap delete).
struct ProductEditView: View {
    @StateObject private var model: ProductEditViewModel
    let onChanged: () -> Void
    @Environment(\.dismiss) private var dismiss

    init(mode: ProductEditMode, onChanged: @escaping () -> Void) {
        _model = StateObject(wrappedValue: ProductEditViewModel(mode: mode))
        self.onChanged = onChanged
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                field(t("marketplace.edit.fieldTitle", "Название *"), error: model.fieldErrors["title"]) {
                    TextField("", text: $model.title)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(alignment: .top, spacing: 12) {
                    field(t("marketplace.edit.fieldPrice", "Цена (сум) *"), error: model.fieldErrors["price_uzs"]) {
                        TextField("", text: $model.price)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder)
                    }
                    field(t("marketplace.edit.fieldInStock", "В наличии")) {
                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                model.inStock.toggle()
                            }
                        } label: {
                            Text(model.inStock ? t("marketplace.edit.inStockYes", "✓ Да") : t("marketplace.edit.inStockNo", "✗ Нет"))
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity).padding(.vertical, 8)
                                .foregroundStyle(model.inStock ? Color.mktCoral : .secondary)
                                .background(model.inStock ? Color.mktCoral.opacity(0.12) : Color(.secondarySystemBackground),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(model.inStock ? Color.mktCoral : Color(.separator), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(width: 120)
                }

                field(t("marketplace.edit.fieldDescription", "Описание *"), error: model.fieldErrors["description"]) {
                    TextEditor(text: $model.description)
                        .frame(minHeight: 110)
                        .padding(4)
                        .background(Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                segmented(t("marketplace.edit.fieldAnimal", "Для какого животного *"), value: $model.animalType,
                          options: MktOptions.animalOptions, error: model.fieldErrors["animal_type"])
                segmented(t("marketplace.edit.fieldCategory", "Категория *"), value: $model.category,
                          options: MktOptions.categoryOptions, error: model.fieldErrors["category"])
                segmented(t("marketplace.edit.fieldStatus", "Статус"), value: $model.status, options: MktOptions.statusOptions)

                if !model.existing.isEmpty {
                    field(t("marketplace.edit.currentPhotos", "Текущие фото")) {
                        thumbGrid {
                            ForEach(model.existing) { img in
                                thumb(url: img.url, badgeColor: .red) {
                                    Task { await model.removeExisting(img) }
                                }
                            }
                        }
                    }
                }

                field(t("marketplace.edit.addPhoto", "Добавить фото")) {
                    thumbGrid {
                        ForEach(Array(model.newImages.enumerated()), id: \.offset) { idx, img in
                            thumb(image: UIImage(data: img.data),
                                  badgeColor: .gray) { model.removeNew(at: idx) }
                        }
                        PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 10,
                                     matching: .images) {
                            VStack(spacing: 2) {
                                Image(systemName: "plus").font(.title3)
                                Text(t("attachment.photo", "Фото")).font(.caption2.weight(.bold))
                            }
                            .foregroundStyle(Color.mktCoral)
                            .frame(width: 80, height: 80)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.mktCoral.opacity(0.5),
                                                  style: StrokeStyle(lineWidth: 2, dash: [5]))
                            )
                        }
                    }
                }

                Button {
                    Task { await model.submit() }
                } label: {
                    Group {
                        if model.busy { ProgressView().tint(.white) }
                        else { Text(model.submitLabel).font(.headline) }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 16)
                    .background(Color.mktCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
                }
                .disabled(model.busy)
                .padding(.top, 4)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(model.navTitle)
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .onChange(of: model.pickerItems) { _, items in
            if !items.isEmpty { Task { await model.loadPicked() } }
        }
        .onChange(of: model.didSave) { _, saved in
            if saved { onChanged(); dismiss() }
        }
        .alert(t("marketplace.edit.saveFailed", "Не удалось сохранить"), isPresented: Binding(
            get: { model.alertError != nil },
            set: { if !$0 { model.alertError = nil } }
        )) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: {
            Text(model.alertError ?? "")
        }
    }

    // MARK: Building blocks

    @ViewBuilder
    private func field<Content: View>(_ label: String, error: String? = nil,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            content()
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func segmented(_ label: String, value: Binding<String>,
                           options: [(value: String, label: String)], error: String? = nil) -> some View {
        field(label, error: error) {
            MktFlowChips(options: options, selected: value)
        }
    }

    private func thumbGrid<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 8)], spacing: 8) {
            content()
        }
    }

    private func thumb(url: URL? = nil, image: UIImage? = nil,
                       badgeColor: Color, remove: @escaping () -> Void) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    MktProductThumb(url: url)
                }
            }
            .frame(width: 80, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(badgeColor, in: Circle())
            }
            .offset(x: 6, y: -6)
        }
    }
}

/// Wrapping chip selector (the segmented control of the RN ProductForm).
struct MktFlowChips: View {
    let options: [(value: String, label: String)]
    @Binding var selected: String

    var body: some View {
        FlexibleWrap(options.map(\.value)) { value in
            let label = options.first { $0.value == value }?.label ?? value
            let active = selected == value
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    selected = value
                }
            } label: {
                Text(label)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .foregroundStyle(active ? .white : .primary)
                    .background(active ? Color.mktCoral : Color(.secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}

/// Minimal flow layout (iOS 17 `Layout`) for wrapping chips.
struct FlexibleWrap<Content: View>: View {
    let items: [String]
    let content: (String) -> Content

    init(_ items: [String], @ViewBuilder content: @escaping (String) -> Content) {
        self.items = items
        self.content = content
    }

    var body: some View {
        WrapLayout(spacing: 6) {
            ForEach(items, id: \.self) { content($0) }
        }
    }
}

struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
