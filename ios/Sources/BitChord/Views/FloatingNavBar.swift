import SwiftUI
import UIKit

// The liquid glass navigation bar (GlassNavBar.kt over FloatingTabBar.kt):
// the now playing controls and the tabs are one component. Expanded, a full
// width now playing pill sits over the tab pill, Search its last tab.
// Scrolling down folds it into one row: the selected tab's circle, the now
// playing controls, and Search's circle. Scrolling back up unfolds it.

/// Whether the bar is folded, driven by the pages' scrolling
/// (FloatingTabBarScrollConnection: 50pt one way or the other, the count
/// starting over whenever the direction turns).
@MainActor
final class TabBarState: ObservableObject {
    static let shared = TabBarState()

    @Published private(set) var isInline = false
    private var accumulated: CGFloat = 0
    static let threshold: CGFloat = 50

    /// `delta` is how far the content moved up (positive while scrolling down).
    func scrolled(by delta: CGFloat) {
        guard delta != 0 else { return }
        if (accumulated > 0 && delta < 0) || (accumulated < 0 && delta > 0) { accumulated = 0 }
        accumulated += delta
        if accumulated >= Self.threshold && !isInline {
            set(inline: true)
        } else if accumulated <= -Self.threshold && isInline {
            set(inline: false)
        }
    }

    func expand() { set(inline: false) }

    private func set(inline: Bool) {
        accumulated = 0
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { isInline = inline }
    }
}

/// The bar's measures, from GlassNavBar.kt and FloatingBottomBar.kt.
enum NavBarMetrics {
    /// Expanded, the bar's margin at either side of the screen: Apple's 19pt.
    static let gutter: CGFloat = 19
    /// Collapsed, the row's margin and its items' spacing.
    static let inlineGutter: CGFloat = 28
    static let inlineSpacing: CGFloat = 14
    /// The bar's foot, off the screen's bottom edge, where Apple's is.
    static let footOffset: CGFloat = 21
    /// The gap between the pill's edge and the tabs inside it.
    static let pillInset: CGFloat = 4
    static let tabVerticalPadding: CGFloat = 6.5
    static let tabIcon: CGFloat = 28
    static let tabLabelGap: CGFloat = 1
    /// The expanded tab pill: 62pt.
    static let tabRowHeight: CGFloat = pillInset * 2 + tabVerticalPadding * 2 + tabIcon + tabLabelGap + 12
    /// The collapsed row: a 28pt glyph in 10pt of padding.
    static let inlineHeight: CGFloat = 48
    /// Half the difference between the two rows, so the one folds onto the other's centre.
    static let inlineLift: CGFloat = (tabRowHeight - inlineHeight) / 2
    /// The now playing pill, expanded, and its gap to the tabs.
    static let accessoryHeight: CGFloat = 48
    static let componentSpacing: CGFloat = 8

    /// How much of the page the expanded bar covers above the safe area's foot.
    static func contentInset(hasAccessory: Bool, safeBottom: CGFloat) -> CGFloat {
        let bar = tabRowHeight + (hasAccessory ? accessoryHeight + componentSpacing : 0)
        return max(bar + footOffset + 8 - safeBottom, 0)
    }
}

struct NavTab: Identifiable, Equatable {
    let id: RootView.TabID
    let label: String
    let systemImage: String
}

struct FloatingNavBar: View {
    let tabs: [NavTab]
    @Binding var selection: RootView.TabID
    /// The tab already in front was tapped again.
    let onActiveTabTap: () -> Void

    @EnvironmentObject private var player: PlayerModel
    @ObservedObject private var state = TabBarState.shared
    @Environment(\.colorScheme) private var scheme
    @Namespace private var bar

    private var contentColor: Color { scheme == .light ? .black : .white }
    private var indicatorColor: Color { .white.opacity(scheme == .light ? 0.5 : 0.14) }
    private var searchTab: NavTab? { tabs.last }
    private var selectedTab: NavTab { tabs.first { $0.id == selection } ?? tabs[0] }

    var body: some View {
        Group {
            if state.isInline {
                inlineRow
            } else {
                expandedBar
            }
        }
        .frame(maxWidth: Theme.floatingBarMaxWidth)
        .frame(maxWidth: .infinity)
    }

    private func select(_ tab: NavTab) {
        if tab.id == selection {
            onActiveTabTap()
        } else {
            UISelectionFeedbackGenerator().selectionChanged()
        }
        selection = tab.id
    }

    // MARK: Expanded

    private var expandedBar: some View {
        VStack(spacing: NavBarMetrics.componentSpacing) {
            if player.current != nil {
                GlassNowPlaying(isInline: false, contentColor: contentColor)
                    .frame(height: NavBarMetrics.accessoryHeight)
                    .glassCapsule(interactive: true)
                    .matchedGeometryEffect(id: "accessory", in: bar)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(spacing: 0) {
                ForEach(tabs) { tab in
                    let selected = tab.id == selection
                    Button { select(tab) } label: {
                        VStack(spacing: NavBarMetrics.tabLabelGap) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 21, weight: .medium))
                                .frame(width: NavBarMetrics.tabIcon, height: NavBarMetrics.tabIcon)
                                .matchedGeometryEffect(id: "tab-\(tab.id)", in: bar)
                            Text(tab.label)
                                .font(.system(size: 10, weight: .medium))
                                .tracking(0.5)
                                .lineLimit(1)
                                .frame(height: 12)
                        }
                        .foregroundStyle(contentColor.opacity(selected ? 1 : 0.65))
                        .padding(.vertical, NavBarMetrics.tabVerticalPadding)
                        .frame(maxWidth: .infinity)
                        .background {
                            if selected {
                                Capsule(style: .continuous)
                                    .fill(indicatorColor)
                                    .matchedGeometryEffect(id: "indicator", in: bar)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.label)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .animation(.spring(response: 0.38, dampingFraction: 0.72), value: selection)
            .padding(NavBarMetrics.pillInset)
            .frame(height: NavBarMetrics.tabRowHeight)
            .glassCapsule(interactive: true)
            .matchedGeometryEffect(id: "tabs", in: bar)
        }
        .padding(.horizontal, NavBarMetrics.gutter)
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: player.current != nil)
    }

    // MARK: Collapsed

    private var inlineRow: some View {
        HStack(spacing: NavBarMetrics.inlineSpacing) {
            // The selected tab alone; tapping it unfolds the bar.
            Button { state.expand() } label: {
                Image(systemName: selectedTab.systemImage)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(contentColor)
                    .frame(width: NavBarMetrics.tabIcon, height: NavBarMetrics.tabIcon)
                    .matchedGeometryEffect(id: "tab-\(selectedTab.id)", in: bar)
                    .frame(width: NavBarMetrics.inlineHeight, height: NavBarMetrics.inlineHeight)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glass(Circle(), interactive: true)
            .matchedGeometryEffect(id: "tabs", in: bar)
            .accessibilityLabel(selectedTab.label)

            if player.current != nil {
                GlassNowPlaying(isInline: true, contentColor: contentColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: NavBarMetrics.inlineHeight)
                    .glassCapsule(interactive: true)
                    .matchedGeometryEffect(id: "accessory", in: bar)
            } else {
                Spacer(minLength: 0)
            }

            if let search = searchTab {
                Button { select(search) } label: {
                    Image(systemName: search.systemImage)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(contentColor.opacity(selection == search.id ? 1 : 0.65))
                        .frame(width: NavBarMetrics.inlineHeight, height: NavBarMetrics.inlineHeight)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glass(Circle(), interactive: true)
                .accessibilityLabel(search.label)
            }
        }
        .padding(.horizontal, NavBarMetrics.inlineGutter)
        .padding(.bottom, NavBarMetrics.inlineLift)
    }
}

/// The now playing controls docked into the bar (GlassNowPlaying): two
/// densities of the same row. Inline drops the skip button and draws the
/// play button smaller; the artwork and the type stay the same.
struct GlassNowPlaying: View {
    let isInline: Bool
    let contentColor: Color
    @EnvironmentObject private var player: PlayerModel
    @State private var lift: CGFloat = 0

    /// A track swipe crosses this; a pull up opens the player.
    private static let trackThreshold: CGFloat = 72
    private static let pullBias: CGFloat = 1.5

    private var glyphSlot: CGFloat { isInline ? 32 : 40 }
    private var glyphFont: CGFloat { isInline ? 18 : 22 }

    var body: some View {
        if let song = player.current {
            HStack(spacing: 0) {
                Artwork(url: song.thumbnailURL, cornerRadius: 5.7)
                    .frame(width: 30.4, height: 30.4)
                Spacer().frame(width: isInline ? 8 : 9)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        if song.isExplicit {
                            Text("E")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(Theme.background)
                                .frame(width: 11, height: 11)
                                .background(contentColor.opacity(0.7), in: RoundedRectangle(cornerRadius: 2, style: .continuous))
                        }
                        FadingLine(text: song.title, font: .system(size: 13, weight: .semibold), tracking: 0.15,
                                   color: contentColor)
                    }
                    FadingLine(text: song.artist, font: .system(size: 12), tracking: 0.35,
                               color: contentColor.opacity(0.7))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if player.isLoading {
                        ProgressView()
                            .tint(contentColor)
                            .controlSize(.small)
                    } else {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            player.togglePlay()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: glyphFont, weight: .semibold))
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: glyphSlot, height: glyphSlot)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
                    }
                }
                .foregroundStyle(contentColor)
                .frame(width: glyphSlot, height: glyphSlot)
                if !isInline {
                    Spacer().frame(width: 4)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(contentColor)
                            .frame(width: glyphSlot, height: glyphSlot)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Suivant")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, isInline ? 8 : 12)
            .padding(.vertical, 4)
            .frame(maxHeight: .infinity)
            .contentShape(Capsule())
            .offset(y: lift)
            .onTapGesture { player.showNowPlaying = true }
            .gesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        let dy = value.translation.height, dx = value.translation.width
                        if dy < 0 && abs(dx) < -dy * Self.pullBias {
                            // The bar follows the finger a little, easing off.
                            lift = -min(-dy, 72) * 0.25
                        }
                    }
                    .onEnded { value in
                        let dy = value.translation.height, dx = value.translation.width
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { lift = 0 }
                        if dy < 0 && abs(dx) < -dy * Self.pullBias {
                            if -dy > 24 || value.predictedEndTranslation.height < -80 { player.showNowPlaying = true }
                        } else if abs(dx) > abs(dy) {
                            if dx <= -Self.trackThreshold {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                player.next()
                            } else if dx >= Self.trackThreshold {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                player.previous()
                            }
                        }
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Ouvrir le lecteur") { player.showNowPlaying = true }
        }
    }
}

/// One line that fades out at its end when it runs long, as Apple's accessory does.
struct FadingLine: View {
    let text: String
    let font: Font
    var tracking: CGFloat = 0
    let color: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            label
            label
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                .mask {
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 18)
                    }
                }
        }
    }

    private var label: some View {
        Text(text)
            .font(font)
            .tracking(tracking)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

extension View {
    /// Folds the floating bar as this page scrolls down and unfolds it as it
    /// scrolls back up (iOS 18 and later; earlier, the bar stays unfolded).
    func collapsesTabBar() -> some View {
        modifier(CollapsesTabBar())
    }
}

private struct CollapsesTabBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { old, new in
                // Rubber-banding past either end is not a scroll.
                guard new >= 0, old >= 0 else { return }
                MainActor.assumeIsolated { TabBarState.shared.scrolled(by: new - old) }
            }
        } else {
            content
        }
    }
}
