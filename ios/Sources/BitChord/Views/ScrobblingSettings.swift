import SwiftUI

/// The Scrobbling group of "Compte et intégrations" (AccountAndScrobblingScreen):
/// ListenBrainz by token, Last.fm by account, and when a play counts.
struct ScrobblingSections: View {
    @AppStorage(ScrobblePrefs.listenBrainzEnabled) private var listenBrainzEnabled = false
    @AppStorage(ScrobblePrefs.listenBrainzToken) private var listenBrainzToken = ""
    @AppStorage(ScrobblePrefs.listenBrainzPrimaryOnly) private var listenBrainzPrimaryOnly = false
    @AppStorage(ScrobblePrefs.lastfmEnabled) private var lastfmEnabled = false
    @AppStorage(ScrobblePrefs.lastfmSessionKey) private var lastfmSessionKey = ""
    @AppStorage(ScrobblePrefs.lastfmUsername) private var lastfmUsername = ""
    @AppStorage(ScrobblePrefs.lastfmScrobble) private var lastfmScrobble = true
    @AppStorage(ScrobblePrefs.lastfmNowPlaying) private var lastfmNowPlaying = true
    @AppStorage(ScrobblePrefs.lastfmPrimaryOnly) private var lastfmPrimaryOnly = false
    @AppStorage(ScrobblePrefs.minDuration) private var minDuration = 30
    @AppStorage(ScrobblePrefs.delayPercent) private var delayPercent = 0.5
    @AppStorage(ScrobblePrefs.delaySeconds) private var delaySeconds = 180
    @State private var tokenAlert = false
    @State private var tokenInput = ""
    @State private var lastfmLogin = false

    private var listenBrainzOn: Binding<Bool> {
        Binding(get: { listenBrainzEnabled }, set: { checked in
            if checked && listenBrainzToken.isEmpty { tokenAlert = true } else { listenBrainzEnabled = checked }
        })
    }

    private var lastfmOn: Binding<Bool> {
        Binding(get: { lastfmEnabled }, set: { checked in
            if checked && lastfmSessionKey.isEmpty { lastfmLogin = true } else { lastfmEnabled = checked }
        })
    }

    var body: some View {
        Section {
            HStack {
                Button { tokenInput = listenBrainzToken; tokenAlert = true } label: {
                    SettingsLabel(icon: "cloud", title: "ListenBrainz",
                                  subtitle: listenBrainzEnabled && !listenBrainzToken.isEmpty ? "Connecté" : "Saisissez un jeton pour activer")
                }
                .buttonStyle(.plain)
                Toggle("ListenBrainz", isOn: listenBrainzOn).labelsHidden()
            }
            if listenBrainzEnabled && !listenBrainzToken.isEmpty {
                SettingsToggle(icon: "waveform", title: "Scrobbler uniquement l'artiste principal",
                               subtitle: "Utiliser le premier artiste si plusieurs sont crédités", isOn: $listenBrainzPrimaryOnly)
            }
            HStack {
                Button {
                    if lastfmSessionKey.isEmpty {
                        lastfmLogin = true
                    } else {
                        // Tapping a signed-in row signs it out, as on Android.
                        lastfmSessionKey = ""
                        lastfmUsername = ""
                        lastfmEnabled = false
                    }
                } label: {
                    SettingsLabel(icon: "clock.arrow.circlepath", title: "Last.fm",
                                  subtitle: lastfmSessionKey.isEmpty ? "Appuyez pour vous connecter" : "Connecté en tant que \(lastfmUsername)")
                }
                .buttonStyle(.plain)
                Toggle("Last.fm", isOn: lastfmOn).labelsHidden()
            }
            if lastfmEnabled && !lastfmSessionKey.isEmpty {
                SettingsToggle(icon: "waveform", title: "Scrobbler les titres",
                               subtitle: "Enregistre les écoutes sur votre chronologie Last.fm", isOn: $lastfmScrobble)
                SettingsToggle(icon: "waveform", title: "Scrobbler uniquement l'artiste principal",
                               subtitle: "Utiliser le premier artiste si plusieurs sont crédités", isOn: $lastfmPrimaryOnly)
                SettingsToggle(icon: "waveform", title: "Lecture en cours",
                               subtitle: "Met à jour Last.fm avec ce que vous écoutez", isOn: $lastfmNowPlaying)
            }
        } header: {
            Text("Scrobbling")
        } footer: {
            Text("Scrobblez vos écoutes sur Last.fm et ListenBrainz.")
        }
        .alert("Jeton ListenBrainz", isPresented: $tokenAlert) {
            TextField("Jeton API", text: $tokenInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Enregistrer") {
                listenBrainzToken = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                listenBrainzEnabled = !listenBrainzToken.isEmpty
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Collez votre jeton utilisateur ListenBrainz pour activer le scrobbling.")
        }
        .sheet(isPresented: $lastfmLogin) { LastfmLoginSheet() }
        if lastfmEnabled && !lastfmSessionKey.isEmpty {
            Section("Moment du scrobbling") {
                sliderRow(title: "Durée minimale de la chanson", subtitle: "Les chansons plus courtes ne seront pas scrobblées",
                          value: "\(minDuration)s",
                          binding: Binding(get: { Double(minDuration) }, set: { minDuration = Int($0.rounded()) }),
                          range: 15...120, step: 5)
                sliderRow(title: "Délai de scrobbling", subtitle: "À quel moment de la chanson elle est scrobblée",
                          value: "\(Int((delayPercent * 100).rounded()))%", binding: $delayPercent, range: 0.1...1, step: 0.1)
                sliderRow(title: "Délai maximal", subtitle: "Délai maximal de scrobbling, en secondes",
                          value: "\(delaySeconds)s",
                          binding: Binding(get: { Double(delaySeconds) }, set: { delaySeconds = Int($0.rounded()) }),
                          range: 30...300, step: 10)
            }
        }
    }

    private func sliderRow(title: String, subtitle: String, value: String, binding: Binding<Double>,
                           range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SettingsLabel(icon: "slider.horizontal.3", title: title, subtitle: subtitle)
                Text(value).foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: binding, in: range, step: step)
        }
    }
}

/// "Connexion à Last.fm": the account's name and password, and — iOS
/// builds carry no key of their own — the API key and secret to sign with.
struct LastfmLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ScrobblePrefs.lastfmApiKey) private var apiKey = ""
    @AppStorage(ScrobblePrefs.lastfmSecret) private var secret = ""
    @AppStorage(ScrobblePrefs.lastfmSessionKey) private var sessionKey = ""
    @AppStorage(ScrobblePrefs.lastfmUsername) private var savedUsername = ""
    @AppStorage(ScrobblePrefs.lastfmEnabled) private var enabled = false
    @State private var username = ""
    @State private var password = ""
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom d'utilisateur", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Mot de passe", text: $password)
                        .textContentType(.password)
                } footer: {
                    Text(error ?? "Connectez-vous avec votre compte Last.fm pour activer le scrobbling.")
                        .foregroundStyle(error == nil ? Color.secondary : Color.red)
                }
                Section {
                    TextField("Clé API", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Secret partagé", text: $secret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Link("Créer une clé API Last.fm", destination: URL(string: "https://www.last.fm/api/account/create")!)
                } header: {
                    Text("Clé API")
                } footer: {
                    Text("Last.fm signe chaque envoi avec une clé d'application. Crée-la une fois sur last.fm, elle reste sur ce téléphone.")
                }
            }
            .navigationTitle("Connexion à Last.fm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }.disabled(loading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(loading ? "Connexion en cours…" : "Se connecter") { signIn() }
                        .disabled(loading || username.isEmpty || password.isEmpty || apiKey.isEmpty || secret.isEmpty)
                }
            }
        }
    }

    private func signIn() {
        loading = true
        error = nil
        let key = apiKey.trimmingCharacters(in: .whitespaces)
        let sharedSecret = secret.trimmingCharacters(in: .whitespaces)
        Task { @MainActor in
            do {
                let session = try await LastFM.mobileSession(username: username.trimmingCharacters(in: .whitespaces),
                                                             password: password, apiKey: key, secret: sharedSecret)
                sessionKey = session.key
                savedUsername = session.name
                enabled = true
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}
