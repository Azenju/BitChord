import Foundation

/// One audio file of the local music folder, as last read (LocalMediaRepository).
struct LocalTrack: Codable, Equatable, Identifiable {
    /// The path under the folder, with "/" between components.
    var path: String
    var title: String
    var artist: String
    var album: String?
    var durationSeconds: Double?
    var trackNumber: Int?
    /// The embedded cover, saved beside the index, when the file has one.
    var artworkFile: String?
    var added: Date
    var modified: Date
    var size: Int64

    var id: String { path }

    /// Its id as a song: never a YouTube id, so nothing asks YouTube about it.
    var videoId: String { LocalLibrary.prefix + path }

    /// The folder it sits in, "" at the top.
    var folder: String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    var fileName: String { String(path.split(separator: "/").last ?? Substring(path)) }
}

/// What the Local Music page groups by (LocalFolderTab).
enum LocalTab: String, CaseIterable, Identifiable {
    case songs, artists, albums, folders
    var id: String { rawValue }

    var label: String {
        switch self {
        case .songs: return "Chansons"
        case .artists: return "Artistes"
        case .albums: return "Albums"
        case .folders: return "Dossiers"
        }
    }
}

/// "Trier la musique" (LocalMusicSort).
enum LocalSort: String, CaseIterable, Identifiable {
    case titleAscending, titleDescending, dateAdded, dateModified
    var id: String { rawValue }

    var label: String {
        switch self {
        case .titleAscending: return "Alphabétique (A à Z)"
        case .titleDescending: return "Alphabétique (Z à A)"
        case .dateAdded: return "Date d'ajout (plus récent d'abord)"
        case .dateModified: return "Date de modification (plus récent d'abord)"
        }
    }
}

/// A group of local tracks: an artist, an album or a folder (LocalGroup).
struct LocalGroup: Identifiable, Equatable {
    var id: String
    var title: String
    var subtitle: String
    var tracks: [LocalTrack]
    var artworkFile: String? { tracks.lazy.compactMap(\.artworkFile).first }
}

/// The pure half of local music: which files count, what a file name says
/// when the tags say nothing, and the groupings the page shows.
enum LocalLibrary {
    static let prefix = "local:"

    static let audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "alac", "flac", "wav", "aif", "aiff", "aifc", "caf", "mp4", "3gp"]

    static func isAudio(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        return audioExtensions.contains(name[name.index(after: dot)...].lowercased())
    }

    static func isLocal(_ videoId: String) -> Bool { videoId.hasPrefix(prefix) }

    static func path(of videoId: String) -> String? {
        isLocal(videoId) ? String(videoId.dropFirst(prefix.count)) : nil
    }

    /// "Artist - Title" or "01 Title" from a file name, for untagged files.
    static func guess(fileName: String) -> (artist: String?, title: String, track: Int?) {
        var stem = fileName
        if let dot = stem.lastIndex(of: "."), dot != stem.startIndex { stem = String(stem[..<dot]) }
        stem = stem.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        var track: Int?
        // A leading track number: "01 ", "01. ", "1 - ".
        let digits = stem.prefix { $0.isNumber }
        if (1...3).contains(digits.count) {
            let after = stem.dropFirst(digits.count)
            if let first = after.first, first == " " || first == "." || first == "-" {
                let rest = after.drop { $0 == " " || $0 == "." || $0 == "-" }
                if !rest.isEmpty {
                    track = Int(digits)
                    stem = String(rest)
                }
            }
        }
        let parts = stem.components(separatedBy: " - ")
        if parts.count >= 2 {
            let artist = parts[0].trimmingCharacters(in: .whitespaces)
            let title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
            if !artist.isEmpty && !title.isEmpty { return (artist, title, track) }
        }
        return (nil, stem.isEmpty ? fileName : stem, track)
    }

    /// "Filtrer l'audio non musical": clips under 30 s, WAV, voice memos,
    /// recordings and system sounds.
    static func isNonMusic(_ track: LocalTrack) -> Bool {
        if let duration = track.durationSeconds, duration > 0, duration < 30 { return true }
        let lower = track.path.lowercased()
        if lower.hasSuffix(".wav") { return true }
        let markers = ["voice memo", "voice memos", "recordings/", "recording ", "enregistrement", "mémo vocal", "memo vocal",
                       "notifications/", "ringtones/", "alarms/", "sonneries/"]
        return markers.contains { lower.contains($0) }
    }

    static func sorted(_ tracks: [LocalTrack], by sort: LocalSort) -> [LocalTrack] {
        switch sort {
        case .titleAscending:
            return tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .titleDescending:
            return tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedDescending }
        case .dateAdded:
            return tracks.sorted { $0.added > $1.added }
        case .dateModified:
            return tracks.sorted { $0.modified > $1.modified }
        }
    }

    /// An album's or a folder's order: by track number, then by name.
    static func trackOrder(_ tracks: [LocalTrack]) -> [LocalTrack] {
        tracks.sorted {
            switch ($0.trackNumber, $1.trackNumber) {
            case let (left?, right?) where left != right: return left < right
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending
            }
        }
    }

    static func groups(_ tracks: [LocalTrack], by tab: LocalTab) -> [LocalGroup] {
        func count(_ n: Int) -> String { n == 1 ? "1 titre" : "\(n) titres" }
        switch tab {
        case .songs:
            return []
        case .artists:
            let byArtist = Dictionary(grouping: tracks) { primaryArtist($0.artist) }
            return byArtist.map { name, items in
                LocalGroup(id: "artist:" + name, title: name.isEmpty ? "Artiste inconnu" : name,
                           subtitle: count(items.count), tracks: trackOrder(items))
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .albums:
            let tagged = tracks.filter { !($0.album ?? "").isEmpty }
            let byAlbum = Dictionary(grouping: tagged) { "\($0.album ?? "")\u{1F}\(primaryArtist($0.artist))" }
            return byAlbum.map { key, items in
                let artist = primaryArtist(items[0].artist)
                return LocalGroup(id: "album:" + key, title: items[0].album ?? "",
                                  subtitle: [artist.isEmpty ? nil : artist, count(items.count)].compactMap { $0 }.joined(separator: " · "),
                                  tracks: trackOrder(items))
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .folders:
            let byFolder = Dictionary(grouping: tracks, by: \.folder)
            return byFolder.map { folder, items in
                LocalGroup(id: "folder:" + folder,
                           title: folder.isEmpty ? "/" : String(folder.split(separator: "/").last ?? Substring(folder)),
                           subtitle: [folder.isEmpty ? nil : folder, count(items.count)].compactMap { $0 }.joined(separator: " · "),
                           tracks: trackOrder(items))
            }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        }
    }

    /// The first of several credited artists, for grouping.
    static func primaryArtist(_ artist: String) -> String {
        let separators = [", ", " & ", " feat. ", " ft. ", " featuring ", " x ", "; ", " / "]
        var name = artist
        for separator in separators {
            if let range = name.range(of: separator, options: .caseInsensitive) { name = String(name[..<range.lowerBound]) }
        }
        return name.trimmingCharacters(in: .whitespaces)
    }

    static func matches(_ track: LocalTrack, _ query: String) -> Bool {
        let words = query.split(separator: " ")
        guard !words.isEmpty else { return true }
        let haystack = [track.title, track.artist, track.album ?? "", track.path].joined(separator: " ")
        return words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    static func durationText(_ seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        let total = Int(seconds.rounded())
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
