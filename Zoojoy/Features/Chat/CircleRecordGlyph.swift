import SwiftUI

/// Zoojoy's circle-video record glyph — a rounded-square outline with a
/// filled inner circle. Mirrors the RN `CircleVideoIcon` (24×24 viewBox,
/// rounded-square stroke ~2.2, inner circle r≈4.2). Used for the
/// composer's voice⇄circle toggle entry.
struct CircleRecordGlyph: View {
    var size: CGFloat = 22
    var color: Color = .pink

    /// RN reference is authored in a 24-unit box; scale every measurement
    /// from there so the glyph matches at any rendered `size`.
    private var scale: CGFloat { size / 24 }
    private var stroke: CGFloat { 2.2 * scale }

    var body: some View {
        ZStack {
            CircleRecordSquare()
                .stroke(color, lineWidth: stroke)
                .frame(width: size, height: size)
            Circle()
                .fill(color)
                .frame(width: 8.4 * scale, height: 8.4 * scale)
        }
        .frame(width: size, height: size)
    }
}

/// The rounded-square outline: an 18×18 rect inset 3 units in the 24-unit
/// box, corner radius 5.5 — inset by half the stroke so the line sits fully
/// inside the bounds (no clipping at the frame edge).
private struct CircleRecordSquare: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 24
        let inset = 3 * unit + (2.2 * unit) / 2
        let corner = 5.5 * unit - (2.2 * unit) / 2
        let r = rect.insetBy(dx: inset, dy: inset)
        return Path(roundedRect: r, cornerRadius: max(0, corner), style: .continuous)
    }
}

#Preview {
    HStack(spacing: 24) {
        CircleRecordGlyph(size: 22, color: .pink)
        CircleRecordGlyph(size: 44, color: .blue)
    }
    .padding()
}
