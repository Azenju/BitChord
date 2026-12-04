import SwiftUI
import WebKit

/// An artist's signature in white ink (ArtistHeader, AboutSignature). A vector
/// is dark ink on transparency, drawn by WebKit and turned white; a scanned
/// page has its paper made clear and its strokes white
/// (SignatureInkTransformation).
struct SignatureImage: View {
    let signature: ArtistSignature
    var onShown: () -> Void = {}

    var body: some View {
        if signature.isVector {
            VectorSignature(url: signature.imageURL, onShown: onShown)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            CachedAsyncImage(url: signature.imageURL, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                if case .success(let image) = phase {
                    Color.white
                        .mask {
                            image.resizable().scaledToFit()
                                .colorInvert()
                                .luminanceToAlpha()
                        }
                        .onAppear(perform: onShown)
                } else {
                    Color.clear
                }
            }
        }
    }
}

/// "Signé par Name", the name in bold (SignedByCaption).
struct SignedBy: View {
    let name: String
    var alignment: TextAlignment = .center

    var body: some View {
        (Text("Signé par ") + Text(name).bold())
            .font(Typo.bodyMedium)
            .foregroundStyle(.white.opacity(0.8))
            .multilineTextAlignment(alignment)
            .lineLimit(1)
    }
}

/// An SVG, which SwiftUI cannot draw, in a clear web view of its own.
private struct VectorSignature: UIViewRepresentable {
    let url: URL
    let onShown: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onShown: onShown) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.isUserInteractionEnabled = false
        view.navigationDelegate = context.coordinator
        load(view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onShown = onShown
        if context.coordinator.loaded != url { load(view) }
    }

    private func load(_ view: WKWebView) {
        let source = url.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;height:100%;background:transparent;overflow:hidden}
        img{width:100%;height:100%;object-fit:contain;filter:brightness(0) invert(1)}</style></head>
        <body><img src="\(source)"></body></html>
        """
        (view.navigationDelegate as? Coordinator)?.loaded = url
        view.loadHTMLString(html, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onShown: () -> Void
        var loaded: URL?

        init(onShown: @escaping () -> Void) { self.onShown = onShown }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // The page finishes once its image has loaded or failed; ask which.
            webView.evaluateJavaScript("document.images[0] && document.images[0].naturalWidth > 0") { [weak self] result, _ in
                if (result as? Bool) == true { self?.onShown() }
            }
        }
    }
}
