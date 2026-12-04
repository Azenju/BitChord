import SwiftUI

/// A single line that crawls in place only when it is too long for its box
/// (MarqueeText in PlayerControls.kt): drawn twice with 48pt between the
/// copies and moved left by one copy plus the gap at 26pt a second, so the
/// trailing copy lands where the line began; then it rests five seconds.
/// It fades out at its end whenever it overflows, and at its start while it moves.
struct MarqueeText: View {
    let text: String
    let font: Font
    var tracking: CGFloat = 0
    let color: Color
    /// Off, the line holds still at its start and only fades at its end.
    var enabled = true
    /// Held back before the first pass: the artist waits for a crawling title.
    var startDelay: Double = 0
    /// Whether this line crawls at all, for a sibling to stagger behind it.
    var onOverflowChange: ((Bool) -> Void)? = nil
    /// The line cut into credits, each name opening its own artist
    /// (ArtistCreditsMarquee); nil draws it as one piece.
    var segments: [CreditSegment]? = nil
    var onCredit: ((ArtistRef) -> Void)? = nil

    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var start = Date()

    static let speed: CGFloat = 26
    static let gap: CGFloat = 48
    static let rest: Double = 5
    static let fade: CGFloat = 36
    /// The artist's head start, ceded to a title that crawls too.
    static let artistStagger: Double = 3

    private var overflowing: Bool { boxWidth > 0 && textWidth > boxWidth + 0.5 }
    private var crawls: Bool { enabled && overflowing }

    /// How far the line has moved `elapsed` seconds into its cycle.
    static func moved(after elapsed: Double, travel: CGFloat, delay: Double) -> CGFloat {
        let running = elapsed - delay
        guard running > 0, travel > 0 else { return 0 }
        let crawl = max(Double(travel / speed), 0.4)
        let phase = running.truncatingRemainder(dividingBy: crawl + rest)
        return phase < crawl ? travel * CGFloat(phase / crawl) : 0
    }

    var body: some View {
        let travel = textWidth + Self.gap
        label
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                TimelineView(.animation(paused: !crawls)) { context in
                    let moved = crawls ? Self.moved(after: context.date.timeIntervalSince(start), travel: travel, delay: startDelay) : 0
                    HStack(spacing: Self.gap) {
                        label
                        if crawls { label }
                    }
                    .fixedSize()
                    .offset(x: -moved)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .mask { mask(moved: moved, travel: travel) }
                }
            }
            .clipped()
            .background {
                label.fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
            .onChange(of: crawls, initial: true) { _, now in
                start = Date()
                onOverflowChange?(now)
            }
            .onChange(of: text) { start = Date() }
            .accessibilityElement()
            .accessibilityLabel(text)
    }

    @ViewBuilder private var label: some View {
        if let segments, segments.contains(where: { $0.credit?.browseId != nil }) {
            HStack(spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    if let credit = segment.credit, credit.browseId != nil {
                        piece(segment.text)
                            .contentShape(Rectangle())
                            .onTapGesture { onCredit?(credit) }
                            .accessibilityAddTraits(.isLink)
                    } else {
                        piece(segment.text)
                    }
                }
            }
        } else {
            Text(text)
                .font(font)
                .tracking(tracking)
                .foregroundStyle(color)
                .lineLimit(1)
        }
    }

    /// One stretch, its spaces kept unbreakable so none is lost at a seam.
    private func piece(_ text: String) -> some View {
        Text(verbatim: text.replacingOccurrences(of: " ", with: "\u{00A0}"))
            .font(font)
            .tracking(tracking)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder private func mask(moved: CGFloat, travel: CGFloat) -> some View {
        if overflowing && boxWidth > Self.fade * 2 {
            let edge = Self.fade / boxWidth
            let lead = moved > 0 ? min(1, min(moved, travel - moved) / Self.fade) : 0
            LinearGradient(stops: [
                .init(color: .black.opacity(1 - lead), location: 0),
                .init(color: .black, location: edge),
                .init(color: .black, location: 1 - edge),
                .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
        } else {
            Color.black
        }
    }
}

/// The "E" before an explicit title, in the line's secondary colour.
struct ExplicitBadge: View {
    var color: Color = Theme.onSurfaceVariant
    var size: CGFloat = 15

    var body: some View {
        Text("E")
            .font(.system(size: size * 0.66, weight: .bold))
            .foregroundStyle(.black.opacity(0.8))
            .frame(width: size, height: size)
            .background(color, in: RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
            .accessibilityLabel("Explicite")
    }
}

extension View {
    /// A credit that links somewhere when it knows where (opensPage): the page
    /// opens over the tab in front and the player steps aside.
    @ViewBuilder func opensPage(_ route: BrowseRoute?) -> some View {
        if let route {
            contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onTapGesture { Navigator.shared.open(route) }
                .accessibilityAddTraits(.isLink)
        } else {
            self
        }
    }
}
