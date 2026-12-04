import SwiftUI

// The screens of "Recommandations personnalisées" (TasteProfile): its page in
// the settings, and "Pourquoi ce titre ?" from a track's menu.

/// A track's information, or why it was recommended.
struct SongSheet: View {
    let target: Navigator.SongInfoTarget

    var body: some View {
        if target.why {
            WhyThisSongSheet(song: target.song)
        } else {
            SongInfoSheet(song: target.song)
        }
    }
}

/// How a learned score reads.
private func tasteWords(_ value: Double) -> String {
    switch value {
    case 3...: return "Vous l'adorez"
    case 1..<3: return "Vous l'aimez bien"
    case 0.2..<1: return "Plutôt apprécié"
    case ..<(-2): return "Écarté"
    case (-2)..<(-0.2): return "Plutôt évité"
    default: return "Pas encore d'avis"
    }
}

/// An artist key (lowercased, unaccented) as a name to show.
private func artistName(_ key: String) -> String {
    key.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
}

/// "Pourquoi ce titre ?": why the station offered it, and what the profile
/// holds about it.
struct WhyThisSongSheet: View {
    let song: Song
    @ObservedObject private var player = PlayerModel.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TasteSettings.enabledKey) private var enabled = false

    private var state: TasteState { TasteProfile.shared.snapshot() }
    private var now: Double { Date().timeIntervalSince1970 }

    private var reason: String {
        if let stored = TasteProfile.shared.reason(for: song.videoId) { return stored }
        if player.queue.contains(where: { $0.videoId == song.videoId }), player.tier(of: song) != .autoplay {
            return "Vous avez choisi ce titre vous-même : il ne vient pas d'une recommandation"
        }
        return TasteRanker(state: state, now: now, context: nil, discovery: TasteSettings.discovery,
                           genres: { ArtistFacts.shared.genres(for: $0) })
            .score(song, position: 0, count: 1).reason
    }

    private var songValue: Double {
        state.songs[song.videoId]?.value(at: now, halfLife: TasteDecay.song) ?? 0
    }

    private var artistValue: Double {
        let values = TasteProfile.artistKeys(song).compactMap { state.artists[$0]?.value(at: now, halfLife: TasteDecay.artist) }
        return values.max() ?? 0
    }

    private var genres: [String] { ArtistFacts.shared.genres(for: song.artist) }

    private var blocked: Bool {
        TasteProfile.artistKeys(song).contains { state.blockedArtists[$0] != nil }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 4) {
                        Text(song.title)
                            .font(.system(size: 15, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        if !song.artist.isEmpty {
                            Text(song.artist)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                if !enabled {
                    Section {
                        Text("Les recommandations personnalisées sont désactivées. Activez-les dans Réglages › Préférences de contenu.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("Pourquoi ce titre ?") {
                        Label(reason, systemImage: "sparkles")
                    }
                    Section("Ce que BitChord a retenu") {
                        row("Ce titre", tasteWords(songValue))
                        row(song.artist.isEmpty ? "L'artiste" : song.artist, blocked ? "Bloqué" : tasteWords(artistValue))
                        if !genres.isEmpty { row("Genres", genres.prefix(2).joined(separator: ", ")) }
                    }
                    Section {
                        Button {
                            TasteProfile.shared.learn(.notInterested, song: song)
                            if player.current?.videoId == song.videoId { player.next() }
                            Navigator.shared.show("Ce titre ne vous sera plus proposé")
                            dismiss()
                        } label: { Label("Pas intéressé", systemImage: "hand.thumbsdown") }
                        if !blocked && !song.artist.isEmpty {
                            Button(role: .destructive) {
                                TasteProfile.shared.block(song)
                                Navigator.shared.show("« \(song.artist) » ne sera plus recommandé")
                                dismiss()
                            } label: { Label("Ne plus recommander cet artiste", systemImage: "person.crop.circle.badge.xmark") }
                        }
                    }
                }
            }
            .navigationTitle("Pourquoi ce titre ?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Terminé") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing)
        }
    }
}

/// Réglages › Préférences de contenu › Recommandations personnalisées.
struct RecommendationsPage: View {
    @AppStorage(TasteSettings.enabledKey) private var enabled = false
    @AppStorage(TasteSettings.discoveryKey) private var discovery = TasteSettings.defaultDiscovery
    @State private var state = TasteProfile.shared.snapshot()
    @State private var confirmReset = false

    private var topArtists: [(key: String, value: Double)] { TasteProfile.shared.topArtists(8) }

    var body: some View {
        List {
            Section {
                Toggle(isOn: $enabled) {
                    SettingsLabel(icon: "wand.and.stars", title: "Recommandations personnalisées",
                                  subtitle: "La radio et la lecture automatique apprennent de ce que vous écoutez, passez, aimez ou ajoutez à une playlist. Tout reste sur ce téléphone")
                }
            } footer: {
                Text("Désactivées, la radio suit l'ordre de YouTube Music, comme sur Android.")
            }
            if enabled {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        SettingsLabel(icon: "safari", title: "Découverte",
                                      subtitle: "Combien la radio vous fait découvrir de nouveaux artistes",
                                      value: "\(Int((discovery * 100).rounded())) %")
                        HStack(spacing: 10) {
                            Text("Familier").font(.footnote).foregroundStyle(.secondary)
                            Slider(value: $discovery, in: 0...1, step: 0.05)
                            Text("Découverte").font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.leading, 40)
                    }
                    .padding(.vertical, 4)
                }
                if !topArtists.isEmpty {
                    Section("Vos artistes du moment") {
                        ForEach(topArtists, id: \.key) { artist in
                            HStack {
                                Text(artistName(artist.key))
                                Spacer()
                                Text(tasteWords(artist.value)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {
                    if state.blockedArtists.isEmpty {
                        Text("Aucun. « Ne plus recommander cet artiste » dans le menu d'un titre les ajoute ici.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(state.blockedArtists.sorted { $0.value < $1.value }, id: \.key) { entry in
                            HStack {
                                Text(entry.value).lineLimit(1)
                                Spacer()
                                Button("Débloquer") {
                                    TasteProfile.shared.unblock(entry.key)
                                    state = TasteProfile.shared.snapshot()
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                } header: {
                    Text("Artistes bloqués")
                }
                Section {
                    Button(role: .destructive) { confirmReset = true } label: {
                        Label("Réinitialiser le profil", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(state.isEmpty)
                } footer: {
                    Text("Efface tout ce qui a été appris, artistes bloqués compris.")
                }
            }
        }
        .navigationTitle("Recommandations")
        // Turned on: the profile starts from the stars and Replay.
        .onChange(of: enabled) { _, on in if on { PlayerModel.shared.seedTasteIfNeeded() } }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { state = TasteProfile.shared.snapshot() }
        .confirmationDialog("Réinitialiser le profil ?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Réinitialiser", role: .destructive) {
                TasteProfile.shared.reset()
                state = TasteProfile.shared.snapshot()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les recommandations repartiront de zéro.")
        }
    }
}
