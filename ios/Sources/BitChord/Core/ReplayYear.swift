import Foundation

/// One month's top song (ReplayMonthTop), `month` as `yyyy-MM`.
struct ReplayMonthTop: Equatable {
    var month: String
    var song: RankedSong
}

/// A calendar year, for the Replay year story (ReplayYearData).
struct ReplayYearData: Equatable {
    var year: Int
    var summary: ReplaySummary
    /// Milliseconds listened per day, keyed `yyyy-MM-dd`. Days with nothing are absent.
    var dayMs: [String: Int64]
    /// Each month's top song, oldest month first. Months with nothing are absent.
    var monthTops: [ReplayMonthTop]
    /// The song played most on the busiest day, when the months kept per-day counts.
    var busiestDaySong: Song?
}

extension ReplaySummary {
    var minutes: Int64 { totalMs / 60_000 }
    var hours: Int64 { totalMs / 3_600_000 }
}

extension ListeningStats {
    /// The whole of `year`, January to December (ListeningStats.year): the
    /// story is about a calendar year, whatever "this year" means today.
    func year(_ year: Int) -> ReplayYearData {
        flush()
        let prefix = String(format: "%04d-", year)
        let buckets = months().filter { $0.hasPrefix(prefix) }.compactMap(readMonth)
        var data = Self.yearData(year, buckets: buckets)
        data.summary = Self.enrich(data.summary, facts: .shared)
        return data
    }

    /// The year from its months' buckets, without asking anything.
    static func yearData(_ year: Int, buckets: [ListenBucket]) -> ReplayYearData {
        let range = (String(format: "%04d-01-01", year), String(format: "%04d-12-31", year))
        let summary = merge(buckets, period: .thisYear, range: range)
        var dayMs: [String: Int64] = [:]
        var monthTops: [ReplayMonthTop] = []
        for bucket in buckets.sorted(by: { $0.month < $1.month }) {
            for (day, ms) in bucket.days {
                let date = bucket.month + "-" + (day.count == 1 ? "0" + day : day)
                dayMs[date, default: 0] += ms
            }
            // A month on its own, for its top song only, ranked by the same merge.
            if let top = merge([bucket], period: .thisYear, range: range).songs.first {
                monthTops.append(ReplayMonthTop(month: bucket.month, song: top))
            }
        }
        // The track whose day entry for the busiest date is biggest.
        var busiestDaySong: Song?
        if let date = summary.busiestDay {
            let month = String(date.prefix(7))
            var totals: [String: Int64] = [:]
            for bucket in buckets where bucket.month == month {
                for (id, track) in bucket.tracks {
                    if let ms = track.days[date]?.ms, ms > 0 { totals[id, default: 0] += ms }
                }
            }
            if let best = totals.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key {
                busiestDaySong = summary.songs.first { $0.song.videoId == best }?.song
            }
        }
        return ReplayYearData(year: year, summary: summary, dayMs: dayMs, monthTops: monthTops,
                              busiestDaySong: busiestDaySong)
    }
}

/// The cards of the Replay year story, in the order they are told (YearSlide).
enum YearSlide: Int, CaseIterable, Identifiable {
    case opener, minutes, busiestDay, clock, genres, artistReveal, topArtists
    case songReveal, topSongs, albums, months, discovery, summary

    var id: Int { rawValue }

    /// How far into the card its big moment lands, in ms.
    var revealAtMs: Int {
        switch self {
        case .artistReveal: return 3_400
        case .songReveal: return 3_000
        case .opener: return 1_200
        default: return 1_600
        }
    }

    /// Where the card's palette is turned on the colour wheel.
    var hue: Double {
        [0, 40, 75, 120, 160, 205, 235, 270, 300, 330, 20, 100, 180][rawValue]
    }
}

/// What the clock dial says about when someone listens.
enum ListeningPersonality: Equatable { case nightOwl, earlyBird, goldenHour, daytime, allDay }

/// Everything the year story draws, worked out once when it opens (ReplayYear).
/// Each card's song is chosen here so the whole run is planned together: the
/// number-one song is kept back for its own reveal, and neighbouring cards
/// aren't scored by the same track.
struct ReplayYear: Equatable {
    /// How far down the chart counts as a top song, kept for the cards about them.
    static let topReserved = 5

    let data: ReplayYearData
    let personality: ListeningPersonality?
    let slides: [YearSlide]
    /// Each card's song, or nil for one with nothing fitting to play.
    let clips: [YearSlide: Song]

    var year: Int { data.year }

    init(_ data: ReplayYearData, genresFor: (String) -> [String] = { ArtistFacts.shared.genres(for: $0) }) {
        self.data = data
        let summary = data.summary
        let personality = Self.personality(summary.hourOfDay)
        self.personality = personality
        let slides = YearSlide.allCases.filter { slide in
            switch slide {
            case .busiestDay: return summary.busiestDay != nil && summary.busiestDayMs > 0
            case .clock: return personality != nil
            case .genres: return !summary.genres.isEmpty
            case .artistReveal: return !summary.artists.isEmpty
            case .topArtists: return summary.artists.count >= 3
            case .topSongs: return summary.songs.count >= 3
            case .albums: return summary.albums.count >= 3
            case .months: return data.monthTops.count >= 2
            default: return true
            }
        }
        self.slides = slides
        self.clips = Self.planClips(data, slides: slides, genresFor: genresFor)
    }

    /// The top five songs belong to the cards about them; every other card
    /// plays something from further down the year, each a different song.
    private static func planClips(_ data: ReplayYearData, slides: [YearSlide],
                                  genresFor: (String) -> [String]) -> [YearSlide: Song] {
        let summary = data.summary
        let songs = summary.songs
        let first = songs.first?.song
        let top = Set(songs.prefix(topReserved).map { $0.song.videoId })
        var used = Set<String>()
        if let first { used.insert(first.videoId) }

        func claim(_ song: Song?) -> Song? {
            if let song { used.insert(song.videoId) }
            return song
        }
        // An artist whose only song is already taken still gets it, rather than silence.
        func by(_ artist: String?) -> Song? {
            guard let artist else { return nil }
            return topSong(by: artist, in: songs, avoiding: used) ?? topSong(by: artist, in: songs, avoiding: [])
        }

        let artistReveal = claim(by(summary.artists.first?.title))
        let topArtists = claim(by(summary.artists.count > 1 ? summary.artists[1].title : nil))
        let topSongs = claim(songs.dropFirst().prefix(topReserved - 1).first { !used.contains($0.song.videoId) }?.song)

        let rest = songs.dropFirst(topReserved).map(\.song)
            + songs.dropFirst().prefix(topReserved - 1).reversed().map(\.song)
        func free(_ song: Song?) -> Song? {
            guard let song, !used.contains(song.videoId), !top.contains(song.videoId) else { return nil }
            return song
        }
        func next() -> Song? { claim(rest.first { !used.contains($0.videoId) }) }
        func prefer(_ song: Song?) -> Song? { claim(free(song)) ?? next() }

        let genreArtist: String? = summary.genres.first.flatMap { genre in
            summary.artists.first { genresFor($0.title).contains(genre.title) }?.title
        }
        let topAlbum = summary.albums.first?.title
        func byOutsideTop(_ artist: String?) -> Song? {
            guard let artist else { return nil }
            return topSong(by: artist, in: songs, avoiding: used.union(top))
        }

        var planned: [YearSlide: Song?] = [
            .songReveal: first, .summary: first,
            .artistReveal: artistReveal, .topArtists: topArtists, .topSongs: topSongs,
        ]
        if slides.contains(.busiestDay) { planned[.busiestDay] = prefer(data.busiestDaySong) }
        if slides.contains(.genres) { planned[.genres] = prefer(byOutsideTop(genreArtist)) }
        if slides.contains(.albums) {
            planned[.albums] = prefer(songs.first { $0.song.album == topAlbum && free($0.song) != nil }?.song)
        }
        if slides.contains(.months) {
            planned[.months] = prefer(data.monthTops.reversed().first { free($0.song.song) != nil }?.song.song)
        }
        for slide in slides where planned[slide] == nil { planned[slide] = next() }

        var clips: [YearSlide: Song] = [:]
        for slide in slides {
            if let song = planned[slide] ?? nil { clips[slide] = song }
        }
        return clips
    }

    /// Which year's story the button opens on `today`, or nil: only in December.
    static func yearShown(_ today: Date, calendar: Calendar = .current) -> Int? {
        let parts = calendar.dateComponents([.year, .month], from: today)
        guard parts.month == 12, let year = parts.year else { return nil }
        return year
    }

    /// The song most played by `artist`, matched on each song's lead credit.
    static func topSong(by artist: String, in songs: [RankedSong], avoiding: Set<String>) -> Song? {
        let want = artist.trimmingCharacters(in: .whitespaces).lowercased()
        return songs.first { ranked in
            !avoiding.contains(ranked.song.videoId)
                && (ListeningStats.primaryArtist(ranked.song.artist) ?? ranked.song.artist)
                    .trimmingCharacters(in: .whitespaces).lowercased() == want
        }?.song
    }

    /// A label only when a stretch of the day clearly leads; nil with nothing heard.
    static func personality(_ hours: [Int64]) -> ListeningPersonality? {
        let total = Double(hours.reduce(0, +))
        guard total > 0 else { return nil }
        func share(_ range: ClosedRange<Int>) -> Double {
            Double(range.reduce(Int64(0)) { $0 + (hours.indices.contains($1) ? hours[$1] : 0) }) / total
        }
        let night = share(22...23) + share(0...3)
        let morning = share(5...9)
        let evening = share(17...21)
        let daytime = share(10...16)
        if night >= 0.30 { return .nightOwl }
        if morning >= 0.30 { return .earlyBird }
        if evening >= 0.40 { return .goldenHour }
        if daytime >= 0.50 { return .daytime }
        return .allDay
    }
}
