import SwiftUI

// The lyrics panel, drawn the way the Android app draws it (PlayerLyrics.kt,
// after Apple Music): every word lights from left to right over its own
// syllables, rises a little as it is sung and settles once past; a note held
// long enough swells letter by letter with a glow; lines away from the sung
// one are dimmed, shrunk and blurred; breaks are counted out with three dots.

enum LyricStyle {
    static let size: CGFloat = 34
    static let font = Font.system(size: 34, weight: .bold)
    static let backingSize: CGFloat = 23
    static let backingFont = Font.system(size: 23, weight: .bold)
    static let translationFont = Font.system(size: 20, weight: .semibold)
    /// The not-yet-sung part of the line being sung.
    static let unsung = 0.45
    /// Lines other than the one being sung.
    static let inactive = 0.38
    /// How far a word rises at full lift, in points.
    static let rise: CGFloat = 3
    /// The soft edge of the sweep, in points.
    static let feather: CGFloat = 30
    static let glow = 0.62
    /// Blur per line of distance from the sung one.
    static let falloff: [CGFloat] = [0, 1, 1, 1.7, 2.4]

    static func blur(_ distance: Int) -> CGFloat {
        let step = min(abs(distance), falloff.count - 1)
        return falloff[step]
    }

    /// Settles every row together, as LYRIC_SETTLE_MS does.
    static let settle = Animation.spring(duration: 0.4, bounce: 0.1)
}

/// The panel's type at one size: the lead line's, with the backing vocal,
/// the translation and the gap under a row all kept in proportion to it.
struct LyricMetrics {
    var size: CGFloat = LyricStyle.size

    var scale: CGFloat { size / LyricStyle.size }
    var font: Font { .system(size: size, weight: .bold) }
    var backingSize: CGFloat { LyricStyle.backingSize * scale }
    var backingFont: Font { .system(size: backingSize, weight: .bold) }
    var translationFont: Font { .system(size: 20 * scale, weight: .semibold) }
    /// The room under each row.
    var rowGap: CGFloat { 30 * scale }
}

/// The lyrics alone, large, filling a landscape screen: no source, no
/// buttons, no picking. A tap on a line goes to it, as in portrait; a tap
/// anywhere else is handed back to whoever shows the stage.
struct LyricsStage {
    /// The lead line's point size.
    var size: CGFloat
    /// The height the lyrics scroll in.
    var height: CGFloat
    var onTap: () -> Void

    /// Big enough to read from across a room, held back on a tablet.
    static func size(forHeight height: CGFloat) -> CGFloat {
        min(max(height * 0.12, 38), 64)
    }
}

/// The half player under the portrait panel, which steps away while the
/// words are being read (lyricsControlsOpen): reading on hides it, scrolling
/// back up or a tap low in the panel brings it out again.
struct LyricsControls {
    var open: Bool
    var reveal: () -> Void
    var hide: () -> Void

    /// How far a finger travels one way before the controls answer (CONTROLS_SCROLL_SLOP).
    static let slop: CGFloat = 20
}

/// Which line is being sung: the last one whose stamp has passed.
enum LyricCursor {
    static func index(_ lines: [LyricLine], atMs position: Double) -> Int {
        var found = -1
        for (index, line) in lines.enumerated() {
            if Double(line.timeMs) <= position { found = index } else { break }
        }
        return found
    }

    /// Lines move on a little before their stamp, so the eye arrives in time.
    static let leadMs = 350.0
}

struct LyricsPanel: View {
    /// Set, the panel is the landscape stage (LyricsStage).
    var stage: LyricsStage? = nil
    var controls: LyricsControls? = nil
    @EnvironmentObject private var player: PlayerModel
    /// The playhead moves the sung line; the model itself no longer ticks.
    @ObservedObject private var progress = PlaybackProgress.shared
    @ObservedObject private var settings = LyricsSettings.shared
    /// While the listener scrolls, the panel stops following the song.
    @State private var browsingUntil = Date.distantPast
    @State private var choosingSource = false
    /// Choosing lines to put on a share card (LyricsPicker), by index.
    @State private var picking = false
    @State private var picks: Set<Int> = []
    @State private var sharing: LyricsShareRequest?
    /// The panel's height, to tell a tap low in it from one high up.
    @State private var height: CGFloat = 0
    /// The finger's last place and its travel one way, for the controls.
    @State private var dragY: CGFloat?
    @State private var travel: CGFloat = 0

    private static let space = "lyricsPanel"

    private var active: Int {
        LyricCursor.index(player.lyrics, atMs: player.lyricsMs + LyricCursor.leadMs)
    }

    var body: some View {
        switch player.lyricsState {
        case .loading, .idle:
            LyricsSkeleton()
        case .empty:
            VStack(spacing: 10) {
                Image(systemName: "quote.bubble").font(.system(size: 30))
                Text("Pas de paroles pour ce titre.")
            }
            .foregroundStyle(.white.opacity(0.6))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { if let controls, !controls.open { controls.reveal() } }
        case .loaded:
            lyricsList
        }
    }

    private var metrics: LyricMetrics { LyricMetrics(size: stage?.size ?? LyricStyle.size) }

    /// Where the sung line is held: high in the panel, a little lower on the stage.
    private var anchor: UnitPoint { UnitPoint(x: 0.5, y: stage == nil ? 0.22 : 0.36) }

    private var lyricsList: some View {
        let lines = player.lyrics
        let current = active
        let metrics = self.metrics
        let anchor = self.anchor
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        LyricRow(
                            line: line,
                            distance: index - current,
                            gapEndMs: index + 1 < lines.count ? lines[index + 1].timeMs : line.timeMs + 4_000,
                            translation: player.lyricSubLines[line.id],
                            blurInactive: settings.blurInactive,
                            metrics: metrics
                        )
                        .id(line.id)
                        .background {
                            if picking && picks.contains(index) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.white.opacity(0.12))
                                    .padding(.horizontal, -10)
                                    .padding(.top, -6)
                                    .padding(.bottom, 24)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .named(Self.space)) { location in
                            if picking {
                                toggle(index)
                            } else if let controls, !controls.open, location.y > height / 2 {
                                // Low in the panel, a tap is for the controls, not a seek.
                                controls.reveal()
                            } else {
                                browsingUntil = .distantPast
                                player.seekToLyric(line.time)
                            }
                        }
                        .onLongPressGesture(minimumDuration: 0.4) {
                            // The stage only shows the words.
                            guard stage == nil else { return }
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            if !picking {
                                picks = []
                                picking = true
                            }
                            if !picks.contains(index) { toggle(index) }
                        }
                    }
                }
                .padding(.top, stage.map { $0.height * 0.36 } ?? 140)
                .padding(.bottom, stage.map { $0.height * 0.64 } ?? 320)
            }
            .coordinateSpace(.named(Self.space))
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { height = geo.size.height }
                        .onChange(of: geo.size.height) { _, new in height = new }
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 8)
                .onChanged { drag in
                    browsingUntil = Date().addingTimeInterval(3)
                    steerControls(drag.translation.height)
                }
                .onEnded { _ in
                    dragY = nil
                    travel = 0
                })
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                .init(color: .black, location: 0.82), .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom))
            .onChange(of: current) { _, index in
                // Picking holds the panel still, so the reader can choose.
                guard !picking, Date() > browsingUntil, lines.indices.contains(index) else { return }
                withAnimation(.spring(duration: 0.55, bounce: 0.08)) {
                    proxy.scrollTo(lines[index].id, anchor: anchor)
                }
            }
            .onAppear {
                if lines.indices.contains(current) {
                    proxy.scrollTo(lines[current].id, anchor: anchor)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                // The footer leaves with the controls: the panel is for reading.
                if stage != nil || controls?.open == false {
                    EmptyView()
                } else if picking {
                    LyricsPickBar(count: picks.count, onCancel: { endPicking() }, onShare: { share() })
                        .padding(.bottom, 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    footer
                }
            }
            .animation(.easeInOut(duration: 0.2), value: picking)
            .onChange(of: player.current?.videoId) { endPicking() }
            .sheet(item: $sharing) { request in LyricsShareSheet(request: request) }
        }
    }

    /// Reading on (the finger travelling up) puts the controls away; going
    /// back brings them out. The travel starts over when the finger turns.
    private func steerControls(_ y: CGFloat) {
        guard let controls, !picking else { return }
        let delta = y - (dragY ?? y)
        dragY = y
        guard delta != 0 else { return }
        if travel != 0 && (travel > 0) != (delta > 0) { travel = 0 }
        travel += delta
        if travel <= -LyricsControls.slop {
            travel = 0
            if controls.open { controls.hide() }
        } else if travel >= LyricsControls.slop {
            travel = 0
            if !controls.open { controls.reveal() }
        }
    }

    /// Adds or drops a line, within what one card holds.
    private func toggle(_ index: Int) {
        let lines = player.lyrics
        guard lines.indices.contains(index), !lines[index].isGap else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        if picks.contains(index) {
            picks.remove(index)
            return
        }
        let taken = picks.reduce(0) { $0 + (lines.indices.contains($1) ? lines[$1].text.count : 0) }
        guard LyricsShareRequest.fits(taken: taken, lines[index].text) else {
            Navigator.shared.show("La carte est pleine")
            return
        }
        picks.insert(index)
    }

    private func endPicking() {
        picking = false
        picks = []
    }

    private func share() {
        guard let song = player.current, !picks.isEmpty else { return }
        let lines = LyricsShareRequest.lines(player.lyrics, picks: picks, translations: player.lyricSubLines)
        guard !lines.isEmpty else { return }
        sharing = LyricsShareRequest(song: song, lines: lines)
        endPicking()
    }

    /// Where the lyrics came from, and the translate switch.
    private var footer: some View {
        HStack(spacing: 10) {
            // The source is a choice, not a fact: the line that opens the chooser.
            if let source = player.lyricsSource {
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    choosingSource = true
                } label: {
                    Text(source.label)
                        .font(.system(size: 12, weight: .semibold))
                        .underline()
                        .foregroundStyle(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Choisir la source des paroles")
                .sheet(isPresented: $choosingSource) {
                    LyricsProviderSheet().environmentObject(player)
                }
            }
            Spacer()
            if player.translating || player.romanizing {
                ProgressView().tint(.white).scaleEffect(0.8)
            }
            // The lines as they sound, in Latin letters (RomanizationToggleButton).
            GlassCircleButton(systemImage: "globe", size: 38, glyph: 16,
                              active: player.showingRomanization) {
                UISelectionFeedbackGenerator().selectionChanged()
                player.toggleRomanization()
            }
            .accessibilityLabel(player.showingRomanization ? "Afficher les paroles originales" : "Romaniser les paroles")
            GlassCircleButton(systemImage: "square.and.arrow.up", size: 38, glyph: 16) {
                picks = []
                picking = true
            }
            .accessibilityLabel("Partager les paroles")
            GlassCircleButton(systemImage: "character.bubble", size: 38, glyph: 16,
                              active: settings.autoTranslate && !player.showingRomanization) {
                if player.showingRomanization {
                    // From the romanization straight to the translation.
                    settings.autoTranslate = true
                    player.showTranslation()
                } else {
                    settings.autoTranslate.toggle()
                    if settings.autoTranslate { player.translateLyrics() } else { player.clearTranslation() }
                }
            }
            .accessibilityLabel(settings.autoTranslate && !player.showingRomanization ? "Masquer la traduction" : "Traduire les paroles")
        }
        .padding(.bottom, 6)
    }
}

/// One line of the panel: the lead, its backing vocal, its translation.
private struct LyricRow: View {
    let line: LyricLine
    /// Lines away from the sung one; 0 is the sung one.
    let distance: Int
    let gapEndMs: Int
    let translation: String?
    let blurInactive: Bool
    var metrics = LyricMetrics()
    @EnvironmentObject private var player: PlayerModel

    private var isActive: Bool { distance == 0 }
    private var trailing: Bool { line.alignment == .end }
    private var alignment: Alignment { trailing ? .trailing : .leading }

    var body: some View {
        Group {
            if line.isGap {
                gap
            } else {
                content
                    .padding(.bottom, metrics.rowGap)
                    .padding(trailing ? .leading : .trailing, 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .scaleEffect(isActive ? 1 : 0.98, anchor: trailing ? .trailing : .leading)
        .blur(radius: blurInactive && !isActive ? LyricStyle.blur(distance) : 0)
        .animation(LyricStyle.settle, value: isActive)
        .animation(LyricStyle.settle, value: distance)
    }

    @ViewBuilder private var gap: some View {
        if isActive {
            GapDots(startMs: line.timeMs, endMs: gapEndMs, dot: 13 * metrics.scale)
                .frame(height: 40 * metrics.scale)
                .padding(.bottom, metrics.rowGap)
                .transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity))
        } else {
            Color.clear.frame(height: 0)
        }
    }

    private var content: some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 8) {
            if isActive {
                TimelineView(.animation(minimumInterval: nil, paused: !player.isPlaying)) { _ in
                    let now = player.liveLyricsMs
                    VStack(alignment: trailing ? .trailing : .leading, spacing: 6) {
                        SungLine(line: line, positionMs: now, font: metrics.font, size: metrics.size,
                                 trailing: trailing)
                        if let backing = line.backing {
                            SungLine(line: backing, positionMs: now, font: metrics.backingFont,
                                     size: metrics.backingSize, trailing: trailing)
                                .opacity(0.72)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
            } else {
                Text(line.text)
                    .font(metrics.font)
                    .tracking(-0.5)
                    .multilineTextAlignment(trailing ? .trailing : .leading)
                    .foregroundStyle(.white.opacity(LyricStyle.inactive))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let translation {
                Text(translation)
                    .font(metrics.translationFont)
                    .multilineTextAlignment(trailing ? .trailing : .leading)
                    .foregroundStyle(.white.opacity(isActive ? 0.85 : 0.4))
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }
}

/// The line being sung, drawn at `positionMs`.
struct SungLine: View {
    let line: LyricLine
    let positionMs: Double
    let font: Font
    let size: CGFloat
    var trailing = false

    var body: some View {
        if line.words.isEmpty {
            // Line-synced: the whole line lights at its stamp.
            Text(line.text)
                .font(font)
                .tracking(-0.5)
                .multilineTextAlignment(trailing ? .trailing : .leading)
                .foregroundStyle(.white.opacity(positionMs >= Double(line.timeMs) ? 1 : LyricStyle.unsung))
                .fixedSize(horizontal: false, vertical: true)
        } else {
            WordFlow(spacing: size * 0.27, lineSpacing: size * 0.12, trailing: trailing) {
                ForEach(Array(line.words.enumerated()), id: \.offset) { index, word in
                    SungWord(word: word, positionMs: positionMs, lift: line.wordLift(index, at: positionMs),
                             font: font, size: size)
                }
            }
        }
    }
}

/// One word: unsung underneath, lit on top up to where the singing is.
private struct SungWord: View {
    let word: LyricWord
    let positionMs: Double
    let lift: Double
    let font: Font
    let size: CGFloat

    var body: some View {
        let sung = word.charsSung(at: positionMs)
        if word.canGrow && positionMs >= Double(word.startMs) {
            GrowingLetters(word: word, positionMs: positionMs, sung: sung, font: font, size: size)
        } else {
            let progress = word.length > 0 ? sung / Double(word.length) : 1
            Text(word.text)
                .font(font)
                .tracking(-0.5)
                .foregroundStyle(.white.opacity(LyricStyle.unsung))
                .overlay {
                    Text(word.text)
                        .font(font)
                        .tracking(-0.5)
                        .foregroundStyle(.white)
                        .mask(SweepMask(progress: progress))
                }
                .fixedSize()
                .offset(y: -lift * LyricStyle.rise * size / LyricStyle.size)
        }
    }
}

/// A held note: each letter swells, leans out, lifts and glows in turn.
private struct GrowingLetters: View {
    let word: LyricWord
    let positionMs: Double
    let sung: Double
    let font: Font
    let size: CGFloat

    var body: some View {
        let growing = GrowingWord(word)
        let falling = min(max(1 - (positionMs - Double(growing.restsAtMs)) / LyricMotion.riseMs, 0), 1)
        let settle = LyricMotion.smooth(falling) * LyricMotion.liftHeight(word)
        HStack(spacing: 0) {
            ForEach(Array(word.text.enumerated()), id: \.offset) { index, letter in
                let growth = growing.sample(index, at: positionMs)
                let lit = min(max(sung - Double(index), 0), 1)
                Text(String(letter))
                    .font(font)
                    .foregroundStyle(.white.opacity(LyricStyle.unsung + (1 - LyricStyle.unsung) * lit))
                    .shadow(color: .white.opacity(growth.bloom * LyricStyle.glow), radius: 6)
                    .scaleEffect(growth.scale)
                    .offset(x: growth.shift * size,
                            y: -growth.rise * settle * LyricStyle.rise * size / LyricStyle.size)
            }
        }
        .fixedSize()
    }
}

/// Lit up to `progress` (0...1) across the view, with a soft edge.
struct SweepMask: View {
    let progress: Double

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let feather = min(Double(LyricStyle.feather / width), 0.6)
            let edge = progress * (1 + feather)
            let solid = min(max(edge - feather, 0), 1)
            let clear = min(max(edge, solid), 1)
            LinearGradient(stops: [
                .init(color: .white, location: 0),
                .init(color: .white, location: solid),
                .init(color: .clear, location: clear),
                .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
        }
    }
}

/// Words laid out like text: left to right, wrapping, right-aligned for the
/// second voice of a duet.
struct WordFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat
    var trailing = false

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[(Int, CGSize)]] {
        var rows: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append((index, size))
            x += size.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let laid = rows(width, subviews)
        let height = laid.reduce(0) { $0 + ($1.map { $0.1.height }.max() ?? 0) } + lineSpacing * CGFloat(max(laid.count - 1, 0))
        let widest = laid.map { row in row.reduce(0) { $0 + $1.1.width } + spacing * CGFloat(max(row.count - 1, 0)) }.max() ?? 0
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            let rowWidth = row.reduce(0) { $0 + $1.1.width } + spacing * CGFloat(max(row.count - 1, 0))
            let rowHeight = row.map { $0.1.height }.max() ?? 0
            var x = trailing ? bounds.maxX - rowWidth : bounds.minX
            for (index, size) in row {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += rowHeight + lineSpacing
        }
    }
}

/// A break counted out: three dots filling over the silence, breathing.
private struct GapDots: View {
    let startMs: Int
    let endMs: Int
    var dot: CGFloat = 13
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !player.isPlaying)) { _ in
            let now = player.liveLyricsMs
            let span = Double(max(endMs - startMs, 1))
            let progress = min(max((now - Double(startMs)) / span, 0), 1)
            let breathe = 1 + 0.06 * sin(now / 450)
            // Folds away over the last half second, as the next line arrives.
            let closing = min(max((Double(endMs) - now) / 500, 0), 1)
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    let fill = min(max(progress * 3 - Double(index), 0), 1)
                    Circle()
                        .fill(.white.opacity(0.25 + 0.75 * fill))
                        .frame(width: dot, height: dot)
                }
            }
            .scaleEffect((0.76 + 0.24 * closing) * breathe, anchor: .leading)
            .opacity(0.4 + 0.6 * closing)
        }
    }
}

/// Grey bars while the sources are asked.
private struct LyricsSkeleton: View {
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 35) {
            ForEach(0..<3, id: \.self) { block in
                VStack(alignment: .leading, spacing: 15) {
                    ForEach(0..<2, id: \.self) { line in
                        Capsule()
                            .fill(.white.opacity(pulse ? 0.16 : 0.08))
                            .frame(width: [260, 190, 230, 150, 240, 200][block * 2 + line], height: 26)
                    }
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 140)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

/// The sung line under the title in the player, lit as it is sung.
struct LyricStrip: View {
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !player.isPlaying)) { _ in
            let now = player.liveLyricsMs
            let index = LyricCursor.index(player.lyrics, atMs: now + 150)
            let line = player.lyrics.indices.contains(index) ? player.lyrics[index] : nil
            let text = line?.text ?? ""
            let progress = line.map { text.isEmpty ? 1 : $0.revealedChars(at: now) / Double(text.count) } ?? 0
            Text(text.isEmpty ? "♪" : text)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(.white.opacity(0.5))
                .overlay(alignment: .leading) {
                    Text(text.isEmpty ? "♪" : text)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .mask(SweepMask(progress: line?.isWordSynced == true ? progress : 1))
                }
                .id(line?.id ?? -1)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: line?.id)
        }
    }
}

/// Settings › Paroles: sources (on/off and order), display, translation.
struct LyricsSettingsView: View {
    @ObservedObject private var settings = LyricsSettings.shared
    /// The sources as they were on opening; the lyrics are asked again on
    /// leaving only if they changed.
    @State private var opened = ""

    private var snapshot: String {
        settings.order.map(\.rawValue).joined(separator: ",") + "|"
            + settings.enabled.map(\.rawValue).sorted().joined(separator: ",") + "|\(settings.preferWordSync)"
    }

    var body: some View {
        List {
            Section {
                ForEach(settings.order) { source in
                    HStack(spacing: 12) {
                        Image(systemName: settings.enabled.contains(source) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(settings.enabled.contains(source) ? Theme.accent : .secondary)
                            .font(.system(size: 20))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(source.label)
                                if source.wordSynced {
                                    Text("MOT À MOT")
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 5).padding(.vertical, 2)
                                        .background(Theme.accent.opacity(0.18), in: Capsule())
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                            Text(source.detail).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { settings.toggle(source) }
                }
                .onMove { settings.order.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                Text("Sources")
            } footer: {
                Text("Toutes sont interrogées en même temps ; la réponse est prise dans cet ordre. Maintiens et glisse pour réordonner.")
            }

            Section {
                Toggle("Préférer le mot à mot", isOn: $settings.preferWordSync)
                Toggle("Flouter les autres lignes", isOn: $settings.blurInactive)
                Toggle("Ligne en cours sous le titre", isOn: $settings.showPreview)
            } header: {
                Text("Affichage")
            } footer: {
                Text("« Préférer le mot à mot » continue de chercher une version synchronisée au mot quand la première réponse n'est qu'à la ligne.")
            }

            Section("Traduction") {
                Toggle("Traduire les paroles", isOn: $settings.autoTranslate)
                Picker("Langue", selection: $settings.translationLanguage) {
                    ForEach(LyricsSettings.languages, id: \.code) { language in
                        Text(language.name).tag(language.code)
                    }
                }
            }
        }
        .navigationTitle("Paroles")
        .onAppear { opened = snapshot }
        .onDisappear {
            if snapshot != opened { NotificationCenter.default.post(name: LyricsSettings.sourcesChanged, object: nil) }
        }
    }
}
