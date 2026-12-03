import SwiftUI

/// Square (or round) artwork that fills whatever frame it is given.
struct Artwork: View {
    let url: URL?
    var cornerRadius: CGFloat = 8

    var body: some View {
        Theme.placeholder
            .overlay {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "music.note")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct SongRow: View {
    let song: Song
    var showArtwork = true
    var number: Int? = nil
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        HStack(spacing: 12) {
            if showArtwork {
                Artwork(url: song.thumbnailURL, cornerRadius: 6)
                    .frame(width: 48, height: 48)
            } else if let number {
                Text("\(number)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.body)
                    .lineLimit(1)
                    .foregroundStyle(player.current?.videoId == song.videoId ? Theme.accent : .primary)
                Text(song.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if song.isVideo {
                Image(systemName: "play.rectangle").font(.caption).foregroundStyle(.secondary)
            }
            SongMenu(song: song)
        }
        .contentShape(Rectangle())
    }
}

struct SongMenu: View {
    let song: Song

    var body: some View {
        Menu {
            SongMenuItems(song: song)
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 40)
                .contentShape(Rectangle())
        }
    }
}

/// The track menu (SongActionsMenu.kt), for every place a song can be held.
struct SongMenuItems: View {
    let song: Song
    /// Set on a row of the account's own playlist, to offer removing it.
    var playlistId: String? = nil
    var onRemoved: (() -> Void)? = nil
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var account = AccountStore.shared
    @Environment(\.inPlayer) private var inPlayer

    var body: some View {
        Section {
            Button { player.playNext(song); Navigator.shared.show("Lira ensuite") } label: {
                Label("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button { player.addToQueue(song); Navigator.shared.show("Ajouté à la file") } label: {
                Label("Ajouter à la file", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
            Button { player.startRadio(from: song) } label: { Label("Lancer la radio", systemImage: "dot.radiowaves.left.and.right") }
        }
        Section {
            Button { library.toggleLike(song) } label: {
                library.isLiked(song)
                    ? Label("Retirer des favoris", systemImage: "star.slash")
                    : Label("Ajouter aux favoris", systemImage: "star")
            }
            if account.isSignedIn {
                Button {
                    Navigator.shared.playlistTarget = .init(songs: [song], fromPlayer: inPlayer)
                } label: { Label("Ajouter à une playlist…", systemImage: "text.badge.plus") }
                if let playlistId, song.setVideoId != nil {
                    Button(role: .destructive) {
                        Navigator.shared.perform("Retiré de la playlist") {
                            try await InnerTube.shared.removeFromPlaylist(playlistId, song: song)
                            await MainActor.run { onRemoved?() }
                        }
                    } label: { Label("Retirer de cette playlist", systemImage: "minus.circle") }
                }
            }
        }
        Section {
            if let artistId = song.artistId {
                Button {
                    Navigator.shared.open(BrowseRoute(browseId: artistId, title: song.artist))
                } label: { Label("Aller à l'artiste", systemImage: "music.mic") }
            }
            if let albumId = song.albumId {
                Button {
                    Navigator.shared.open(BrowseRoute(browseId: albumId, title: song.album ?? "Album"))
                } label: { Label("Aller à l'album", systemImage: "square.stack") }
            }
            if let url = URL(string: "https://music.youtube.com/watch?v=\(song.videoId)") {
                ShareLink(item: url) { Label("Partager", systemImage: "square.and.arrow.up") }
            }
        }
        if account.isSignedIn {
            Button(role: .destructive) {
                Navigator.shared.perform("Noté « Je n'aime pas »") {
                    try await InnerTube.shared.rate(videoId: song.videoId, .dislike)
                }
                if player.current?.videoId == song.videoId { player.next() }
            } label: { Label("Je n'aime pas", systemImage: "hand.thumbsdown") }
        }
    }
}

/// Opens a page or plays, depending on what the card is.
struct ShelfItemButton<Content: View>: View {
    let item: ShelfItem
    @ViewBuilder let content: () -> Content
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        if let browseId = item.browseId {
            NavigationLink(value: BrowseRoute(browseId: browseId, title: item.title)) { content() }
                .buttonStyle(.plain)
        } else if let song = item.song {
            Button { player.startRadio(from: song) } label: { content() }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { player.playNext(song) } label: { Label("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward") }
                    Button { player.addToQueue(song) } label: { Label("Ajouter à la file", systemImage: "text.line.last.and.arrowtriangle.forward") }
                }
        } else {
            content()
        }
    }
}

/// A square card (ShelfCard in HomeScreen.kt): 150pt, 12pt corners; artists round.
struct ShelfCard: View {
    let item: ShelfItem
    var size: CGFloat = 150
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        VStack(alignment: item.isArtist ? .center : .leading, spacing: 0) {
            Artwork(url: item.thumbnailURL, cornerRadius: item.isArtist ? size / 2 : 12)
                .frame(width: size, height: size)
                .overlay {
                    if let videoId = item.videoId, player.current?.videoId == videoId {
                        PlayingBars(playing: player.isPlaying)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: item.isArtist ? size / 2 : 12, style: .continuous)
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                )
                .padding(.bottom, 10)
            Text(item.title)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
            if !item.subtitle.isEmpty {
                Text(item.subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: size, alignment: item.isArtist ? .center : .leading)
    }
}

/// One row of a track list shelf (CompactTrackRow): 48pt art, title, credit, ⋯.
struct ItemRow: View {
    let item: ShelfItem
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: item.thumbnailURL, cornerRadius: item.isArtist ? 24 : 7)
                .frame(width: 48, height: 48)
                .overlay {
                    if let videoId = item.videoId, player.current?.videoId == videoId {
                        PlayingBars(playing: player.isPlaying)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 16, weight: .medium)).lineLimit(1)
                Text(item.subtitle).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct ShelfSection: View {
    let shelf: HomeShelf

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: shelf.title, subtitle: shelf.strapline)
            if shelf.isList {
                // Four rows to a page, as Recents and Quick picks on Android.
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(stride(from: 0, to: shelf.items.count, by: 4)), id: \.self) { start in
                            VStack(spacing: 0) {
                                ForEach(shelf.items[start..<min(start + 4, shelf.items.count)]) { item in
                                    ShelfItemButton(item: item) { ItemRow(item: item) }
                                }
                            }
                            .frame(width: UIScreen.main.bounds.width - Theme.gutter * 2 - 24, alignment: .top)
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(shelf.items) { item in
                            ShelfItemButton(item: item) { ShelfCard(item: item) }
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                }
            }
        }
        .padding(.bottom, 26)
    }
}

/// Loading and error states, shared by every screen that fetches.
struct LoadingOverlay: View {
    let isLoading: Bool
    let error: String?
    let isEmpty: Bool
    let retry: () -> Void

    var body: some View {
        if isEmpty {
            if isLoading {
                ProgressView().controlSize(.large)
            } else if let error {
                ContentUnavailableView {
                    Label("Impossible de charger", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Réessayer", action: retry).buttonStyle(.bordered)
                }
            }
        }
    }
}

extension View {
    /// Album, playlist, artist and mood pages, reachable from any tab.
    func browseDestinations() -> some View {
        navigationDestination(for: BrowseRoute.self) { BrowseView(route: $0) }
    }
}
