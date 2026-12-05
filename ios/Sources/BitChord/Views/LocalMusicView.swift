import SwiftUI
import UniformTypeIdentifiers

/// "Musique locale" (LocalFolder): the folder's audio files as songs,
/// artists, albums or folders, with a filter field and a sort.
struct LocalMusicView: View {
    @EnvironmentObject private var player: PlayerModel
    @ObservedObject private var local = LocalMusic.shared
    @AppStorage(LocalMusic.sortKey) private var sortRaw = LocalSort.titleAscending.rawValue
    @State private var tab: LocalTab = .songs
    @State private var query = ""
    @State private var picking = false

    private var sort: LocalSort { LocalSort(rawValue: sortRaw) ?? .titleAscending }

    private var matching: [LocalTrack] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return LocalLibrary.sorted(local.visible.filter { LocalLibrary.matches($0, trimmed) }, by: sort)
    }

    var body: some View {
        let tracks = matching
        List {
            PillSegmentedControl(options: LocalTab.allCases.map(\.label),
                                 selectedIndex: LocalTab.allCases.firstIndex(of: tab)) { tab = LocalTab.allCases[$0] }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: Theme.gutter, bottom: 8, trailing: Theme.gutter))
            if tab == .songs {
                if !tracks.isEmpty {
                    HStack(spacing: 12) {
                        ActionPill(title: "Lecture", systemImage: "play.fill", filled: true) {
                            player.play(local.songs(tracks), source: "Musique locale")
                        }
                        ActionPill(title: "Aléatoire", systemImage: "shuffle") {
                            player.shuffle(local.songs(tracks), source: "Musique locale")
                        }
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: Theme.gutter, bottom: 8, trailing: Theme.gutter))
                }
                ForEach(Array(tracks.enumerated()), id: \.element.id) { offset, track in
                    SongRow(song: local.song(track))
                        .listRowInsets(EdgeInsets())
                        .contentShape(Rectangle())
                        .onTapGesture { player.play(local.songs(tracks), startAt: offset, source: "Musique locale") }
                }
            } else {
                ForEach(LocalLibrary.groups(tracks, by: tab)) { group in
                    NavigationLink {
                        SongListView(title: group.title, songs: local.songs(group.tracks))
                    } label: {
                        LocalGroupRow(group: group, round: tab == .artists, folder: tab == .folders)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: Theme.gutter, bottom: 6, trailing: Theme.gutter))
                }
            }
        }
        .listStyle(.plain)
        .overlay { emptyState(tracks) }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Rechercher")
        .navigationTitle("Musique locale")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Trier la musique", selection: $sortRaw) {
                        ForEach(LocalSort.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Trier la musique")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { picking = true } label: { Image(systemName: "folder") }
                    .accessibilityLabel("Dossier de musique locale")
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { local.choose(url) }
        }
        .refreshable { local.rescan() }
        .task { local.rescan() }
        .miniPlayerInset()
    }

    @ViewBuilder private func emptyState(_ tracks: [LocalTrack]) -> some View {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if local.scanning && local.tracks.isEmpty {
            ProgressView()
        } else if tracks.isEmpty {
            if !trimmed.isEmpty {
                ContentUnavailableView("Rien ne correspond à « \(trimmed) »", systemImage: "magnifyingglass")
            } else {
                ContentUnavailableView {
                    Label("Aucun fichier audio trouvé sur cet appareil", systemImage: "music.note")
                } description: {
                    Text(local.folderName == nil
                         ? "Déposez vos fichiers dans Fichiers › Sur mon iPhone › BitChord, ou choisissez un dossier."
                         : "Le dossier « \(local.folderName ?? "") » ne contient pas de musique lisible.")
                } actions: {
                    Button("Choisir un dossier") { picking = true }
                }
            }
        } else if tab == .albums && LocalLibrary.groups(tracks, by: .albums).isEmpty {
            ContentUnavailableView("Rien ici n'appartient encore à un album.", systemImage: "square.stack")
        }
    }
}

/// An artist, album or folder of the local files: its cover, name and count.
private struct LocalGroupRow: View {
    let group: LocalGroup
    var round = false
    var folder = false

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if folder {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.onSurfaceVariant)
                        .frame(width: 56, height: 56)
                        .background(Theme.surfaceVariant)
                } else {
                    Artwork(url: LocalMusic.shared.artworkURL(group.artworkFile), cornerRadius: round ? 28 : 6)
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: round ? 28 : 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title)
                    .font(Typo.bodyLarge)
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
                Text(group.subtitle)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .lineLimit(1)
            }
        }
    }
}
