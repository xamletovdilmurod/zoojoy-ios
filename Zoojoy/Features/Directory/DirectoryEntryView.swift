import SwiftUI

@MainActor
final class DirectoryEntryViewModel: ObservableObject {
    @Published var entry: DirectoryDetail?
    @Published var loading = false
    @Published var error: String?

    let slug: String
    init(slug: String) { self.slug = slug }

    func load() async {
        loading = true
        error = nil
        if entry == nil,
           let cached: DirectoryDetail = ResponseCache.shared.object(
               for: DirectoryAPI.entryCacheKey(slug: slug)) {
            entry = cached
        }
        do {
            entry = try await DirectoryAPI.getEntry(slug: slug)
        } catch {
            if entry == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

private let dirCoverHeight: CGFloat = 200

/// Directory entry detail — magazine hero cover, identity card, phone
/// rows, description, social pills, call CTA. Public entry point:
/// `DirectoryEntryView(slug:)`.
struct DirectoryEntryView: View {
    @StateObject private var model: DirectoryEntryViewModel
    @State private var browser = InAppBrowser()

    init(slug: String) {
        _model = StateObject(wrappedValue: DirectoryEntryViewModel(slug: slug))
    }

    var body: some View {
        content
            .inAppBrowser(browser)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let entry = model.entry {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: URL(string: entry.shareURL) ?? URL(string: "https://www.zoojoy.uz")!,
                                  message: Text(entry.name)) {
                            Image(systemName: "square.and.arrow.up").foregroundStyle(Color.dirCoral)
                        }
                    }
                }
            }
            .task { if model.entry == nil { await model.load() } }
    }

    @ViewBuilder private var content: some View {
        if let entry = model.entry {
            ScrollView {
                VStack(spacing: 0) {
                    cover(entry)
                    identityCard(entry)
                        .padding(.horizontal, 16)
                        .padding(.top, -36)

                    let phones = entry.resolvedPhones
                    if !phones.isEmpty { phonesSection(phones) }
                    if !entry.description.isEmpty { descriptionSection(entry) }
                    socialSection(entry)
                    if let first = phones.first { callCTA(first) }
                }
                .padding(.bottom, 40)
            }
            .ignoresSafeArea(edges: .top)
        } else if let error = model.error {
            LoadFailureView(message: error) { Task { await model.load() } }
        } else {
            skeleton
        }
    }

    /// Cold-load placeholder — cover band → overlapping identity card →
    /// phone rows, so the real entry fills in place instead of popping.
    private var skeleton: some View {
        ScrollView {
            VStack(spacing: 0) {
                Color(.systemGray5).frame(maxWidth: .infinity).frame(height: dirCoverHeight)
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(.systemGray5)).frame(width: 64, height: 64)
                        VStack(alignment: .leading, spacing: 8) {
                            SkeletonBar(width: 110, height: 10)
                            SkeletonBar(width: 160, height: 20)
                        }
                        Spacer(minLength: 0)
                    }
                    SkeletonBar(height: 13)
                    SkeletonBar(width: 180, height: 13)
                }
                .padding(18)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.top, -36)

                VStack(alignment: .leading, spacing: 8) {
                    SkeletonBar(width: 140, height: 10)
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.systemGray5)).frame(width: 38, height: 38)
                            VStack(alignment: .leading, spacing: 6) {
                                SkeletonBar(width: 150, height: 15)
                                SkeletonBar(width: 90, height: 10)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
                .padding(.horizontal, 16).padding(.top, 20)
            }
        }
        .ignoresSafeArea(edges: .top)
        .shimmering()
        .allowsHitTesting(false)
    }

    private func cover(_ entry: DirectoryDetail) -> some View {
        ZStack(alignment: .top) {
            if let url = URL(string: entry.coverUrl), !entry.coverUrl.isEmpty {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: dirCoverHeight)
                            .clipped()
                    } else {
                        coralGradient
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: dirCoverHeight)
                .clipped()
            } else {
                coralGradient.frame(maxWidth: .infinity).frame(height: dirCoverHeight)
            }
            LinearGradient(colors: [.black.opacity(0.45), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 90)
        }
        .frame(maxWidth: .infinity)
        .frame(height: dirCoverHeight)
        .clipped()
    }

    private var coralGradient: some View {
        LinearGradient(
            colors: [Color(red: 1.0, green: 0x8C / 255, blue: 0x61 / 255),
                     Color.dirCoral,
                     Color(red: 0x9B / 255, green: 0x85 / 255, blue: 0xFC / 255)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }

    private func identityCard(_ entry: DirectoryDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                DirLogo(url: entry.logoUrl, initial: String(entry.name.prefix(1)).uppercased(),
                        size: 64, corner: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(dirCategoryDetailLabel(entry.category))
                        .font(.system(size: 10, weight: .heavy))
                        .textCase(.uppercase).kerning(1.4)
                        .foregroundStyle(Color.dirCoral)
                    HStack(spacing: 6) {
                        Text(entry.name)
                            .font(.system(size: 19, weight: .black))
                            .lineLimit(3)
                        if entry.isVerified { DirVerifiedTick(size: 16) }
                    }
                    if entry.isEmergency {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.circle").font(.system(size: 11))
                            Text("24/7 экстренно").font(.system(size: 10.5, weight: .heavy))
                        }
                        .foregroundStyle(Color.dirEmergency)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.dirEmergency.opacity(0.14), in: Capsule())
                        .padding(.top, 4)
                    }
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 8) {
                metaRow(icon: "mappin.and.ellipse",
                        text: entry.address.isEmpty ? entry.city : "\(entry.city) · \(entry.address)")
                if !entry.hoursText.isEmpty {
                    metaRow(icon: "clock", text: entry.hoursText)
                }
            }
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.dirCoral.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.06), radius: 18, y: 8)
    }

    private func metaRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Color.dirCoral)
            Text(text).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(3)
        }
    }

    private func phonesSection(_ phones: [DirectoryPhone]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DirSectionEyebrow(icon: "phone", label: "Контактные номера")
            VStack(spacing: 8) {
                ForEach(phones, id: \.self) { p in
                    phoneRow(p)
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 20)
    }

    private func phoneRow(_ p: DirectoryPhone) -> some View {
        let emergency = dirIsEmergencyLabel(p.label)
        return Button { dirCall(p.number) } label: {
            HStack(spacing: 12) {
                ZStack {
                    (emergency ? Color.dirEmergency : Color.dirCoral).opacity(emergency ? 0.16 : 0.14)
                    Image(systemName: "phone")
                        .font(.system(size: 16))
                        .foregroundStyle(emergency ? Color.dirEmergency : Color.dirCoral)
                }
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(p.number)
                        .font(.system(size: 15, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    if !p.label.isEmpty {
                        Text(p.label)
                            .font(.system(size: 10.5, weight: .heavy))
                            .textCase(.uppercase).kerning(1.2)
                            .foregroundStyle(emergency ? Color.dirEmergency : Color.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "phone.arrow.up.right").font(.system(size: 15)).foregroundStyle(Color.dirWarm)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.dirCoral.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func descriptionSection(_ entry: DirectoryDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DirSectionEyebrow(icon: "doc.text", label: "О компании")
            Text(entry.description)
                .font(.system(size: 14))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.dirCoral.opacity(0.12), lineWidth: 1))
        }
        .padding(.horizontal, 16).padding(.top, 20)
    }

    @ViewBuilder private func socialSection(_ entry: DirectoryDetail) -> some View {
        let hasAny = !entry.telegram.isEmpty || !entry.instagram.isEmpty
            || !entry.facebook.isEmpty || !entry.website.isEmpty || !entry.channelUrl.isEmpty
        if hasAny {
            VStack(alignment: .leading, spacing: 10) {
                DirSectionEyebrow(icon: "link", label: "Соцсети и сайт")
                FlowWrap(spacing: 8) {
                    if !entry.telegramURL.isEmpty {
                        socialPill("paperplane.fill", "Telegram", Color(red: 0x22 / 255, green: 0x9E / 255, blue: 0xD9 / 255)) {
                            browser.open(entry.telegramURL)
                        }
                    }
                    if !entry.instagram.isEmpty {
                        socialPill("camera.fill", "Instagram", Color(red: 0xE1 / 255, green: 0x30 / 255, blue: 0x6C / 255)) {
                            browser.open(entry.instagram)
                        }
                    }
                    if !entry.facebook.isEmpty {
                        socialPill("f.circle.fill", "Facebook", Color(red: 0x18 / 255, green: 0x77 / 255, blue: 0xF2 / 255)) {
                            browser.open(entry.facebook)
                        }
                    }
                    if !entry.website.isEmpty {
                        socialPill("globe", "Сайт", Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255)) {
                            browser.open(entry.website)
                        }
                    }
                    if !entry.channelUrl.isEmpty {
                        socialPill("dot.radiowaves.left.and.right", "Канал", Color.dirCoral, fill: true) {
                            browser.open(entry.channelUrl)
                        }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 20)
        }
    }

    private func socialPill(_ icon: String, _ label: String, _ brand: Color, fill: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 14))
                Text(label).font(.system(size: 13, weight: .heavy))
            }
            .foregroundStyle(fill ? Color.white : brand)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(fill ? brand : Color.dirCoral.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(fill ? Color.clear : Color.dirCoral.opacity(0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func callCTA(_ phone: DirectoryPhone) -> some View {
        Button { dirCall(phone.number) } label: {
            HStack(spacing: 8) {
                Image(systemName: "phone.arrow.up.right").font(.system(size: 17))
                Text("Позвонить").font(.system(size: 15, weight: .black))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                LinearGradient(colors: [Color(red: 1.0, green: 0x8C / 255, blue: 0x61 / 255), Color.dirCoral],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.top, 24)
    }
}

/// Lightweight flow layout for the social pills (iOS 16+ Layout).
struct FlowWrap: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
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
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
