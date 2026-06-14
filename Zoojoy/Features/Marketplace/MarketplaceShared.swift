import SwiftUI
import PhotosUI

/// Marketplace coral accent — matches the RN `#FF6B6B` used across the
/// shop screens. Kept local (Mkt-prefixed) so it never clashes with the
/// app-wide accent.
extension Color {
    static let mktCoral = Color(red: 1.0, green: 0x6B / 255, blue: 0x6B / 255)
}

/// "12 000 сум" with a Russian grouping separator. The marketplace
/// prices are integer UZS (`price_uzs`), distinct from the Double-based
/// `rubFormat` used by the Animals domain.
func mktPrice(_ value: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.groupingSeparator = " "
    f.maximumFractionDigits = 0
    return f.string(from: NSNumber(value: value)) ?? "\(value)"
}

/// Blue verification check next to a store name — the SwiftUI stand-in
/// for the RN `<VerifiedTick>` SVG.
struct MktVerifiedTick: View {
    var size: CGFloat = 16
    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .font(.system(size: size))
            .foregroundStyle(Color(red: 0x37 / 255, green: 0x9B / 255, blue: 0xFF / 255))
    }
}

/// Square product thumbnail with a package placeholder, mirroring the
/// RN cards. Falls back to an SF Symbol when no image is set.
struct MktProductThumb: View {
    let url: URL?
    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack {
                Color(.secondarySystemBackground)
                Image(systemName: "shippingbox.fill")
                    .font(.title2)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// Store logo square — image when present, else the store initial on a
/// coral tint. Used in seller cards / headers.
struct MktStoreLogo: View {
    let url: URL?
    let initial: String
    var size: CGFloat = 56
    var corner: CGFloat = 16
    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: { logoPlaceholder }
            } else {
                logoPlaceholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    private var logoPlaceholder: some View {
        ZStack {
            Color.mktCoral.opacity(0.18)
            Text(initial)
                .font(.system(size: size * 0.42, weight: .black))
                .foregroundStyle(Color.mktCoral)
        }
    }
}

/// Status pill on a seller's own product list (active / out / hidden /
/// moderated), colour-matched to the RN badge palette.
struct MktStatusBadge: View {
    let status: String
    var body: some View {
        Text(MktOptions.statusLabel(status))
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(bg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .foregroundStyle(fg)
    }

    private var bg: Color {
        switch status {
        case "active":    return Color(red: 0xD1 / 255, green: 0xFA / 255, blue: 0xE5 / 255)
        case "out":       return Color(red: 0xFE / 255, green: 0xF3 / 255, blue: 0xC7 / 255)
        case "hidden":    return Color(red: 0xFE / 255, green: 0xE2 / 255, blue: 0xE2 / 255)
        case "moderated": return Color(red: 0xE0 / 255, green: 0xE7 / 255, blue: 0xFF / 255)
        default:          return Color(.secondarySystemBackground)
        }
    }
    private var fg: Color {
        switch status {
        case "active":    return Color(red: 0x06 / 255, green: 0x5F / 255, blue: 0x46 / 255)
        case "out":       return Color(red: 0x92 / 255, green: 0x40 / 255, blue: 0x0E / 255)
        case "hidden":    return Color(red: 0x99 / 255, green: 0x1B / 255, blue: 0x1B / 255)
        case "moderated": return Color(red: 0x37 / 255, green: 0x30 / 255, blue: 0xA3 / 255)
        default:          return .secondary
        }
    }
}

/// Loads JPEG/PNG `Data` from `PhotosPickerItem`s for product uploads.
@MainActor
enum MktPhotoLoader {
    static func load(_ items: [PhotosPickerItem], limit: Int = 10) async -> [MarketplaceAPI.UploadImage] {
        var out: [MarketplaceAPI.UploadImage] = []
        for item in items.prefix(limit) {
            if let data = try? await item.loadTransferable(type: Data.self) {
                let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
                out.append(.init(
                    data: data,
                    filename: isPNG ? "photo.png" : "photo.jpg",
                    mime: isPNG ? "image/png" : "image/jpeg"
                ))
            }
        }
        return out
    }
}

/// Pull the HTTP status out of an `APIError` so screens can branch on
/// 403 (not a seller) vs other failures — mirrors the RN
/// `error?.response?.status` checks.
func mktStatus(_ error: Error) -> Int? {
    if case let .server(status, _) = (error as? APIError) { return status }
    return nil
}
