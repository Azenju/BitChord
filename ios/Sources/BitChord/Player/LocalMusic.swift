import AVFoundation
import Foundation
import UIKit

/// Local music (LocalMediaRepository): the audio files in a folder the
/// listener picked, or, by default, in BitChord's own folder of the Files app
/// ("Sur mon iPhone › BitChord"), read once and kept in an index.
@MainActor
final class LocalMusic: ObservableObject {
    static let shared = LocalMusic()

    static let folderBookmarkKey = "local.folderBookmark"
    static let filterKey = "local.filterNonMusic"
    static let sortKey = "local.sort"

    @Published private(set) var tracks: [LocalTrack] = []
    @Published private(set) var scanning = false
    @Published private(set) var folderName: String?

    private let defaults = UserDefaults.standard
    private var folderURL: URL?
    private var scanTask: Task<Void, Never>?

    var filterNonMusic: Bool {
        get { defaults.bool(forKey: Self.filterKey) }
        set { defaults.set(newValue, forKey: Self.filterKey); objectWillChange.send() }
    }

    /// What the page shows: the filter applied.
    var visible: [LocalTrack] {
        filterNonMusic ? tracks.filter { !LocalLibrary.isNonMusic($0) } : tracks
    }

    private init() {
        tracks = (try? JSONDecoder().decode([LocalTrack].self, from: Data(contentsOf: Self.indexURL))) ?? []
        resolveFolder()
    }

    // MARK: Where

    /// BitChord's own folder, visible in the Files app.
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static var supportFolder: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local-music", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static var indexURL: URL { supportFolder.appendingPathComponent("index.json") }
    private static var artworkFolder: URL {
        let folder = supportFolder.appendingPathComponent("art", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    var root: URL { folderURL ?? Self.documents }

    private func resolveFolder() {
        folderURL?.stopAccessingSecurityScopedResource()
        folderURL = nil
        folderName = nil
        guard let data = defaults.data(forKey: Self.folderBookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            defaults.removeObject(forKey: Self.folderBookmarkKey)
            return
        }
        _ = url.startAccessingSecurityScopedResource()
        if stale, let fresh = try? url.bookmarkData() { defaults.set(fresh, forKey: Self.folderBookmarkKey) }
        folderURL = url
        folderName = url.lastPathComponent
    }

    /// A folder from the picker: kept by bookmark, then read.
    func choose(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData() else {
            Navigator.shared.show("Impossible d'ouvrir ce dossier")
            return
        }
        defaults.set(bookmark, forKey: Self.folderBookmarkKey)
        resolveFolder()
        rescan(fresh: true)
    }

    /// "Utiliser tous les dossiers audio": back to BitChord's own folder.
    func useDefaultFolder() {
        defaults.removeObject(forKey: Self.folderBookmarkKey)
        resolveFolder()
        rescan(fresh: true)
    }

    func fileURL(for videoId: String) -> URL? {
        guard let path = LocalLibrary.path(of: videoId) else { return nil }
        return root.appendingPathComponent(path)
    }

    func artworkURL(_ file: String?) -> URL? {
        file.map { Self.artworkFolder.appendingPathComponent($0) }
    }

    func song(_ track: LocalTrack) -> Song {
        Song(videoId: track.videoId, title: track.title,
             artist: track.artist.isEmpty ? "Artiste inconnu" : track.artist,
             album: track.album, thumbnailURL: artworkURL(track.artworkFile),
             durationText: LocalLibrary.durationText(track.durationSeconds))
    }

    func songs(_ tracks: [LocalTrack]) -> [Song] { tracks.map(song) }

    // MARK: Reading

    /// Walks the folder; files already read and unchanged keep their tags.
    func rescan(fresh: Bool = false) {
        scanTask?.cancel()
        scanning = true
        let root = self.root
        let known = fresh ? [:] : Dictionary(tracks.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let artFolder = Self.artworkFolder
        scanTask = Task { [weak self] in
            let found = await Self.scan(root: root, known: known, artFolder: artFolder)
            guard !Task.isCancelled, let self else { return }
            self.tracks = found
            self.scanning = false
            if let data = try? JSONEncoder().encode(found) { try? data.write(to: Self.indexURL, options: .atomic) }
        }
    }

    nonisolated private static func scan(root: URL, known: [String: LocalTrack], artFolder: URL) async -> [LocalTrack] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let base = root.standardizedFileURL.path
        var files: [(URL, String, URLResourceValues)] = []
        while let url = walker.nextObject() as? URL {
            guard LocalLibrary.isAudio(url.lastPathComponent),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            var path = url.standardizedFileURL.path
            if path.hasPrefix(base) { path = String(path.dropFirst(base.count)) }
            while path.hasPrefix("/") { path.removeFirst() }
            files.append((url, path, values))
        }
        var out: [LocalTrack] = []
        for (url, path, values) in files {
            if Task.isCancelled { return out }
            let modified = values.contentModificationDate ?? Date.distantPast
            let size = Int64(values.fileSize ?? 0)
            if let old = known[path], old.modified == modified, old.size == size {
                out.append(old)
                continue
            }
            out.append(await read(url, path: path, modified: modified, added: values.creationDate ?? modified,
                                  size: size, artFolder: artFolder))
        }
        return out
    }

    /// The tags AVFoundation can see: title, artist, album, track, cover.
    nonisolated private static func read(_ url: URL, path: String, modified: Date, added: Date, size: Int64,
                                         artFolder: URL) async -> LocalTrack {
        let guess = LocalLibrary.guess(fileName: url.lastPathComponent)
        var track = LocalTrack(path: path, title: guess.title, artist: guess.artist ?? "", album: nil,
                               durationSeconds: nil, trackNumber: guess.track, artworkFile: nil,
                               added: added, modified: modified, size: size)
        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0 {
            track.durationSeconds = duration.seconds
        }
        var items = (try? await asset.load(.commonMetadata)) ?? []
        for format in (try? await asset.load(.availableMetadataFormats)) ?? [] {
            items += (try? await asset.loadMetadata(for: format)) ?? []
        }
        for item in items {
            let key = item.commonKey?.rawValue ?? item.identifier?.rawValue ?? ""
            switch key {
            case AVMetadataKey.commonKeyTitle.rawValue:
                if let value = try? await item.load(.stringValue), !value.isEmpty { track.title = value }
            case AVMetadataKey.commonKeyArtist.rawValue:
                if let value = try? await item.load(.stringValue), !value.isEmpty { track.artist = value }
            case AVMetadataKey.commonKeyAlbumName.rawValue:
                if let value = try? await item.load(.stringValue), !value.isEmpty { track.album = value }
            case AVMetadataKey.commonKeyArtwork.rawValue:
                guard track.artworkFile == nil, let data = try? await item.load(.dataValue),
                      let image = UIImage(data: data),
                      let jpeg = image.preparingThumbnail(of: CGSize(width: 600, height: 600))?.jpegData(compressionQuality: 0.85)
                        ?? image.jpegData(compressionQuality: 0.85) else { continue }
                let name = MD5.hex("\(path)#\(size)#\(modified.timeIntervalSince1970)") + ".jpg"
                if (try? jpeg.write(to: artFolder.appendingPathComponent(name), options: .atomic)) != nil { track.artworkFile = name }
            default:
                if track.trackNumber == nil, key.contains("trkn") || key.lowercased().contains("tracknumber") || key.hasSuffix("TRCK") {
                    if let number = try? await item.load(.numberValue) {
                        track.trackNumber = number.intValue
                    } else if let text = try? await item.load(.stringValue), let first = text.split(separator: "/").first {
                        track.trackNumber = Int(first)
                    }
                }
            }
        }
        return track
    }
}
