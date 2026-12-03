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
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        Menu {
            Button { player.playNext(song) } label: { Label("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button { player.addToQueue(song) } label: { Label("Ajouter à la file", systemImage: "text.line.last.and.arrowtriangle.forward") }
            Button { player.startRadio(from: song) } label: { Label("Lancer la radio", systemImage: "dot.radiowaves.left.and.right") }
            Divider()
            Button { library.toggleLike(song) } label: {
                library.isLiked(song)
                    ? Label("Retirer des favoris", systemImage: "heart.slash")
                    : Label("J'aime", systemImage: "heart")
            }
            if let url = URL(string: "https://music.youtube.com/watch?v=\(song.videoId)") {
                ShareLink(item: url) { Label("Partager", systemImage: "square.and.arrow.up") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 40)
                .contentShape(Rectangle())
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

struct ShelfCard: View {
    let item: ShelfItem
    var size: CGFloat = 156

    var body: some View {
        VStack(alignment: item.isArtist ? .center : .leading, spacing: 6) {
            Artwork(url: item.thumbnailURL, cornerRadius: item.isArtist ? size / 2 : 8)
                .frame(width: size, height: size)
            Text(item.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            if !item.subtitle.isEmpty {
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: size, alignment: item.isArtist ? .center : .leading)
    }
}

struct ItemRow: View {
    let item: ShelfItem

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: item.thumbnailURL, cornerRadius: item.isArtist ? 26 : 6)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(1)
                Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

struct ShelfSection: View {
    let shelf: HomeShelf

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let strapline = shelf.strapline, !strapline.isEmpty {
                    Text(strapline.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if !shelf.title.isEmpty {
                    Text(shelf.title).font(.title2.bold())
                }
            }
            .padding(.horizontal, Theme.gutter)

            ScrollView(.horizontal, showsIndicators: false) {
                if shelf.isList {
                    LazyHGrid(rows: Array(repeating: GridItem(.fixed(56), spacing: 8), count: min(4, shelf.items.count)), spacing: 16) {
                        ForEach(shelf.items) { item in
                            ShelfItemButton(item: item) { ItemRow(item: item).frame(width: 300) }
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                } else {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(shelf.items) { item in
                            ShelfItemButton(item: item) { ShelfCard(item: item) }
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                }
            }
        }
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
