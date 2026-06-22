import SwiftUI
import UIKit

@MainActor
final class AgreementViewModel: ObservableObject {
    @Published var request: AdoptionRequest?
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var busy = false
    @Published var confirmed: Set<String> = []
    @Published var signed = false

    let requestId: Int
    init(requestId: Int) { self.requestId = requestId }

    var context: AgreementContext? { request?.agreementContext }

    var allTicked: Bool {
        guard let obligations = context?.obligations, !obligations.isEmpty else { return false }
        return obligations.allSatisfy { confirmed.contains($0.key) }
    }

    func load() async {
        loading = true; error = nil
        do { request = try await AnimalsAPI.getAdoptionRequest(id: requestId) }
        catch { self.error = zjErrorMessage(error) }
        loading = false
    }

    func toggle(_ key: String) {
        if confirmed.contains(key) { confirmed.remove(key) } else { confirmed.insert(key) }
    }

    func sign(signaturePNG: Data) async {
        guard let obligations = context?.obligations else { return }
        busy = true; defer { busy = false }
        let payload = obligations.map {
            AgreementObligation(key: $0.key, label: $0.label, confirmed: confirmed.contains($0.key))
        }
        do {
            request = try await AnimalsAPI.signAdoptionRequest(
                id: requestId, signaturePNG: signaturePNG, obligations: payload)
            signed = true
        } catch { actionError = zjErrorMessage(error) }
    }
}

/// Adopter's signing surface — rules, obligations checklist, signature
/// pad, then a multi-path signed submit.
struct AgreementView: View {
    @StateObject private var model: AgreementViewModel
    var onSigned: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []

    init(requestId: Int, onSigned: @escaping () -> Void = {}) {
        _model = StateObject(wrappedValue: AgreementViewModel(requestId: requestId))
        self.onSigned = onSigned
    }

    var body: some View {
        Group {
            if let ar = model.request {
                if ar.status != .approved {
                    ContentUnavailableView(t("agreement.notApprovedYet", "Заявка ещё не одобрена владельцем"), systemImage: "info.circle")
                } else if let ctx = model.context {
                    content(ctx)
                } else {
                    ProgressView(t("common.loading", "Загрузка…"))
                }
            } else if model.loading {
                ScrollView { SkeletonList(count: 4, style: .card) }
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                Color.clear
            }
        }
        .navigationTitle(t("agreement.title", "Регламент платформы"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.request == nil { await model.load() } }
        .alert(t("agreement.signError", "Ошибка подписания"), isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
        .alert(t("agreement.signed", "Соглашение подписано 🎉"), isPresented: $model.signed) {
            Button(t("common.ok", "OK")) { onSigned(); dismiss() }
        } message: {
            Text(t("agreement.signedMessage", "Документ отправлен в чат с владельцем. Не забывайте присылать видео-отчёты раз в 3 дня."))
        }
    }

    @ViewBuilder
    private func content(_ ctx: AgreementContext) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    PetAsyncImage(url: ctx.animal.imageURL)
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading) {
                        Text(ctx.animal.title).font(.headline)
                        Text(t("agreement.transferredBy", "Передаёт @") + ctx.animal.owner.username)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("v\(ctx.rulesVersion)").font(.caption2.bold()).foregroundStyle(.pink)
                }

                card(title: t("agreement.rules", "Регламент"), systemImage: "book") {
                    Text(ctx.rulesTextRu.isEmpty ? defaultRules : ctx.rulesTextRu)
                        .font(.subheadline)
                }

                card(title: t("agreement.obligations", "Обязательства усыновителя"), systemImage: "checklist") {
                    ForEach(ctx.obligations) { ob in
                        Button { model.toggle(ob.key) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: model.confirmed.contains(ob.key)
                                      ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(model.confirmed.contains(ob.key) ? .pink : .secondary)
                                Text(ob.label).font(.subheadline).foregroundStyle(.primary)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                card(title: t("agreement.signature", "Подпись"), systemImage: "signature") {
                    SignaturePad(strokes: $strokes, current: $current)
                        .frame(height: 200)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.pink.opacity(0.3)))
                    Button(t("chatDetail.clear", "Очистить")) { strokes = []; current = [] }
                        .font(.caption.bold()).foregroundStyle(.pink)
                    Text(t("agreement.signHint", "Распишитесь пальцем — это будет сохранено в документе."))
                        .font(.caption).foregroundStyle(.secondary)
                }

                Button {
                    submitSignature()
                } label: {
                    HStack {
                        if model.busy { ProgressView().tint(.white) }
                        else { Label(t("agreement.signAndSend", "Подписать и отправить"), systemImage: "checkmark.seal") }
                    }
                    .font(.headline).frame(maxWidth: .infinity).padding()
                    .background(model.allTicked ? AnyShapeStyle(.tint)
                                : AnyShapeStyle(Color.gray.opacity(0.4)),
                                in: RoundedRectangle(cornerRadius: 16))
                    .foregroundStyle(.white)
                }
                .disabled(!model.allTicked || model.busy)

                Text(t("agreement.coolingOffPrefix", "После подписания у вас есть ") + "\(ctx.coolingOffHours)" + t("agreement.coolingOffSuffix", " ч, чтобы отозвать соглашение без штрафа."))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            .padding()
        }
        .zjScreen()
    }

    @MainActor
    private func submitSignature() {
        let allStrokes = current.isEmpty ? strokes : strokes + [current]
        guard allStrokes.contains(where: { $0.count > 1 }) else {
            model.actionError = t("agreement.signOnFieldAbove", "Распишитесь на белом поле выше.")
            return
        }
        guard let png = SignatureRenderer.renderPNG(strokes: allStrokes,
                                                     size: CGSize(width: 600, height: 200)) else {
            model.actionError = t("agreement.signCaptureFailed", "Не удалось получить подпись.")
            return
        }
        Task { await model.sign(signaturePNG: png) }
    }

    @ViewBuilder
    private func card<Content: View>(title: String, systemImage: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage).font(.subheadline.bold()).foregroundStyle(.pink)
            content()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.zjElevated, in: RoundedRectangle(cornerRadius: 18))
    }

    @MainActor
    private var defaultRules: String {
        t("agreement.defaultRules",
          "Платформа Zoojoy не несёт ответственности за дальнейшую судьбу питомца после передачи. Принимающая сторона обязуется обеспечивать уход, ветеринарное обслуживание и регулярные видео-отчёты.")
    }
}

// MARK: - Signature pad (native Canvas + drag gesture)

private struct SignaturePad: View {
    @Binding var strokes: [[CGPoint]]
    @Binding var current: [CGPoint]

    var body: some View {
        Canvas { ctx, _ in
            var path = Path()
            for stroke in strokes { addStroke(stroke, to: &path) }
            addStroke(current, to: &path)
            ctx.stroke(path, with: .color(.black),
                       style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { current.append($0.location) }
                .onEnded { _ in
                    if !current.isEmpty { strokes.append(current); current = [] }
                }
        )
    }

    private func addStroke(_ points: [CGPoint], to path: inout Path) {
        guard let first = points.first else { return }
        path.move(to: first)
        for p in points.dropFirst() { path.addLine(to: p) }
    }
}

/// Rasterises signature strokes to a PNG via Core Graphics.
private enum SignatureRenderer {
    static func renderPNG(strokes: [[CGPoint]], size: CGSize) -> Data? {
        // Compute the bounds of the drawing to scale it into `size`.
        let allPoints = strokes.flatMap { $0 }
        guard !allPoints.isEmpty else { return nil }
        let minX = allPoints.map(\.x).min() ?? 0
        let maxX = allPoints.map(\.x).max() ?? 1
        let minY = allPoints.map(\.y).min() ?? 0
        let maxY = allPoints.map(\.y).max() ?? 1
        let drawW = max(1, maxX - minX), drawH = max(1, maxY - minY)
        let scale = min(size.width / drawW, size.height / drawH) * 0.9
        let offsetX = (size.width - drawW * scale) / 2 - minX * scale
        let offsetY = (size.height - drawH * scale) / 2 - minY * scale

        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { rendererCtx in
            let cg = rendererCtx.cgContext
            UIColor.white.setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setStroke()
            cg.setLineWidth(2.4)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for stroke in strokes where stroke.count > 1 {
                cg.beginPath()
                let pts = stroke.map { CGPoint(x: $0.x * scale + offsetX, y: $0.y * scale + offsetY) }
                cg.move(to: pts[0])
                for p in pts.dropFirst() { cg.addLine(to: p) }
                cg.strokePath()
            }
        }
        return image.pngData()
    }
}
