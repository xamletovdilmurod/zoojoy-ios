import SwiftUI

@MainActor
final class VolunteerProfileViewModel: ObservableObject {
    @Published var profile: VolunteerProfile?
    @Published var loading = false
    @Published var saving = false
    @Published var error: String?
    @Published var actionError: String?

    // Editable mirror of server state; hydrated once on load.
    @Published var isActive = false
    @Published var city = ""
    @Published var bio = ""
    @Published var skills: [MissionKind] = []

    private let cacheKey = "volunteer.profile.me"
    /// A cache seed paints instantly but is provisional; the authoritative
    /// network payload rebinds the editable mirror even when the cache was
    /// stale (e.g. right after a save). Once the network truth lands we lock
    /// it so a later refresh can't clobber what the user is typing.
    private var boundFromNetwork = false

    private func hydrate(_ p: VolunteerProfile, authoritative: Bool) {
        profile = p
        guard !boundFromNetwork else { return }
        if authoritative { boundFromNetwork = true }
        isActive = p.isActive
        city = p.city
        bio = p.bio
        skills = p.skills
    }

    func load() async {
        loading = true
        error = nil
        if profile == nil, let cached: VolunteerProfile = ResponseCache.shared.object(for: cacheKey) {
            hydrate(cached, authoritative: false)
        }
        do {
            hydrate(try await VolunteerAPI.getMyVolunteerProfile(cacheKey: cacheKey), authoritative: true)
        } catch {
            if profile == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func toggle(_ k: MissionKind) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            if let idx = skills.firstIndex(of: k) { skills.remove(at: idx) } else { skills.append(k) }
        }
    }

    func save() async -> Bool {
        saving = true
        actionError = nil
        defer { saving = false }
        do {
            let p = try await VolunteerAPI.updateMyVolunteerProfile(
                isActive: isActive,
                city: city.trimmingCharacters(in: .whitespaces),
                bio: bio.trimmingCharacters(in: .whitespaces),
                skills: skills)
            profile = p
            return true
        } catch {
            actionError = zjErrorMessage(error)
            return false
        }
    }
}

/// "Я хочу помогать" — opt into the volunteer pool. Public entry point.
struct VolunteerProfileView: View {
    @StateObject private var model = VolunteerProfileViewModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let profile = model.profile {
                form(profile)
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                // ALWAYS render content (skeleton as the default) — an empty
                // conditional body suppresses `.task` on iOS 26, so `load()`
                // never fires and the screen stays blank/black.
                profileSkeleton
            }
        }
        .zjScreen()
        .navigationTitle(t("volunteer.ctaIWant", "Я хочу помогать"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.profile != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { if await model.save() { dismiss() } }
                    } label: {
                        if model.saving { ProgressView() }
                        else { Text(t("common.save", "Сохранить")).font(.system(size: 13, weight: .black)) }
                    }
                    .disabled(model.saving)
                }
            }
        }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: { Text(model.actionError ?? "") }
        .task { if model.profile == nil { await model.load() } }
    }

    /// Cold-load placeholder: tier card → toggle → skill chips → city +
    /// bio inputs, so the form swaps in without a pop.
    private var profileSkeleton: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SkeletonBar(width: nil, height: 92, cornerRadius: 22)
                SkeletonBar(width: nil, height: 74, cornerRadius: 16)
                SkeletonBar(width: 160, height: 12)
                FlowLayout(spacing: 8) {
                    ForEach([112, 132, 96, 120, 104, 88], id: \.self) { w in
                        SkeletonBar(width: CGFloat(w), height: 36, cornerRadius: 18)
                    }
                }
                SkeletonBar(width: 80, height: 12)
                SkeletonBar(width: nil, height: 46, cornerRadius: 14)
                SkeletonBar(width: 80, height: 12)
                SkeletonBar(width: nil, height: 90, cornerRadius: 14)
            }
            .padding(16)
            .shimmering()
        }
    }

    private func form(_ profile: VolunteerProfile) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                tierCard(profile)

                Toggle(isOn: $model.isActive) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("volunteer.profile.readyToggle", "Готов(а) помогать")).font(.system(size: 15, weight: .black))
                        Text(t("volunteer.profile.readyDesc", "Приюты смогут пригласить вас на миссии напрямую."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tint(volCoral)
                .padding(14)
                .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.primary.opacity(0.06), lineWidth: 1))

                VStack(alignment: .leading, spacing: 8) {
                    VolSectionLabel(text: t("volunteer.profile.skillsLabel", "Чем готов помогать"))
                    VolSkillChips(kinds: [.foster, .transport, .vetCare, .content, .marketing, .other],
                                  selected: model.skills) { model.toggle($0) }
                }

                VolField(title: t("create.cityLabel", "Город"), text: $model.city, placeholder: t("create.cityHint", "Ташкент"))
                VolField(title: t("volunteer.bioLabel", "О себе"), text: $model.bio, placeholder: t("volunteer.profile.bioHint", "Пара слов о вашем опыте…"), multiline: true)

                Text(t("volunteer.profile.visibleFooter", "Эта информация видна приютам, ищущим волонтёров."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
        }
    }

    private func tierCard(_ profile: VolunteerProfile) -> some View {
        HStack(spacing: 14) {
            Image(systemName: profile.tier.icon)
                .font(.system(size: 28)).foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(t("volunteer.levelLabel", "УРОВЕНЬ")).font(.system(size: 11, weight: .black)).kerning(1.4)
                    .foregroundStyle(.white.opacity(0.85))
                Text(profile.tier.label).font(.system(size: 22, weight: .black)).foregroundStyle(.white)
                Text("\(profile.missionsCompleted) " + pluralRu(profile.missionsCompleted, t("volunteer.profile.missionDoneOne", "миссия завершена"), t("volunteer.profile.missionDoneFew", "миссии завершено"), t("volunteer.profile.missionDoneMany", "миссий завершено")))
                    .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.92))
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(
            LinearGradient(colors: profile.tier.gradient, startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }
}

/// Wrapping chip layout for selectable mission kinds.
struct VolSkillChips: View {
    let kinds: [MissionKind]
    let selected: [MissionKind]
    let toggle: (MissionKind) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(kinds) { k in
                VolChip(label: k.label, systemImage: k.icon, tint: k.tint, active: selected.contains(k)) {
                    toggle(k)
                }
            }
        }
    }
}

/// Minimal flow layout (iOS 16+ `Layout`) for wrapping chips.
struct FlowLayout: Layout {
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
