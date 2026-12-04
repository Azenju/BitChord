import SwiftUI

/// "Égaliseur" (EqualizerScreen): on or off, the Dynamic pad or the seven
/// Manual faders with their presets, and the balance.
struct EqualizerView: View {
    @ObservedObject private var effects = AudioEffects.shared

    private var settings: EqSettings { effects.settings }
    private var enabled: Bool { settings.enabled }

    private func update(_ change: (inout EqSettings) -> Void) {
        var next = effects.settings
        change(&next)
        effects.settings = next
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { enabled }, set: { on in
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    update { $0.enabled = on }
                })) {
                    SettingsLabel(icon: "slider.vertical.3", title: "Égaliseur")
                }
            } footer: {
                Text("Moule le son dans BitChord avant qu'il n'atteigne le système.")
            }

            Group {
                Section {
                    Picker("Mode", selection: Binding(get: { settings.mode }, set: { mode in update { $0.mode = mode } })) {
                        Text("Dynamique").tag(EqSettings.Mode.dynamic)
                        Text("Manuel").tag(EqSettings.Mode.manual)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if settings.mode == .dynamic { dynamicSections } else { manualSections }
                Section {
                    BalanceControl(balance: settings.balance, enabled: enabled) { value in update { $0.balance = value } }
                } header: {
                    Text("Balance")
                } footer: {
                    Text("Déplace le son vers une oreille en réduisant le volume de l'autre.")
                }
                if !effects.tapActive {
                    Section {
                        SettingsLabel(icon: "exclamationmark.triangle", title: "Inactif pour le moment",
                                      subtitle: "Ce titre est diffusé en HLS, sans accès à ses échantillons")
                    } footer: {
                        Text("L'égaliseur travaille sur de l'audio décodé. Ce flux arrive en HLS, que le lecteur d'iOS ne laisse pas filtrer.")
                    }
                }
            }
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.38)
            .animation(.easeOut(duration: 0.22), value: enabled)
        }
        .navigationTitle("Égaliseur")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var dynamicSections: some View {
        Section {
            TonePad(x: settings.toneX, y: settings.toneY) { x, y in update { $0.toneX = x; $0.toneY = y } }
                .frame(height: 230)
                .padding(.vertical, 18)
            HStack(spacing: 6) {
                Image(systemName: "water.waves").accessibilityLabel("Inclinaison")
                Text(Self.signed(settings.toneX)).monospacedDigit().frame(minWidth: 28, alignment: .leading)
                Image(systemName: "chart.line.uptrend.xyaxis").accessibilityLabel("Contour").padding(.leading, 18)
                Text(Self.signed(settings.toneY)).monospacedDigit().frame(minWidth: 28, alignment: .leading)
            }
            .font(Typo.bodyMedium)
            .frame(maxWidth: .infinity)
            choiceRow("Large", selected: !settings.focused) { update { $0.focused = false } }
            choiceRow("Ciblé", selected: settings.focused) { update { $0.focused = true } }
        } header: {
            Text("Tonalité")
        } footer: {
            Text(settings.focused
                 ? "Faites glisser vers la gauche pour un son plus chaud et vers la droite pour un son plus brillant ; vers le bas creuse les médiums, vers le haut les met en avant. Le mode Ciblé agit sur des plages plus étroites, modifiant moins le reste du spectre autour."
                 : "Faites glisser vers la gauche pour un son plus chaud et vers la droite pour un son plus brillant ; vers le bas creuse les médiums, vers le haut les met en avant. Le mode Large agit sur de vastes étendues du spectre à la fois.")
        }
    }

    @ViewBuilder private var manualSections: some View {
        Section {
            NavigationLink {
                EqPresetList(selected: EqPreset.matching(settings.bands)) { preset in update { $0.bands = preset.bands } }
            } label: {
                SettingsLabel(icon: "waveform", title: "Préréglage", value: EqPreset.matching(settings.bands).label)
            }
        }
        Section {
            HStack(alignment: .top, spacing: 0) {
                ForEach(0..<EqLayout.manualCount, id: \.self) { index in
                    let value = index < settings.bands.count ? settings.bands[index] : 0
                    VStack(spacing: 6) {
                        Text(Self.gain(value))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(abs(value) < 0.05 ? Theme.onSurfaceVariant : Theme.primary)
                            .monospacedDigit()
                            .lineLimit(1)
                        BandFader(value: value) { updated in
                            update { settings in
                                while settings.bands.count < EqLayout.manualCount { settings.bands.append(0) }
                                settings.bands[index] = updated
                            }
                        }
                        .frame(width: 34, height: 150)
                        Text(EqLayout.label(EqLayout.manualBandsHz[index]))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.onSurfaceVariant)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 14)
            Button("Réinitialiser toutes les bandes", role: .destructive) {
                UISelectionFeedbackGenerator().selectionChanged()
                update { $0.bands = EqPreset.flat.bands }
            }
        } header: {
            Text("Bandes")
        } footer: {
            Text("Déplacer une bande abandonne le préréglage pour faire de la courbe votre propre réglage.")
        }
    }

    private func choiceRow(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            guard !selected else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            HStack {
                Text(label).foregroundStyle(Theme.onBackground)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Theme.primary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    static func signed(_ value: Int) -> String { value > 0 ? "+\(value)" : "\(value)" }

    static func gain(_ value: Float) -> String {
        if abs(value) < 0.05 { return "0" }
        let text = abs(value - value.rounded()) < 0.05 ? "\(Int(value.rounded()))" : String(format: "%.1f", value)
        return value > 0 ? "+" + text : text
    }
}

/// The preset list (EqualizerPresetsScreen).
private struct EqPresetList: View {
    let selected: EqPreset
    let choose: (EqPreset) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(EqPreset.allCases.filter { $0 != .custom }) { preset in
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                choose(preset)
                dismiss()
            } label: {
                HStack {
                    Text(preset.label).foregroundStyle(Theme.onBackground)
                    Spacer()
                    if preset == selected { Image(systemName: "checkmark").foregroundStyle(Theme.primary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("Préréglage")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The Dynamic tab's grid of dots and its puck (TonePad): eleven steps each way.
private struct TonePad: View {
    let x: Int
    let y: Int
    let onChange: (Int, Int) -> Void
    @Environment(\.isEnabled) private var isEnabled

    private static let puck: CGFloat = 19
    private static let dot: CGFloat = 2.5

    var body: some View {
        GeometryReader { geo in
            let steps = EqLayout.toneSteps
            let columns = CGFloat(steps * 2)
            let inset = Self.puck
            let width = max(geo.size.width - inset * 2, 1)
            let height = max(geo.size.height - inset * 2, 1)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for column in 0...(steps * 2) {
                        for row in 0...(steps * 2) {
                            let onAxis = column == steps || row == steps
                            let center = CGPoint(x: inset + width * CGFloat(column) / columns,
                                                 y: inset + height * CGFloat(row) / columns)
                            context.fill(Path(ellipseIn: CGRect(x: center.x - Self.dot, y: center.y - Self.dot,
                                                                width: Self.dot * 2, height: Self.dot * 2)),
                                         with: .color(Theme.onSurfaceVariant.opacity(onAxis ? 0.55 : 0.3)))
                        }
                    }
                }
                Circle()
                    .fill(Theme.background)
                    .shadow(color: .black.opacity(0.16), radius: 3, y: 2)
                    .frame(width: inset * 2, height: inset * 2)
                    .position(x: inset + width * CGFloat(x + steps) / columns,
                              y: inset + height * CGFloat(steps - y) / columns)
                    .animation(.spring(response: 0.25, dampingFraction: 0.75), value: x)
                    .animation(.spring(response: 0.25, dampingFraction: 0.75), value: y)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard isEnabled else { return }
                let fx = min(max((drag.location.x - inset) / width, 0), 1)
                let fy = min(max((drag.location.y - inset) / height, 0), 1)
                let newX = Int((fx * columns).rounded()) - steps
                let newY = steps - Int((fy * columns).rounded())
                if newX != x || newY != y {
                    UISelectionFeedbackGenerator().selectionChanged()
                    onChange(newX, newY)
                }
            })
        }
    }
}

/// One band's vertical fader, ±12 dB in half-decibel steps with a detent at 0.
private struct BandFader: View {
    let value: Float
    let onChange: (Float) -> Void
    @Environment(\.isEnabled) private var isEnabled

    private static let knob: CGFloat = 10
    private static let track: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            let range = EqLayout.manualRangeDb
            let inset = Self.knob
            let usable = max(geo.size.height - inset * 2, 1)
            let centreY = inset + usable / 2
            let knobY = inset + usable * CGFloat(1 - (value / range + 1) / 2)
            let centreX = geo.size.width / 2
            ZStack(alignment: .topLeading) {
                Capsule().fill(Theme.outline)
                    .frame(width: Self.track, height: usable)
                    .position(x: centreX, y: inset + usable / 2)
                if abs(value) > 0.05 {
                    Capsule().fill(Theme.primary)
                        .frame(width: Self.track, height: abs(centreY - knobY))
                        .position(x: centreX, y: (centreY + knobY) / 2)
                }
                Rectangle().fill(Theme.onSurfaceVariant)
                    .frame(width: Self.track * 2, height: 1)
                    .position(x: centreX, y: centreY)
                Circle().fill(Theme.background)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1.5)
                    .frame(width: inset * 2 + 3, height: inset * 2 + 3)
                    .position(x: centreX, y: knobY)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard isEnabled else { return }
                let fraction = Float(min(max((drag.location.y - inset) / usable, 0), 1))
                let raw = (1 - fraction * 2) * range
                let snapped = abs(raw) < 0.6 ? 0 : min(max((raw * 2).rounded() / 2, -range), range)
                if abs(snapped - value) > 0.001 {
                    UISelectionFeedbackGenerator().selectionChanged()
                    onChange(snapped)
                }
            })
        }
    }
}

/// L · 0.00 · R over a centred track (BalanceControl).
private struct BalanceControl: View {
    let balance: Float
    let enabled: Bool
    let onChange: (Float) -> Void

    private static let knob: CGFloat = 10

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("G").font(Typo.labelMedium).foregroundStyle(Theme.onSurfaceVariant)
                Spacer()
                Text(String(format: "%.2f", balance)).font(Typo.bodyMedium).monospacedDigit()
                Spacer()
                Text("D").font(Typo.labelMedium).foregroundStyle(Theme.onSurfaceVariant)
            }
            GeometryReader { geo in
                let inset = Self.knob
                let usable = max(geo.size.width - inset * 2, 1)
                let centreX = inset + usable / 2
                let knobX = inset + usable * CGFloat((balance + 1) / 2)
                ZStack {
                    Capsule().fill(Theme.outline)
                        .frame(width: usable, height: 5)
                        .position(x: centreX, y: geo.size.height / 2)
                    if abs(balance) > 0.005 {
                        Capsule().fill(Theme.primary)
                            .frame(width: abs(knobX - centreX), height: 5)
                            .position(x: (knobX + centreX) / 2, y: geo.size.height / 2)
                    }
                    Circle().fill(Theme.background)
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 1.5)
                        .frame(width: inset * 2 + 3, height: inset * 2 + 3)
                        .position(x: knobX, y: geo.size.height / 2)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    guard enabled else { return }
                    let fraction = Float(min(max((drag.location.x - inset) / usable, 0), 1))
                    var value = fraction * 2 - 1
                    if abs(value) < 0.04 { value = 0 }
                    value = (value * 100).rounded() / 100
                    if abs(value - balance) > 0.001 { onChange(value) }
                })
            }
            .frame(height: 30)
        }
        .padding(.vertical, 10)
    }
}
