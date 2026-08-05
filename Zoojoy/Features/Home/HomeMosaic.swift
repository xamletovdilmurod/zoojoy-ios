import SwiftUI

/// Where the rest of Zoojoy lives, laid out as a mosaic instead of a row of
/// identical icons: the one urgent destination — потеряшки — takes a wide
/// amber plate at the top, and the four calmer ones sit under it as cards
/// that say what they are for.
struct HomeMosaic: View {
    let reduceMotion: Bool
    let onTap: (HomeShortcutDestination) -> Void

    private let columns = [GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(spacing: 10) {
            leadTile(HomeDestination.lead)

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(HomeDestination.grid) { tile in
                    gridTile(tile)
                }
            }
        }
        .padding(.horizontal, 20)
    }

    // MARK: Lead plate

    private func leadTile(_ tile: HomeDestination) -> some View {
        Button { onTap(tile.destination) } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.white.opacity(0.22))
                        .frame(width: 48, height: 48)
                    Image(systemName: tile.symbol)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(tile.title)
                            .font(.system(size: 16, weight: .black))
                            .foregroundStyle(.white)
                        UrgentPip(active: !reduceMotion)
                    }
                    Text(tile.subtitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(0.2), in: Circle())
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(colors: [HomePalette.amber, HomePalette.flame],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: HomePalette.flame.opacity(0.3), radius: 14, y: 7)
        }
        .buttonStyle(.plain)
        .pressable(scale: 0.97)
    }

    // MARK: Grid cards

    private func gridTile(_ tile: HomeDestination) -> some View {
        Button { onTap(tile.destination) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: tile.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tile.tint)
                    .frame(width: 34, height: 34)
                    .background(tile.tint.opacity(0.15),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Spacer(minLength: 8)

                Text(tile.title)
                    .font(.system(size: 13.5, weight: .heavy))
                    .foregroundStyle(HomePalette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(tile.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(HomePalette.muted)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 100, alignment: .topLeading)
            .padding(13)
            .background(
                ZStack {
                    Color.zjGroupedElevated
                    RadialGradient(colors: [tile.tint.opacity(0.18), .clear],
                                   center: .topTrailing, startRadius: 2, endRadius: 130)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(tile.tint.opacity(0.18), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.07), radius: 8, y: 4)
        }
        .buttonStyle(.plain)
        .pressable(scale: 0.96)
    }
}

/// Slow amber beacon on the lost-pets plate — the only looping animation in
/// the mosaic, because it is the only thing on it that is time-critical.
private struct UrgentPip: View {
    let active: Bool
    @State private var on = false

    var body: some View {
        Circle()
            .fill(.white)
            .frame(width: 6, height: 6)
            .opacity(on ? 0.35 : 1)
            .animation(active ? .easeInOut(duration: 1.1).repeatForever(autoreverses: true) : nil,
                       value: on)
            .onAppear { if active { on = true } }
    }
}
