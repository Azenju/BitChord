import SwiftUI

/// "Décalage des paroles" (LyricsOffsetSheet): shifts every synced line
/// against the playhead, a tenth of a second at a time.
struct LyricsOffsetSheet: View {
    @ObservedObject private var settings = LyricsSettings.shared

    private var range: ClosedRange<Int> { LyricsSettings.offsetRange }
    private var step: Int { LyricsSettings.offsetStep }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Décalage des paroles")
                .font(.system(size: 19, weight: .bold))
                .padding(.leading, 4)
            Text("Une valeur positive affiche les paroles plus tard")
                .font(Typo.bodyMedium)
                .foregroundStyle(.white.opacity(0.55))
                .padding(.leading, 4)
                .padding(.top, 3)
                .padding(.bottom, 14)
            VStack(spacing: 8) {
                Text(Self.format(settings.offsetMs))
                    .font(.system(size: 28, weight: .semibold))
                    .monospacedDigit()
                HStack(spacing: 8) {
                    stepButton("−", label: "Diminuer le décalage", enabled: settings.offsetMs > range.lowerBound) {
                        set(settings.offsetMs - step)
                    }
                    Slider(value: Binding(get: { Double(settings.offsetMs) }, set: { set(Int($0.rounded())) }),
                           in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step))
                        .tint(.white)
                    stepButton("+", label: "Augmenter le décalage", enabled: settings.offsetMs < range.upperBound) {
                        set(settings.offsetMs + step)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                set(0)
            } label: {
                Text("Réinitialiser")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(settings.offsetMs == 0 ? 0.35 : 0.8))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(settings.offsetMs == 0)
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: 640)
        .presentationDetents([.height(280)])
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
        .environment(\.colorScheme, .dark)
    }

    private func set(_ ms: Int) {
        let snapped = Int((Double(ms) / Double(step)).rounded()) * step
        settings.offsetMs = LyricsSettings.clampedOffset(snapped)
    }

    private func stepButton(_ glyph: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            Text(glyph)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white.opacity(enabled ? 0.85 : 0.25))
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    static func format(_ ms: Int) -> String {
        String(format: "%+.1f s", locale: Locale.current, Double(ms) / 1000)
    }
}

/// "Choisir la source des paroles" (LyricsProviderSheet): every source, with
/// what it answered for this track. One that already answered switches at
/// once; the others are asked when chosen.
struct LyricsProviderSheet: View {
    @EnvironmentObject private var player: PlayerModel
    @ObservedObject private var settings = LyricsSettings.shared
    @Environment(\.dismiss) private var dismiss
    @State private var requested: LyricsSource?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choisir la source des paroles")
                .font(.system(size: 19, weight: .bold))
                .padding(.leading, 4)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(settings.order) { source in
                        row(source)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .frame(maxWidth: 640)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
        .environment(\.colorScheme, .dark)
        .onChange(of: player.lyricsSource) { _, now in
            if let requested, now == requested { dismiss() }
        }
    }

    private func row(_ source: LyricsSource) -> some View {
        let state = player.lyricsProviders[source] ?? .notFetched
        let current = source == player.lyricsSource
        let enabled = !current && state != .notFound
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            let wasFound = state == .found
            requested = source
            player.chooseLyricsSource(source)
            if wasFound { dismiss() }
        } label: {
            HStack(spacing: 13) {
                ZStack {
                    Circle().fill(Color.white.opacity(current ? 0.16 : 0.08))
                    icon(state, current: current)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.label)
                        .font(.system(size: 16, weight: current ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(current ? 1 : 0.85))
                        .lineLimit(1)
                    Text(status(state, current: current))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(current ? 0.7 : 0.5))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.white.opacity(current ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    @ViewBuilder private func icon(_ state: PlayerModel.LyricsProviderState, current: Bool) -> some View {
        if state == .fetching {
            ProgressView().tint(.white.opacity(0.8))
        } else if current || state == .found {
            Image(systemName: "checkmark")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white.opacity(current ? 1 : 0.75))
        } else if state == .notFound {
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
        } else {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private func status(_ state: PlayerModel.LyricsProviderState, current: Bool) -> String {
        if current { return "Source actuelle" }
        switch state {
        case .found: return "Paroles trouvées · Touche pour les utiliser"
        case .notFound: return "Paroles introuvables"
        case .fetching: return "Récupération des paroles…"
        case .notFetched: return "Touche pour récupérer"
        }
    }
}
