import Foundation

/// Minutes and plays on one day.
struct DayStats: Codable, Equatable {
    var ms: Int64 = 0
    var plays: Int = 0
}

/// One track's totals in a month (TrackEntry).
struct ListenTrack: Codable, Equatable {
    var id: String
    var title: String
    var artist: String
    var album: String?
    var albumId: String?
    var artistId: String?
    var art: String?
    var ms: Int64 = 0
    var plays: Int = 0
    var last: Int64 = 0
    var days: [String: DayStats] = [:]

    mutating func absorb(_ other: ListenTrack) {
        ms += other.ms
        plays += other.plays
        last = max(last, other.last)
        album = album ?? other.album
        albumId = albumId ?? other.albumId
        artistId = artistId ?? other.artistId
        art = art ?? other.art
        for (day, stats) in other.days {
            days[day, default: DayStats()].ms += stats.ms
            days[day, default: DayStats()].plays += stats.plays
        }
    }
}

/// An artist's or an album's totals in a month (NameEntry).
struct ListenName: Codable, Equatable {
    var name: String
    var sub: String?
    var id: String?
    var art: String?
    var ms: Int64 = 0
    var plays: Int = 0
    var days: [String: DayStats] = [:]

    mutating func absorb(_ other: ListenName) {
        ms += other.ms
        plays += other.plays
        id = id ?? other.id
        art = art ?? other.art
        sub = sub ?? other.sub
        for (day, stats) in other.days {
            days[day, default: DayStats()].ms += stats.ms
            days[day, default: DayStats()].plays += stats.plays
        }
    }
}

/// A calendar month of listening, one JSON file (StoredBucket).
struct ListenBucket: Codable, Equatable {
    var month: String
    var tracks: [String: ListenTrack] = [:]
    var artists: [String: ListenName] = [:]
    var albums: [String: ListenName] = [:]
    var hours: [Int64] = Array(repeating: 0, count: 24)
    /// Day of the month → milliseconds.
    var days: [String: Int64] = [:]
}

/// The four stretches a Replay can cover (ReplayPeriod).
enum ReplayPeriod: String, CaseIterable, Identifiable {
    case thisWeek, thisMonth, thisYear, allTime

    var id: String { rawValue }

    /// The period picker's short name (localizedTab).
    var tab: String {
        switch self {
        case .thisWeek: return "Hebdo"
        case .thisMonth: return "Mensuel"
        case .thisYear: return "Annuel"
        case .allTime: return "À vie"
        }
    }

    /// The inclusive days covered, as `yyyy-MM-dd`, or nil for all time.
    func range(today: Date, calendar: Calendar = .current) -> (String, String)? {
        var monday = calendar
        monday.firstWeekday = 2
        switch self {
        case .thisWeek:
            let start = monday.dateInterval(of: .weekOfYear, for: today)?.start ?? today
            return (ListeningStats.dayKey(start, calendar), ListeningStats.dayKey(today, calendar))
        case .thisMonth:
            let month = ListeningStats.monthKey(today, calendar)
            return (month + "-01", month + "-31")
        case .thisYear:
            let year = calendar.component(.year, from: today)
            return ("\(year)-01-01", "\(year)-12-31")
        case .allTime:
            return nil
        }
    }
}

/// One line of a chart.
struct RankedSong: Equatable {
    var song: Song
    var ms: Int64
    var plays: Int
}

struct RankedEntry: Equatable {
    var title: String
    var subtitle: String?
    var artworkURL: URL?
    var browseId: String?
    var ms: Int64
    var plays: Int
}

/// What the Replay page draws for a period (ReplaySummary).
struct ReplaySummary: Equatable {
    var period: ReplayPeriod
    var totalMs: Int64
    var totalPlays: Int
    var songs: [RankedSong]
    var artists: [RankedEntry]
    var albums: [RankedEntry]
    var hourOfDay: [Int64]
    /// `yyyy-MM-dd` of the day with the most listening.
    var busiestDay: String?
    var busiestDayMs: Int64
    var distinctSongs: Int
    var distinctArtists: Int
    var distinctAlbums: Int
    /// The earliest month with anything in it, `yyyy-MM`.
    var since: String?
    /// Derived from the artists' genres (ArtistFacts); empty until they are known.
    var genres: [RankedEntry] = []

    /// One track is enough: a small Replay is a small Replay, and it grows.
    var isEmpty: Bool { songs.isEmpty }

    var peakHour: Int? {
        guard let peak = hourOfDay.max(), peak > 0 else { return nil }
        return hourOfDay.firstIndex(of: peak)
    }
}

/// What this device has listened to, kept on this device, as monthly sums
/// rather than an event log (ListeningStats): reading the Replay is a merge
/// of a handful of finished totals.
final class ListeningStats {
    static let shared = ListeningStats(directory: ListeningStats.defaultDirectory)

    static let keepMonths = 36
    static let maxTracks = 2_000
    static let maxNames = 600

    let directory: URL
    private let lock = NSLock()
    private var open: ListenBucket?
    private var dirty = false
    var calendar = Calendar.current

    init(directory: URL) {
        self.directory = directory
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("listening", isDirectory: true)
    }

    static func dayKey(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func monthKey(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// "Artist A, Artist B & C" credits its first name.
    static func primaryArtist(_ artist: String) -> String? {
        let lead = artist.components(separatedBy: CharacterSet(charactersIn: ",&•·"))
            .first?.trimmingCharacters(in: .whitespaces) ?? ""
        return lead.isEmpty ? nil : lead
    }

    static func albumKey(_ id: String?, _ name: String, _ artist: String) -> String {
        if let id, !id.isEmpty { return id }
        return (name + "|" + (primaryArtist(artist) ?? artist)).lowercased()
    }

    // MARK: Writing

    /// Adds `playedMs` of `song` to the current month; a play is counted once
    /// by the recorder, when enough of the track has gone by.
    func record(_ song: Song, playedMs: Int64, countsAsPlay: Bool, at now: Date = Date()) {
        guard !song.videoId.isEmpty, playedMs > 0 || countsAsPlay else { return }
        let day = Self.dayKey(now, calendar)
        let month = Self.monthKey(now, calendar)
        let plays = countsAsPlay ? 1 : 0
        lock.lock()
        defer { lock.unlock() }
        var bucket = bucketFor(month)
        var track = bucket.tracks[song.videoId] ?? ListenTrack(
            id: song.videoId, title: song.title, artist: song.artist, album: song.album,
            albumId: song.albumId, artistId: song.artistId, art: song.thumbnailURL?.absoluteString)
        track.ms += playedMs
        track.plays += plays
        track.last = Int64(now.timeIntervalSince1970 * 1000)
        track.album = track.album ?? song.album
        track.albumId = track.albumId ?? song.albumId
        track.artistId = track.artistId ?? song.artistId
        track.art = track.art ?? song.thumbnailURL?.absoluteString
        track.days[day, default: DayStats()].ms += playedMs
        track.days[day, default: DayStats()].plays += plays
        bucket.tracks[song.videoId] = track

        if let name = Self.primaryArtist(song.artist) {
            let key = name.lowercased()
            var artist = bucket.artists[key] ?? ListenName(name: name, art: song.thumbnailURL?.absoluteString)
            artist.ms += playedMs
            artist.plays += plays
            artist.id = artist.id ?? song.artistId
            artist.days[day, default: DayStats()].ms += playedMs
            artist.days[day, default: DayStats()].plays += plays
            bucket.artists[key] = artist
            ArtistFacts.shared.noticed(name)
        }
        if let name = song.album?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            let key = Self.albumKey(song.albumId, name, song.artist)
            var album = bucket.albums[key] ?? ListenName(name: name, sub: song.artist, art: song.thumbnailURL?.absoluteString)
            album.ms += playedMs
            album.plays += plays
            album.id = album.id ?? song.albumId
            album.days[day, default: DayStats()].ms += playedMs
            album.days[day, default: DayStats()].plays += plays
            bucket.albums[key] = album
        }
        let hour = calendar.component(.hour, from: now)
        if bucket.hours.count < 24 { bucket.hours += Array(repeating: 0, count: 24 - bucket.hours.count) }
        bucket.hours[hour] += playedMs
        let dom = String(calendar.component(.day, from: now))
        bucket.days[dom, default: 0] += playedMs
        open = bucket
        dirty = true
    }

    /// The month being written to, read from disk the first time.
    private func bucketFor(_ month: String) -> ListenBucket {
        if let open, open.month == month { return open }
        if let previous = open, dirty { write(previous) }
        dirty = false
        let loaded = read(month) ?? ListenBucket(month: month)
        open = loaded
        prune()
        return loaded
    }

    func flush() {
        lock.lock()
        defer { lock.unlock() }
        guard dirty, var bucket = open else { return }
        trim(&bucket)
        open = bucket
        write(bucket)
        dirty = false
    }

    private func trim(_ bucket: inout ListenBucket) {
        if bucket.tracks.count > Self.maxTracks {
            let keep = bucket.tracks.sorted { $0.value.ms > $1.value.ms }.prefix(Self.maxTracks)
            bucket.tracks = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        for keyPath in [\ListenBucket.artists, \ListenBucket.albums] where bucket[keyPath: keyPath].count > Self.maxNames {
            let keep = bucket[keyPath: keyPath].sorted { $0.value.ms > $1.value.ms }.prefix(Self.maxNames)
            bucket[keyPath: keyPath] = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
    }

    private func write(_ bucket: ListenBucket) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(bucket) else { return }
        try? data.write(to: directory.appendingPathComponent("\(bucket.month).json"), options: .atomic)
    }

    /// One month's bucket as stored, for the year story.
    func readMonth(_ month: String) -> ListenBucket? { read(month) }

    private func read(_ month: String) -> ListenBucket? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("\(month).json")) else { return nil }
        return try? JSONDecoder().decode(ListenBucket.self, from: data)
    }

    /// Months on disk, oldest first.
    func months() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name -> String? in
            guard name.hasSuffix(".json") else { return nil }
            let month = String(name.dropLast(5))
            return month.range(of: #"^\d{4}-\d{2}$"#, options: .regularExpression) != nil ? month : nil
        }.sorted()
    }

    private func prune() {
        let existing = months()
        guard existing.count > Self.keepMonths else { return }
        for month in existing.prefix(existing.count - Self.keepMonths) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(month).json"))
        }
    }

    /// "MM/YY" of the first month this device recorded anything, for the cards.
    func memberSince() -> String? {
        flush()
        guard let first = months().first else { return nil }
        let parts = first.split(separator: "-")
        guard parts.count == 2 else { return nil }
        return "\(parts[1])/\(parts[0].suffix(2))"
    }

    /// Everything, for a backup.
    func exportAll() -> [ListenBucket] {
        flush()
        return months().compactMap(read)
    }

    func importAll(_ buckets: [ListenBucket]) {
        lock.lock()
        defer { lock.unlock() }
        open = nil
        dirty = false
        for month in months() { try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(month).json")) }
        for bucket in buckets where bucket.month.range(of: #"^\d{4}-\d{2}$"#, options: .regularExpression) != nil {
            write(bucket)
        }
    }

    // MARK: Reading

    func summary(_ period: ReplayPeriod, today: Date = Date()) -> ReplaySummary {
        flush()
        let range = period.range(today: today, calendar: calendar)
        let wanted = months().filter { month in
            guard let range else { return true }
            return month + "-31" >= range.0 && month + "-01" <= range.1
        }
        return Self.enrich(Self.merge(wanted.compactMap(read), period: period, range: range), facts: .shared)
    }

    /// How many of the top artists are looked up when the page opens.
    static let artistsToResolve = 50

    /// The artists' own pictures and pages, and the genres they vote for
    /// with their listening (an artist with no genre yet doesn't vote).
    static func enrich(_ summary: ReplaySummary, facts: ArtistFacts) -> ReplaySummary {
        var out = summary
        out.artists = summary.artists.map { artist in
            var artist = artist
            artist.artworkURL = facts.image(for: artist.title) ?? artist.artworkURL
            artist.browseId = artist.browseId ?? facts.browseId(for: artist.title)
            return artist
        }
        var ms: [String: Int64] = [:]
        var plays: [String: Int] = [:]
        var art: [String: URL] = [:]
        var order: [String] = []
        for artist in out.artists {
            for genre in facts.genres(for: artist.title) {
                if ms[genre] == nil { order.append(genre) }
                ms[genre, default: 0] += artist.ms
                plays[genre, default: 0] += artist.plays
                if art[genre] == nil, let url = artist.artworkURL { art[genre] = url }
            }
        }
        out.genres = order.map { RankedEntry(title: $0, subtitle: nil, artworkURL: art[$0], browseId: nil,
                                             ms: ms[$0] ?? 0, plays: plays[$0] ?? 0) }
            .sorted { $0.ms > $1.ms }
        // Opening the page is a second way for these to fill in.
        for artist in out.artists.prefix(artistsToResolve) where artist.artworkURL == nil || artist.browseId == nil {
            facts.noticed(artist.title)
        }
        if ArtistFacts.genresAvailable {
            for artist in out.artists.prefix(artistsToResolve) { facts.noticed(artist.title) }
        }
        return out
    }

    /// The merge of `buckets` restricted to `range` (MergedBucket.toSummary).
    static func merge(_ buckets: [ListenBucket], period: ReplayPeriod, range: (String, String)?) -> ReplaySummary {
        var tracks: [String: ListenTrack] = [:]
        var artists: [String: ListenName] = [:]
        var albums: [String: ListenName] = [:]
        var hours = Array(repeating: Int64(0), count: 24)
        var days: [String: Int64] = [:]
        var earliest: String?
        func inRange(_ day: String) -> Bool {
            guard let range else { return true }
            return day >= range.0 && day <= range.1
        }
        func weight(_ days: [String: DayStats], _ ms: Int64, _ plays: Int) -> (Int64, Int) {
            guard range != nil else { return (ms, plays) }
            var total: (Int64, Int) = (0, 0)
            for (day, stats) in days where inRange(day) {
                total.0 += stats.ms
                total.1 += stats.plays
            }
            return total
        }
        for bucket in buckets {
            for (key, entry) in bucket.tracks {
                if tracks[key] == nil { tracks[key] = entry } else { tracks[key]!.absorb(entry) }
            }
            for entry in bucket.artists.values {
                let lead = primaryArtist(entry.name) ?? entry.name
                var copy = entry
                copy.name = lead
                let key = lead.lowercased()
                if artists[key] == nil { artists[key] = copy } else { artists[key]!.absorb(copy) }
            }
            for entry in bucket.albums.values {
                let key = albumKey(entry.id, entry.name, entry.sub ?? "")
                if albums[key] == nil { albums[key] = entry } else { albums[key]!.absorb(entry) }
            }
            // A day's own hours aren't kept: the shape of the day is the month's.
            if range == nil || bucket.days.keys.contains(where: { inRange(dayOf(bucket.month, $0)) }) {
                for (hour, ms) in bucket.hours.enumerated() where hour < 24 { hours[hour] += ms }
            }
            for (day, ms) in bucket.days {
                let date = dayOf(bucket.month, day)
                if inRange(date) { days[date, default: 0] += ms }
            }
            if earliest == nil || bucket.month < earliest! { earliest = bucket.month }
        }

        let songs = tracks.values.compactMap { entry -> RankedSong? in
            let (ms, plays) = weight(entry.days, entry.ms, entry.plays)
            guard ms > 0 || plays > 0 else { return nil }
            let song = Song(videoId: entry.id, title: entry.title, artist: entry.artist, album: entry.album,
                            thumbnailURL: entry.art.flatMap(URL.init(string:)), artistId: entry.artistId, albumId: entry.albumId)
            return RankedSong(song: song, ms: ms, plays: plays)
        }.sorted { ($0.ms, $0.plays, $1.song.title) > ($1.ms, $1.plays, $0.song.title) }

        func ranked(_ entries: [String: ListenName]) -> [RankedEntry] {
            entries.values.compactMap { entry -> RankedEntry? in
                let (ms, plays) = weight(entry.days, entry.ms, entry.plays)
                guard ms > 0 || plays > 0 else { return nil }
                return RankedEntry(title: entry.name, subtitle: entry.sub, artworkURL: entry.art.flatMap(URL.init(string:)),
                                   browseId: entry.id, ms: ms, plays: plays)
            }.sorted { ($0.ms, $0.plays, $1.title) > ($1.ms, $1.plays, $0.title) }
        }

        let busiest = days.max { ($0.value, $1.key) < ($1.value, $0.key) }
        return ReplaySummary(
            period: period,
            totalMs: songs.reduce(0) { $0 + $1.ms },
            totalPlays: songs.reduce(0) { $0 + $1.plays },
            songs: songs,
            artists: ranked(artists),
            albums: ranked(albums),
            hourOfDay: hours,
            busiestDay: busiest.flatMap { $0.value > 0 ? $0.key : nil },
            busiestDayMs: busiest?.value ?? 0,
            distinctSongs: songs.count,
            distinctArtists: ranked(artists).count,
            distinctAlbums: ranked(albums).count,
            since: earliest
        )
    }

    private static func dayOf(_ month: String, _ day: String) -> String {
        month + "-" + (day.count == 1 ? "0" + day : day)
    }
}

/// Turns the player's ticking into the numbers ListeningStats keeps
/// (ListeningRecorder): wall-clock time between ticks while audio plays,
/// capped so an hour paused never arrives as an hour of listening; a play
/// counted once, at half the track or four minutes, never under thirty seconds.
final class ListeningRecorder {
    static let shared = ListeningRecorder(stats: .shared)

    static let maxStepMs: Int64 = 5_000
    static let playFloorMs: Int64 = 30_000
    static let playCeilingMs: Int64 = 240_000
    static let flushEvery = 20

    private let stats: ListeningStats
    private var currentId: String?
    private var lastSampleAt: Date = .distantPast
    private var playedThisTrack: Int64 = 0
    private var playCounted = false
    private var samplesSinceFlush = 0

    init(stats: ListeningStats) {
        self.stats = stats
    }

    func onSample(_ song: Song, durationMs: Int64, now: Date = Date()) {
        if song.videoId != currentId {
            // A new track anchors the clock and contributes nothing yet.
            currentId = song.videoId
            lastSampleAt = now
            playedThisTrack = 0
            playCounted = false
            return
        }
        let step = min(max(Int64(now.timeIntervalSince(lastSampleAt) * 1000), 0), Self.maxStepMs)
        lastSampleAt = now
        guard step > 0 else { return }
        playedThisTrack += step
        let length = durationMs > 0 ? durationMs : Int64((song.durationSeconds ?? 0) * 1000)
        let threshold = length > 0 ? max(min(length / 2, Self.playCeilingMs), Self.playFloorMs) : Self.playFloorMs
        let counts = !playCounted && playedThisTrack >= threshold
        if counts { playCounted = true }
        stats.record(song, playedMs: step, countsAsPlay: counts, at: now)
        samplesSinceFlush += 1
        if samplesSinceFlush >= Self.flushEvery {
            samplesSinceFlush = 0
            stats.flush()
        }
    }

    /// Paused, stopped or moved on: the next tick anchors rather than counts.
    func onStopped() {
        currentId = nil
        playedThisTrack = 0
        playCounted = false
        samplesSinceFlush = 0
        stats.flush()
    }
}
