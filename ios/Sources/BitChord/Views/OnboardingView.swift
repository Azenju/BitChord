import SwiftUI

/// The two welcome pages (OnboardingScreen): a name for Listen Together, then
/// the YouTube sign-in. Shown once, to new installs and to anyone updating
/// from a build without it. The second page is skipped for an account that
/// is already signed in. Always dark: the mesh is colour, and white type is
/// what sits on colour.
struct OnboardingView: View {
    static let doneKey = "onboarding.done"
    /// Long enough for a full name; the party server keeps the first 80.
    private static let nameLimit = 40

    let onFinish: () -> Void

    @EnvironmentObject private var account: AccountStore
    @State private var page = 0
    @State private var forward = true
    @State private var name = ListenTogether.shared.nickname
    @State private var showLogin = false
    @FocusState private var nameFocused: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CyclingMesh(palettes: page == 0 ? MeshPalette.welcome : Self.connectPalettes)
                .ignoresSafeArea()
            // Two full-width buttons and a paragraph want the mesh's foot a shade deeper.
            LinearGradient(stops: [
                .init(color: .black.opacity(0.05), location: 0),
                .init(color: .clear, location: 0.55),
                .init(color: .black.opacity(0.45), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            // A tap on the backdrop puts the keyboard away.
            .onTapGesture { nameFocused = false }

            // On its side a phone is too short for a page: it scrolls.
            if verticalSizeClass == .compact {
                ScrollView(showsIndicators: false) {
                    pages.padding(.vertical, 8)
                }
                .scrollDismissesKeyboard(.interactively)
            } else {
                pages
            }
        }
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $showLogin) { LoginView().environmentObject(account) }
        // The account landing is what ends the welcome.
        .onChange(of: account.isSignedIn) { _, signedIn in
            if signedIn && page == 1 { finish() }
        }
        .onChange(of: name) { _, new in
            if new.count > Self.nameLimit { name = String(new.prefix(Self.nameLimit)) }
        }
    }

    private var pages: some View {
        Group {
            if page == 0 {
                namePage.transition(pageTransition)
            } else {
                connectPage.transition(pageTransition)
            }
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }

    private var pageTransition: AnyTransition {
        .asymmetric(
            insertion: .push(from: forward ? .trailing : .leading).combined(with: .opacity),
            removal: .push(from: forward ? .trailing : .leading).combined(with: .opacity)
        )
    }

    private func go(to target: Int) {
        forward = target > page
        withAnimation(.easeInOut(duration: 0.42)) { page = target }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        onFinish()
    }

    private func next() {
        let chosen = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chosen.isEmpty else { return }
        nameFocused = false
        ListenTogether.shared.nickname = chosen
        if account.isSignedIn { finish() } else { go(to: 1) }
    }

    // MARK: Pages

    private var namePage: some View {
        VStack(alignment: .leading, spacing: 0) {
            // With the keyboard up there is room for the title or the logo, not both.
            if !nameFocused {
                Spacer().frame(height: 56)
                BitChordMark()
                    .fill(.white)
                    .frame(width: 46, height: 30)
                    .transition(.opacity)
            }
            Spacer().frame(height: 24)
            title("Des millions de titres à écouter sur BitChord")
            Spacer(minLength: 16)
            Text("Comment devons-nous vous appeler ?")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
                .padding(.leading, 4)
            Spacer().frame(height: 12)
            nameField
            Spacer().frame(height: 10)
            Text("Vos amis le voient quand vous utilisez Écoute partagée. Vous pourrez le modifier plus tard dans les Réglages.")
                .font(Typo.bodyMedium)
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            Spacer().frame(height: 28)
            Button("Suivant", action: next)
                .buttonStyle(OnboardingPillStyle(primary: true))
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Spacer().frame(height: 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeInOut(duration: 0.25), value: nameFocused)
    }

    private var nameField: some View {
        TextField("", text: $name, prompt: Text("Votre nom").foregroundStyle(.white.opacity(0.38)))
            .font(.system(size: 26, weight: .bold))
            .tracking(-0.6)
            .foregroundStyle(.white)
            .tint(.white)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.next)
            .onSubmit(next)
            .focused($nameFocused)
            .padding(.horizontal, 24)
            .frame(height: 64)
            .background(.white.opacity(0.14), in: Capsule())
    }

    private var connectPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 16)
            Button { go(to: 0) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.16), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Retour")
            Spacer().frame(height: 20)
            title("Connectez votre compte YouTube")
            Spacer().frame(height: 14)
            Text("Retrouvez votre bibliothèque, vos playlists et vos mix, et lancez une soirée Écoute partagée avec vos amis.")
                .font(.system(size: 17))
                .lineSpacing(4)
                .foregroundStyle(.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 16)
            Button { showLogin = true } label: {
                HStack(spacing: 10) {
                    GoogleG().frame(width: 20, height: 20)
                    Text("Se connecter avec Google")
                }
            }
            .buttonStyle(OnboardingPillStyle(primary: true))
            Spacer().frame(height: 12)
            Button("Passer la connexion", action: finish)
                .buttonStyle(OnboardingPillStyle(primary: false))
            Spacer().frame(height: 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Replay's heading, scaled up: the one line each page exists to say.
    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 40, weight: .bold))
            .tracking(-1.2)
            .lineSpacing(0)
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The account page keeps leaning into YouTube's red while it moves.
    private static let connectPalettes: [MeshPalette] = [
        MeshPalette(colors: [Color(hex: 0xFF1E3C), Color(hex: 0xC2185B), Color(hex: 0xFF8F3D), Color(hex: 0x4A1C8C)]),
        MeshPalette(colors: [Color(hex: 0xE53935), Color(hex: 0xFF6E40), Color(hex: 0xAD1457), Color(hex: 0x311B92)]),
        MeshPalette(colors: [Color(hex: 0xFF3D00), Color(hex: 0xD81B60), Color(hex: 0x8E24AA), Color(hex: 0xB71C1C)]),
        MeshPalette(colors: [Color(hex: 0xF50057), Color(hex: 0xFF9100), Color(hex: 0xC51162), Color(hex: 0x4527A0)]),
    ]
}

/// A full-width capsule: white on the mesh when primary, frosted white otherwise.
private struct OnboardingPillStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .bold))
            .lineLimit(1)
            .foregroundStyle(primary ? Color.black : Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(primary ? Color.white : Color.white.opacity(0.16), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.spring(response: 0.2, dampingFraction: 0.8), value: configuration.isPressed)
            .animation(.easeInOut(duration: 0.18), value: isEnabled)
    }
}
