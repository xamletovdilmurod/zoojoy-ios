import SwiftUI

/// Public-facing "Поддержать приют" sheet. Renders the shelter donation
/// QR PNG (fetched from the API) and lets the donor pre-fill an amount —
/// either a preset tier or a free-form value — which is encoded into the
/// QR payload. Mirrors the RN `DonationQRSheet` component.
struct ShelterDonationQRSheet: View {
    let shelterId: Int
    let name: String

    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""

    /// The debounced amount pushed into the QR url. Numeric only.
    private var amount: Int? {
        let digits = amountText.filter(\.isNumber)
        guard let v = Int(digits), v > 0 else { return nil }
        return v
    }

    private var qrURL: URL {
        SheltersAPI.donationQrURL(shelterId: shelterId, amount: amount)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    AsyncImage(url: qrURL) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        ProgressView()
                    }
                    .frame(width: 220, height: 220)
                    .background(Color(.systemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .id(amount ?? -1)

                    Text(t("shelters.donation.qrHint", "Покажите QR жертвователю — оплата пройдёт через Zoojoy."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(t("shelters.donation.amountLabel", "СУММА")).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            ForEach(DonationTier.presets) { tier in
                                Button {
                                    amountText = String(tier.amount)
                                } label: {
                                    Text(shelterFmt(tier.amount))
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .tint(amount == tier.amount ? .accentColor : .secondary)
                            }
                        }
                        TextField(t("shelters.donation.amountPlaceholder", "Сумма (необязательно)"), text: $amountText)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder)
                    }

                    if let shareURL = shareText {
                        ShareLink(item: shareURL) {
                            Label(t("publicProfile.share", "Поделиться"), systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle(t("shelters.donation.title", "Поддержать приют"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("common.close", "Закрыть")) { dismiss() }
                }
            }
        }
    }

    @MainActor private var shareText: String? {
        "\(name) — \(t("shelters.donation.shareSubject", "QR для пожертвований"))\n\(qrURL.absoluteString)"
    }
}
