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
    private var chosenCount: Int { Set((state.chosenArtists ?? [:]).values).count }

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
                    NavigationLink {
                        FavouriteArtistsPage()
                    } label: {
                        SettingsLabel(icon: "person.2.crop.square.stack", title: "Artistes que vous aimez",
                                      subtitle: "Choisissez-en quelques-uns : la radio leur fera plus de place, et à ceux qui leur ressemblent",
                                      value: chosenCount > 0 ? "\(chosenCount)" : nil)
                    }
                }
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
                TasteProgressSection(weeks: TasteProfile.shared.weeklyStats(), exploration: state.exploration,
                                     discovery: discovery)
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

/// One artist on "Artistes que vous aimez".
private struct ArtistChoice: Identifiable, Hashable {
    var name: String
    var browseId: String?
    var thumbnailURL: URL?

    var id: String { QueueBuilder.artistSet(name).sorted().joined(separator: "+") }
    var chosen: ChosenArtist { ChosenArtist(name: name, browseId: browseId, thumbnailURL: thumbnailURL) }
}

/// "Artistes que vous aimez" (Spotify's picker): a grid of artists to tap;
/// each one picked brings in a few like it, from YouTube Music's "Fans might
/// also like". Picked artists count as loved by the recommendations, for good.
struct FavouriteArtistsPage: View {
    @State private var artists: [ArtistChoice] = []
    @State private var chosen: Set<String> = []
    @State private var query = ""
    @State private var results: [ArtistChoice]?
    @State private var searching = false
    @State private var expanding: Set<String> = []
    @State private var expanded: Set<String> = []

    private let columns = [GridItem(.adaptive(minimum: 100, maximum: 130), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Touchez les artistes que vous aimez. Chacun en fait apparaître d'autres du même genre, et la radio leur fera plus de place.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                if let results {
                    grid(results, title: results.isEmpty ? "Aucun artiste trouvé" : "Résultats")
                }
                if results == nil || !artists.isEmpty {
                    grid(artists, title: results == nil ? nil : "Vos artistes")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .navigationTitle("Artistes que vous aimez")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Chercher un artiste")
        .onSubmit(of: .search) { Task { await search() } }
        .onChange(of: query) { _, text in if text.isEmpty { results = nil } }
        .overlay { if searching { ProgressView() } }
        .task { await loadStart() }
    }

    @ViewBuilder private func grid(_ list: [ArtistChoice], title: String?) -> some View {
        if let title {
            Text(title).font(.headline).padding(.horizontal, 4)
        }
        LazyVGrid(columns: columns, spacing: 18) {
            ForEach(list) { artist in
                ArtistBubble(artist: artist, picked: chosen.contains(artist.id), loading: expanding.contains(artist.id))
                    .onTapGesture { toggle(artist) }
            }
        }
    }

    /// The artists picked so far, then the ones most listened to, then the starred tracks' artists.
    private func loadStart() async {
        guard artists.isEmpty else { return }
        let picked = TasteProfile.shared.chosenArtists.map { ArtistChoice(name: $0.name, browseId: $0.browseId, thumbnailURL: $0.thumbnailURL) }
        chosen = Set(picked.map(\.id))
        let top = await Task.detached(priority: .userInitiated) {
            ListeningStats.shared.summary(.allTime).artists.prefix(40)
                .map { ArtistChoice(name: $0.title, browseId: $0.browseId, thumbnailURL: $0.artworkURL) }
        }.value
        let fromStars = LibraryStore.shared.liked.compactMap { song -> ArtistChoice? in
            guard !song.artist.isEmpty else { return nil }
            let name = ArtistCredits.credits(song).first?.name ?? song.artist
            return ArtistChoice(name: name, browseId: song.artistId, thumbnailURL: ArtistFacts.shared.image(for: name))
        }
        var seen = Set<String>()
        artists = (picked + top + fromStars).filter { !$0.id.isEmpty && seen.insert($0.id).inserted }.prefix(60).map { $0 }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { results = nil; return }
        searching = true
        defer { searching = false }
        let page = try? await InnerTube.shared.searchPage(text, filter: .artists)
        results = (page?.rows ?? []).compactMap { row -> ArtistChoice? in
            guard case .browse(let item) = row, item.browseId.hasPrefix("UC") else { return nil }
            return ArtistChoice(name: item.title, browseId: item.browseId, thumbnailURL: item.thumbnailURL)
        }.filter { !$0.id.isEmpty }
    }

    private func toggle(_ artist: ArtistChoice) {
        UISelectionFeedbackGenerator().selectionChanged()
        let picking = !chosen.contains(artist.id)
        withAnimation(.spring(duration: 0.3)) {
            if picking { chosen.insert(artist.id) } else { chosen.remove(artist.id) }
        }
        TasteProfile.shared.choose(artist.chosen, picking)
        guard picking else { return }
        // A search result joins the grid, at the front.
        if !artists.contains(where: { $0.id == artist.id }) {
            withAnimation(.spring(duration: 0.35)) { artists.insert(artist, at: 0) }
        }
        Task { await bringRelated(artist) }
    }

    /// YouTube Music's "Fans might also like" for the artist, set in right after it.
    private func bringRelated(_ artist: ArtistChoice) async {
        guard let browseId = artist.browseId, !expanded.contains(artist.id) else { return }
        expanding.insert(artist.id)
        defer { expanding.remove(artist.id) }
        guard let page = try? await InnerTube.shared.artistLanding(browseId) else { return }
        let shelf = page.sections.first { shelf in
            !shelf.items.isEmpty && shelf.items.allSatisfy { $0.browseId?.hasPrefix("UC") == true }
        }
        let related = (shelf?.items ?? []).map { ArtistChoice(name: $0.title, browseId: $0.browseId, thumbnailURL: $0.thumbnailURL) }
        guard !related.isEmpty else { return }
        expanded.insert(artist.id)
        TasteProfile.shared.linkArtists(artist.name, to: related.map(\.name))
        let shown = Set(artists.map(\.id))
        let fresh = related.filter { !$0.id.isEmpty && !shown.contains($0.id) && $0.id != artist.id }.prefix(6)
        guard !fresh.isEmpty else { return }
        let at = (artists.firstIndex { $0.id == artist.id } ?? -1) + 1
        withAnimation(.spring(duration: 0.45)) { artists.insert(contentsOf: fresh, at: at) }
    }
}

/// A round photo with the name under it; a check once picked.
private struct ArtistBubble: View {
    let artist: ArtistChoice
    let picked: Bool
    let loading: Bool

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                CachedAsyncImage(url: artist.thumbnailURL.map(largeArtwork)) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    ZStack {
                        Circle().fill(Color.secondary.opacity(0.2))
                        Text(String(artist.name.prefix(1)).uppercased())
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 96, height: 96)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Theme.primary, lineWidth: picked ? 3 : 0))
                .scaleEffect(picked ? 0.94 : 1)
                if picked {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 26))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.black, Color.white)
                        .transition(.scale.combined(with: .opacity))
                } else if loading {
                    ProgressView().controlSize(.small)
                }
            }
            Text(artist.name)
                .font(.system(size: 13, weight: picked ? .semibold : .regular))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 110)
        }
        .contentShape(Rectangle())
        .animation(.spring(duration: 0.3), value: picked)
    }
}
