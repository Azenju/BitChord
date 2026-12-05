import SwiftUI
import UIKit

// Sharing lyrics (LyricsShare.kt, LyricsShareCard.kt): lines picked off the
// lyrics panel, laid out on a card with the sleeve, drawn rather than
// screenshotted so the same verse always makes the same picture.

/// One picked passage, as the text that goes on the card (LyricsShareLine).
struct LyricsShareLine: Equatable {
    var text: String
    /// The translation drawn small underneath, when the panel was showing one.
    var sub: String?
    /// Stands for the lines skipped between two picked ones, drawn as an ellipsis.
    var isGap = false
}

/// Everything the card needs, gathered once by the panel (LyricsShareRequest).
struct LyricsShareRequest: Identifiable, Equatable {
    let id = UUID()
    var song: Song
    var lines: [LyricsShareLine]

    /// How much text one card may hold, in characters of the picked words (SHARE_CARD_CHAR_BUDGET).
    static let budget = 250

    static func fits(taken: Int, _ text: String) -> Bool { taken + text.count <= budget }

    /// The picked lines in order, a gap marker wherever lines were skipped between them.
    static func lines(_ lyrics: [LyricLine], picks: Set<Int>, translations: [Int: String]) -> [LyricsShareLine] {
        var out: [LyricsShareLine] = []
        var previous: Int?
        for index in picks.sorted() where lyrics.indices.contains(index) && !lyrics[index].isGap {
            if let previous, index > previous + 1,
               lyrics[(previous + 1)..<index].contains(where: { !$0.isGap }) {
                out.append(LyricsShareLine(text: "", sub: nil, isGap: true))
            }
            let line = lyrics[index]
            out.append(LyricsShareLine(text: line.text, sub: translations[line.id]))
            previous = index
        }
        return out
    }
}

/// The card's measurements (the ladder in LyricsShareCard.kt, at a third of its pixels).
enum LyricsCardPlan {
    static let width: CGFloat = 360
    static let maxHeight: CGFloat = 640
    static let margin: CGFloat = 24
    static let footerThumb: CGFloat = 53
    static let footerPad: CGFloat = 32
    static let gapBelow: CGFloat = 7
    static let cardLadder: [CGFloat] = [32, 29.3, 26.7, 24, 21.3, 18.7, 16.7, 14.7, 12.7, 10.7]
    static let storyLadder: [CGFloat] = [20, 18.7, 17.3, 16, 14.7, 13.3, 12, 10.7]
    static let storyPanel: CGFloat = 253
    static let storyPanelMax: CGFloat = 427
    static let storyPad: CGFloat = 17
    static let storyThumb: CGFloat = 43
    static let storyBandPad: CGFloat = 13
    static let lead: CGFloat = 41.0 / 34.0
    static let subLead: CGFloat = 25.0 / 20.0
    static let subRatio: CGFloat = 20.0 / 34.0
    static let rowGap: CGFloat = 0.35

    static func headTop(_ showLogo: Bool) -> CGFloat { showLogo ? 63 : footerPad }

    /// The largest rung whose rows fit `room`, or the smallest when none does.
    static func size(_ lines: [LyricsShareLine], ladder: [CGFloat], width: CGFloat, room: CGFloat) -> CGFloat {
        for size in ladder where height(lines, size: size, width: width) <= room { return size }
        return ladder.last ?? 12
    }

    static func height(_ lines: [LyricsShareLine], size: CGFloat, width: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: size, weight: .bold)
        let subFont = UIFont.systemFont(ofSize: max(size * subRatio, 8), weight: .semibold)
        var total: CGFloat = 0
        for (index, line) in lines.enumerated() {
            if index > 0 { total += size * rowGap }
            if line.isGap {
                total += size * lead
                continue
            }
            total += textHeight(line.text, font, width, lead: lead)
            if let sub = line.sub, !sub.isEmpty {
                total += size * 0.15 + textHeight(sub, subFont, width, lead: subLead)
            }
        }
        return total
    }

    private static func textHeight(_ text: String, _ font: UIFont, _ width: CGFloat, lead: CGFloat) -> CGFloat {
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font], context: nil
        )
        let rows = max(1, (rect.height / font.lineHeight).rounded())
        return rows * font.pointSize * lead
    }

    /// The card's size, and the type size its passage is set in.
    static func layout(_ lines: [LyricsShareLine], story: Bool, showLogo: Bool) -> (size: CGFloat, height: CGFloat) {
        if story {
            let content = storyPanel - storyPad * 2
            let band = storyBandPad * 2 + storyThumb
            let room = storyPanelMax - storyPad * 2 - band
            return (size(lines, ladder: storyLadder, width: content, room: room), maxHeight)
        }
        let content = width - margin * 2
        let top = headTop(showLogo)
        let room = maxHeight - footerThumb - footerPad - gapBelow - top
        let chosen = size(lines, ladder: cardLadder, width: content, room: room)
        // A little slack for SwiftUI's own line breaking.
        let body = height(lines, size: chosen, width: content) + chosen * 0.4
        return (chosen, top + body + gapBelow + footerThumb + footerPad)
    }
}

/// The picture itself: the verse, the sleeve and the mark (renderLyricsShareCard).
struct LyricsShareCard: View {
    let request: LyricsShareRequest
    let palette: MeshPalette
    let cover: UIImage?
    var story = false
    var showLogo = true

    var body: some View {
        let plan = LyricsCardPlan.layout(request.lines, story: story, showLogo: showLogo)
        ZStack {
            MeshGradientBackground(palette: palette, blurRadius: 40)
            if story {
                storyLayout(plan.size)
            } else {
                cardLayout(plan.size)
            }
        }
        .frame(width: LyricsCardPlan.width, height: plan.height)
        .clipped()
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func cardLayout(_ size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if showLogo {
                HStack(spacing: 7) {
                    Spacer(minLength: 0)
                    BitChordMark()
                        .fill(Color.white.opacity(0.9))
                        .frame(width: 14 * BitChordMark.aspect, height: 14)
                    Text(verbatim: "BitChord")
                        .font(.system(size: 15.3, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(.top, 30)
                .frame(height: 56, alignment: .bottom)
                Spacer().frame(height: 7)
            } else {
                Spacer().frame(height: LyricsCardPlan.footerPad)
            }
            passage(size)
            Spacer(minLength: LyricsCardPlan.gapBelow)
            HStack(spacing: 11) {
                sleeve(LyricsCardPlan.footerThumb, corner: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.song.title)
                        .font(.system(size: 16.7, weight: .bold))
                        .lineLimit(1)
                    Text(request.song.artist)
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            Spacer().frame(height: LyricsCardPlan.footerPad)
        }
        .padding(.horizontal, LyricsCardPlan.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The story: the song's colours across the whole frame, and the passage in
    /// a small frosted card in the middle with the song under the words.
    private func storyLayout(_ size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            passage(size)
                .padding(LyricsCardPlan.storyPad)
            HStack(spacing: 9) {
                sleeve(LyricsCardPlan.storyThumb, corner: 5)
                VStack(alignment: .leading, spacing: 1) {
                    Text(request.song.title)
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                    Text(request.song.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                    if showLogo {
                        HStack(spacing: 3) {
                            BitChordMark()
                                .fill(Color.white.opacity(0.6))
                                .frame(width: 7.3 * BitChordMark.aspect, height: 7.3)
                            Text(verbatim: "BitChord")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(LyricsCardPlan.storyBandPad)
            .background(Color.white.opacity(0.10))
        }
        .frame(width: LyricsCardPlan.storyPanel)
        .background(Color.white.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.7))
    }

    private func passage(_ size: CGFloat) -> some View {
        let font = UIFont.systemFont(ofSize: size, weight: .bold)
        let subSize = max(size * LyricsCardPlan.subRatio, 8)
        let subFont = UIFont.systemFont(ofSize: subSize, weight: .semibold)
        return VStack(alignment: .leading, spacing: size * LyricsCardPlan.rowGap) {
            ForEach(Array(request.lines.enumerated()), id: \.offset) { _, line in
                if line.isGap {
                    Text(verbatim: "…")
                        .font(.system(size: size, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: size * 0.15) {
                        Text(line.text)
                            .font(.system(size: size, weight: .bold))
                            .tracking(-0.7 * size / 34)
                            .lineSpacing(max(size * LyricsCardPlan.lead - font.lineHeight, 0))
                            .fixedSize(horizontal: false, vertical: true)
                        if let sub = line.sub, !sub.isEmpty {
                            Text(sub)
                                .font(.system(size: subSize, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.7))
                                .lineSpacing(max(subSize * LyricsCardPlan.subLead - subFont.lineHeight, 0))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func sleeve(_ side: CGFloat, corner: CGFloat) -> some View {
        Group {
            if let cover {
                Image(uiImage: cover).resizable().scaledToFill()
            } else {
                InitialTile(text: request.song.title)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// "Partager les paroles": the card as it will be sent, the two layouts and
/// the mark to choose between, and the share button.
struct LyricsShareSheet: View {
    let request: LyricsShareRequest
    @AppStorage("lyricsShare.story") private var story = false
    @AppStorage("lyricsShare.logo") private var showLogo = true
    @State private var palette = MeshPalette.fallback
    @State private var cover: UIImage?
    @State private var ready = false
    @State private var picture: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Partager les paroles")
                    .font(.system(size: 22, weight: .bold))
                Text("Les lignes que vous avez choisies, mises en page sur une carte avec la pochette.")
                    .font(Typo.bodyMedium)
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if let picture {
                    Image(uiImage: picture)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 10) {
                Button { story.toggle() } label: {
                    Label(story ? "Convertir en carte" : "Convertir en story",
                          systemImage: story ? "rectangle.portrait" : "rectangle.portrait.inset.filled")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            Toggle("Afficher le logo BitChord", isOn: $showLogo)
                .font(.system(size: 15, weight: .medium))
                .tint(Theme.accent)
            if let picture {
                let image = Image(uiImage: picture)
                ShareLink(item: image, preview: SharePreview(request.song.title, image: image)) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.up")
                        Text("Partager")
                    }
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(hex: 0x111114))
        .environment(\.colorScheme, .dark)
        .task {
            let url = request.song.thumbnailURL
            async let art = ArtPalette.image(for: url.map { largeArtwork($0) })
            async let colours = MeshPalette.load(url)
            cover = await art
            palette = await colours
            ready = true
            picture = render()
        }
        .onChange(of: story) { if ready { picture = render() } }
        .onChange(of: showLogo) { if ready { picture = render() } }
    }

    @MainActor private func render() -> UIImage? {
        let renderer = ImageRenderer(content: LyricsShareCard(request: request, palette: palette, cover: cover,
                                                              story: story, showLogo: showLogo))
        renderer.scale = 3
        return renderer.uiImage
    }
}

/// The pick mode's bar over the lyrics: how many lines, cancel, and share.
struct LyricsPickBar: View {
    let count: Int
    let onCancel: () -> Void
    let onShare: () -> Void

    var body: some View {
        let label: String = count > 0 ? "Partager (\(count))" : "Partager"
        return HStack(spacing: 10) {
            Button(action: onCancel) {
                Text("Annuler")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassCapsule(interactive: true)
            Spacer(minLength: 0)
            Button(action: onShare) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.up")
                    Text(label)
                }
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(count > 0 ? Color.black : Color.white.opacity(0.5))
                .padding(.horizontal, 18)
                .frame(height: 40)
                .background(count > 0 ? Color.white : Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(count == 0)
        }
        .foregroundStyle(.white)
    }
}
