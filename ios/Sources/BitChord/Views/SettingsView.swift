import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var addons = AddonStore.shared
    @ObservedObject private var canvasSettings = CanvasSettings.shared
    @AppStorage(QueuePrefs.showHistoryKey) private var showQueueHistory = false
    @AppStorage(QueuePrefs.swipeToPlayNextKey) private var swipeToPlayNext = false
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var player: PlayerModel
    @State private var showLogin = false
    @Environment(\.dismiss) private var dismiss
    /// Pushed inside another navigation stack rather than shown as a sheet.
    var embedded = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack {
                content
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
                    }
            }
        }
    }

    private var content: some View {
            List {
                Section {
                    if let session = account.session {
                        HStack(spacing: 12) {
                            AccountBadge(size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.name ?? "Compte YouTube Music").font(.headline)
                                if let handle = session.handle { Text(handle).font(.subheadline).foregroundStyle(.secondary) }
                            }
                        }
                        Button("Se déconnecter", role: .destructive) { account.signOut() }
                    } else {
                        Button {
                            showLogin = true
                        } label: {
                            Label("Se connecter à YouTube Music", systemImage: "person.crop.circle.badge.plus")
                        }
                    }
                } header: {
                    Text("Compte")
                } footer: {
                    if !account.isSignedIn {
                        Text("Ton accueil personnalisé, tes playlists, tes titres aimés et tes mixes. La session reste sur le téléphone, dans le trousseau.")
                    }
                }
                Section {
                    Toggle(isOn: $player.dontRepeatSuggestions) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Ne pas répéter les chansons dans la session actuelle", systemImage: "clock.arrow.circlepath")
                            Text("La lecture automatique ne proposera pas une chanson déjà jouée ou suggérée pendant cette session")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    NavigationLink {
                        AddonsView()
                    } label: {
                        LabeledContent {
                            Text(addons.active.isEmpty ? "YouTube seul" : "\(addons.active.count) addon(s)")
                        } label: {
                            Label("Sources Hi-Res", systemImage: "waveform.badge.plus")
                        }
                    }
                } header: {
                    Text("Lecture")
                } footer: {
                    Text("Sans Premium, YouTube plafonne à l'AAC 128 kbps : c'est ce que l'appli prend toujours, le 96 kbps n'est qu'un dernier recours. Pour du FLAC ou du Hi-Res, ajoute un addon.")
                }
                Section {
                    Toggle(isOn: $canvasSettings.animatedCanvas) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Pochette animée", systemImage: "play.square.stack")
                            Text("Lit la vidéo en boucle que proposent certaines sorties au lieu d'une pochette fixe")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    // Part of the switch above, and only while it is on.
                    if canvasSettings.animatedCanvas {
                        Toggle("Lire la pochette animée avec les données mobiles", isOn: $canvasSettings.canvasOverCellular)
                            .padding(.leading, 36)
                    }
                    Toggle(isOn: $showQueueHistory) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Afficher l'historique de la file", systemImage: "clock.arrow.circlepath")
                            Text("Affiche jusqu'à 25 titres déjà écoutés au-dessus de « En cours de lecture » dans la file")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $swipeToPlayNext) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Lire ensuite en glissant", systemImage: "text.line.first.and.arrowtriangle.forward")
                            Text(swipeToPlayNext ? "Glisser une chanson la fait jouer ensuite"
                                                 : "Lorsque c'est désactivé, glisser ajoute la chanson à la fin de la file d'attente")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Lecteur")
                }
                Section("Paroles") {
                    NavigationLink {
                        LyricsSettingsView()
                    } label: {
                        Label("Sources et affichage", systemImage: "quote.bubble")
                    }
                }
                Section("Bibliothèque") {
                    Button("Effacer l'historique d'écoute", role: .destructive) { library.clearHistory() }
                }
                Section("À propos") {
                    LabeledContent("Version", value: version)
                    Link("Code source (GPLv3)", destination: URL(string: "https://github.com/kushagrasinghx/BitChord")!)
                    Text("BitChord pour iOS est une réécriture SwiftUI de l'application Android BitChord. Paroles : lrc.red, BiniLyrics, BetterLyrics, LyricsPlus, Unison, YouTube Music, KuGou et LRCLIB.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .sheet(isPresented: $showLogin) { LoginView().environmentObject(account) }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
    }
}
