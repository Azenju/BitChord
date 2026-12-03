import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        List {
            Section {
                NavigationLink {
                    SongListView(title: "Titres aimés", songs: library.liked)
                } label: {
                    Label("Titres aimés", systemImage: "heart.fill")
                        .badge(library.liked.count)
                }
                NavigationLink {
                    SongListView(title: "Historique", songs: library.history)
                } label: {
                    Label("Historique", systemImage: "clock.arrow.circlepath")
                }
            }

            if !library.history.isEmpty {
                Section("Écoutés récemment") {
                    ForEach(Array(library.history.prefix(30).enumerated()), id: \.offset) { offset, song in
                        SongRow(song: song)
                            .onTapGesture { player.startRadio(from: song) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Bibliothèque")
        .browseDestinations()
        .miniPlayerInset()
    }
}

struct SongListView: View {
    let title: String
    let songs: [Song]
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        List {
            if !songs.isEmpty {
                HStack(spacing: 12) {
                    Button { player.play(songs) } label: {
                        Label("Lecture", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    Button { player.shuffle(songs) } label: {
                        Label("Aléatoire", systemImage: "shuffle").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .listRowSeparator(.hidden)
            }
            ForEach(Array(songs.enumerated()), id: \.offset) { offset, song in
                SongRow(song: song)
                    .onTapGesture { player.play(songs, startAt: offset) }
            }
        }
        .listStyle(.plain)
        .overlay {
            if songs.isEmpty {
                ContentUnavailableView("Rien ici pour l'instant", systemImage: "music.note.list")
            }
        }
        .navigationTitle(title)
        .miniPlayerInset()
    }
}
