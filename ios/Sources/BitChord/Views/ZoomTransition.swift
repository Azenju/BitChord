import SwiftUI

/// A card opening its page grows into it, as Apple Music's do (iOS 18's
/// zoom navigation transition). The tab's stack hands its namespace down;
/// none (the setting off, or before iOS 18) and pages push as before.
private struct ZoomSpaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var zoomSpace: Namespace.ID? {
        get { self[ZoomSpaceKey.self] }
        set { self[ZoomSpaceKey.self] = newValue }
    }
}

extension BrowseRoute {
    /// One per page: the moods share a browse id and differ by their params.
    var zoomKey: String { browseId + "|" + (params ?? "") }
}

/// The card a page grows out of.
struct ZoomSource: ViewModifier {
    let route: BrowseRoute
    @Environment(\.zoomSpace) private var space

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let space {
            content.matchedTransitionSource(id: route.zoomKey, in: space)
        } else {
            content
        }
    }
}

/// The page, grown out of its card when one is on screen.
struct ZoomDestination: ViewModifier {
    let route: BrowseRoute
    @Environment(\.zoomSpace) private var space

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let space {
            content.navigationTransition(.zoom(sourceID: route.zoomKey, in: space))
        } else {
            content
        }
    }
}
