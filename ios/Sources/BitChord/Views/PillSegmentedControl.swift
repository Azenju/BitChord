import SwiftUI
import UIKit

/// Apple's segmented control as PillSegmentedControl.kt draws it: a squircle
/// track in the tertiary fill and a pill that slides to the selected segment.
///
/// Segments share the track evenly while every label fits its share, take
/// what their labels need and split the rest while they fit together, and
/// past that keep their own widths and scroll, faded at whichever edge has
/// more beyond it. The selection is kept in view.
struct PillSegmentedControl: View {
    let options: [String]
    let selectedIndex: Int?
    var disabled: Set<Int> = []
    let onSelect: (Int) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var placed = false

    private static let trackPadding: CGFloat = 4
    private static let labelPadding: CGFloat = 18
    private static let labelVerticalPadding: CGFloat = 9
    private static let edgeFade: CGFloat = 28
    private static let font = UIFont.systemFont(ofSize: 12, weight: .medium)

    private var light: Bool { scheme == .light }
    private var trackColor: Color { Color(hex: 0x767680).opacity(light ? 0.12 : 0.24) }
    private var pillColor: Color { light ? .white : Color(hex: 0x636366) }
    private var labelColor: Color { light ? .black : .white }
    private var height: CGFloat {
        ceil(Self.font.lineHeight) + Self.labelVerticalPadding * 2 + Self.trackPadding * 2
    }

    private struct Layout {
        var widths: [CGFloat]
        var starts: [CGFloat]
        var content: CGFloat
        var scrolls: Bool
    }

    private func layout(_ viewport: CGFloat) -> Layout {
        let inset = Self.trackPadding
        let room = viewport - inset * 2
        let natural = options.map {
            ceil(($0 as NSString).size(withAttributes: [.font: Self.font]).width) + Self.labelPadding * 2
        }
        let needed = natural.reduce(0, +)
        let scrolls = needed > room
        let count = CGFloat(max(options.count, 1))
        let widths: [CGFloat]
        if scrolls {
            widths = natural
        } else if (natural.max() ?? 0) * count <= room {
            widths = Array(repeating: room / count, count: options.count)
        } else {
            widths = natural.map { $0 + (room - needed) / count }
        }
        var starts: [CGFloat] = []
        var x = inset
        for width in widths { starts.append(x); x += width }
        return Layout(widths: widths, starts: starts, content: scrolls ? needed + inset * 2 : viewport, scrolls: scrolls)
    }

    var body: some View {
        if options.isEmpty { EmptyView() } else {
            GeometryReader { proxy in
                let metrics = layout(proxy.size.width)
                Group {
                    if metrics.scrolls {
                        ScrollViewReader { reader in
                            ScrollView(.horizontal, showsIndicators: false) {
                                segments(metrics)
                                    .background(GeometryReader { inner in
                                        Color.clear.preference(
                                            key: SegmentOffsetKey.self,
                                            value: -inner.frame(in: .named("segments")).minX
                                        )
                                    })
                            }
                            .coordinateSpace(name: "segments")
                            .onPreferenceChange(SegmentOffsetKey.self) { offset = $0 }
                            .mask(edgeMask(viewport: proxy.size.width, content: metrics.content))
                            .onAppear { center(reader, animated: false) }
                            .onChange(of: selectedIndex) { center(reader, animated: !reduceMotion) }
                        }
                    } else {
                        segments(metrics)
                    }
                }
                .background(trackColor, in: Capsule(style: .continuous))
                .clipShape(Capsule(style: .continuous))
            }
            .frame(height: height)
        }
    }

    private func segments(_ metrics: Layout) -> some View {
        let inner = height - Self.trackPadding * 2
        return ZStack(alignment: .leading) {
            if let selected = selectedIndex, options.indices.contains(selected) {
                Capsule(style: .continuous)
                    .fill(pillColor)
                    .frame(width: metrics.widths[selected], height: inner)
                    .offset(x: metrics.starts[selected])
                    .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.8), value: selected)
            }
            HStack(spacing: 0) {
                ForEach(options.indices, id: \.self) { index in
                    Text(options[index])
                        .font(Typo.labelMedium)
                        .foregroundStyle(labelColor.opacity(disabled.contains(index) ? 0.3 : 1))
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: metrics.widths[index], height: inner)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard !disabled.contains(index), index != selectedIndex else { return }
                            UISelectionFeedbackGenerator().selectionChanged()
                            onSelect(index)
                        }
                        .id(index)
                }
            }
            .padding(.horizontal, Self.trackPadding)
        }
        .frame(width: metrics.content, height: height, alignment: .leading)
    }

    /// Out at whichever edge has more beyond it, deepening as that edge's
    /// overflow grows to a fade's width.
    private func edgeMask(viewport: CGFloat, content: CGFloat) -> some View {
        let fade = Self.edgeFade
        let start = min(max(offset / fade, 0), 1)
        let end = min(max((content - viewport - offset) / fade, 0), 1)
        let edge = fade / max(viewport, 1)
        return LinearGradient(
            stops: [
                .init(color: .black.opacity(1 - start), location: 0),
                .init(color: .black, location: edge),
                .init(color: .black, location: 1 - edge),
                .init(color: .black.opacity(1 - end), location: 1),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private func center(_ reader: ScrollViewProxy, animated: Bool) {
        guard let selected = selectedIndex else { return }
        if animated && placed {
            withAnimation(.easeInOut(duration: 0.3)) { reader.scrollTo(selected, anchor: .center) }
        } else {
            DispatchQueue.main.async { reader.scrollTo(selected, anchor: .center) }
        }
        placed = true
    }
}

private struct SegmentOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
