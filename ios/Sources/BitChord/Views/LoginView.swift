import SwiftUI
import WebKit

/// The Google sign-in page, in the app. Once it lands on music.youtube.com the
/// session cookies are taken from the web view, as the Android app does.
struct LoginView: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var error: String?
    @State private var showPaste = false
    @State private var pasted = ""

    var body: some View {
        NavigationStack {
            ZStack {
                GoogleLoginWebView { cookie in finish(cookie) }
                if working {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    ProgressView("Connexion…").padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .navigationTitle("Connexion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Coller un cookie…") { showPaste = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .alert("Connexion impossible", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
            .sheet(isPresented: $showPaste) { pasteSheet }
        }
    }

    /// For when Google refuses the in-app page: the cookie of music.youtube.com
    /// copied from a computer's browser (developer tools, any request's Cookie header).
    private var pasteSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $pasted)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 160)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Sur ton PC, ouvre music.youtube.com connecté, outils de développement (F12) > Réseau, clique une requête « browse » et copie la valeur de l'en-tête « Cookie ». Ce cookie donne accès à ton compte : ne le partage avec personne.")
                }
            }
            .navigationTitle("Cookie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { showPaste = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Valider") {
                        showPaste = false
                        finish(pasted.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func finish(_ cookie: String) {
        guard !working else { return }
        working = true
        Task {
            do {
                try await account.signIn(cookie: cookie)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}

/// The cookies the sign-in page left behind.
enum LoginCookies {
    static func youtube() async -> String {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        var seen = Set<String>()
        // Most specific domain first, so music.youtube.com wins over .youtube.com.
        return cookies
            .filter { $0.domain.hasSuffix("youtube.com") }
            .sorted { $0.domain.count > $1.domain.count }
            .filter { seen.insert($0.name).inserted }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }

    static func clear() {
        let store = WKWebsiteDataStore.default()
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            let google = records.filter { $0.displayName.contains("google") || $0.displayName.contains("youtube") }
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: google) {}
        }
    }
}

private struct GoogleLoginWebView: UIViewRepresentable {
    let onSignedIn: (String) -> Void

    static let loginURL = URL(string: "https://accounts.google.com/ServiceLogin?ltmpl=music&service=youtube&prompt=select_account&continue=https%3A%2F%2Fmusic.youtube.com%2F")!
    // Google refuses sign-in from pages that look like an embedded web view.
    static let safariUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"

    func makeCoordinator() -> Coordinator { Coordinator(onSignedIn: onSignedIn) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.customUserAgent = Self.safariUserAgent
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: Self.loginURL))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let onSignedIn: (String) -> Void
        private var done = false

        init(onSignedIn: @escaping (String) -> Void) { self.onSignedIn = onSignedIn }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !done, webView.url?.host == "music.youtube.com" else { return }
            Task { @MainActor in
                let cookie = await LoginCookies.youtube()
                guard !self.done, cookie.contains("SAPISID") else { return }
                self.done = true
                self.onSignedIn(cookie)
            }
        }
    }
}
