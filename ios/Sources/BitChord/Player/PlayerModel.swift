import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// Playback, the queue, and everything the system shows about them
/// (lock screen, Control Center, AirPlay, headphone buttons).
@MainActor
final class PlayerModel: ObservableObject {
    static let shared = PlayerModel()

    enum RepeatMode { case off, all, one }
    enum LyricsState { case idle, loading, loaded, empty }
    /// Where each source stands for the track playing (LyricsProviderState).
    enum LyricsProviderState { case notFetched, fetching, found, notFound }

    @Published private(set) var queue: [Song] = [] { didSet { markPlaying() } }
    @Published private(set) var index = 0 { didSet { markPlaying() } }
    @Published private(set) var isPlaying = false { didSet { markPlaying() } }

    /// Tells the list rows, and only them, what they show.
    private func markPlaying() {
        let mark = PlayingMark.shared
        let id = current?.videoId
        if mark.videoId != id { mark.videoId = id }
        if mark.playing != isPlaying { mark.playing = isPlaying }
    }
    @Published private(set) var isLoading = false
    /// Where the song is, in seconds. It moves four times a second, so it
    /// publishes on `PlaybackProgress` rather than on the model: every row
    /// and page watching the model would otherwise redraw with it.
    var position: Double {
        get { PlaybackProgress.shared.position }
        set { PlaybackProgress.shared.position = newValue }
    }
    @Published private(set) var duration: Double = 0
    @Published private(set) var lyrics: [LyricLine] = []
    @Published private(set) var lyricsState: LyricsState = .idle
    /// Which database the lyrics came from.
    @Published private(set) var lyricsSource: LyricsSource?
    /// What each source answered for this track, for the provider chooser.
    @Published private(set) var lyricsProviders: [LyricsSource: LyricsProviderState] = [:]
    private var providerLines: [LyricsSource: [LyricLine]] = [:]
    private var providerTask: Task<Void, Never>?
    /// Translated lines by line id, while translation is on.
    @Published private(set) var translations: [Int: String] = [:]
    @Published private(set) var translating = false
    /// The lines in Latin letters by line id, once asked for (romanize).
    @Published private(set) var romanizations: [Int: String] = [:]
    @Published private(set) var romanizing = false
    /// The romanization under the lines in place of the translation; one at a time.
    @Published private(set) var showingRomanization = false

    /// What is drawn small under each line: the romanization or the translation.
    var lyricSubLines: [Int: String] { showingRomanization ? romanizations : translations }
    @Published var errorMessage: String?
    @Published var showNowPlaying = false
    @Published var repeatMode: RepeatMode = .off
    /// Where the current track comes from and in what quality.
    @Published private(set) var streamLabel: String?
    /// "Playing from …" over the player: the page, station or search it started from.
    @Published var playingFrom: String?
    /// Android's ∞: keep playing similar songs once the queue runs out.
    @Published var autoplay = true
    /// AutoPlay won't suggest a song already played or suggested this session.
    @Published var dontRepeatSuggestions = UserDefaults.standard.bool(forKey: "player.dontRepeatSuggestions") {
        didSet { UserDefaults.standard.set(dontRepeatSuggestions, forKey: "player.dontRepeatSuggestions") }
    }

    var current: Song? { queue.indices.contains(index) ? queue[index] : nil }

    var upNext: [(offset: Int, element: Song)] {
        guard index + 1 < queue.count else { return [] }
        return Array(queue.enumerated().dropFirst(index + 1)).map { (offset: $0.offset, element: $0.element) }
    }

    /// The player the queue is on. A crossfade hands the track running out to
    /// `outgoing` and starts the next one on a fresh player, which becomes this.
    private var player = AVPlayer()
    /// The clock a music video's picture follows.
    var clock: AVPlayer { player }
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var lastListenSample = Date.distantPast
    private var loadTask: Task<Void, Never>?
    /// The AutoPlay top-up in flight, and the track it was seeded for.
    private var autoplayTask: Task<Void, Never>?
    private var autoplaySeed: String?
    /// Queue entries AutoPlay added (Android's QueueTier.AUTOPLAY).
    private var autoplayIds: Set<String> = []
    /// What the listener put on the queue themselves (Play next, Add to queue).
    private var userQueuedIds: Set<String> = []
    /// Everything played or suggested this session, for "don't repeat".
    private var sessionSongHistory: [Song] = []
    private var radioRequest = 0
    /// The account's play report for the current track (Innertube.kt's stats pings).
    private var report: (videoId: String, cpn: String, tracking: InnerTube.PlaybackTracking?)?
    private var lyricsTask: Task<Void, Never>?
    private var translationTask: Task<Void, Never>?
    private var romanizationTask: Task<Void, Never>?
    private var lyricsSettingsObserver: NSObjectProtocol?
    private var artworkTask: Task<Void, Never>?
    /// The current artwork, once loaded (the player takes its colours from it).
    @Published private(set) var artworkImage: UIImage?
    private var triedClients: Set<String> = []
    private var currentStream: ResolvedStream?
    /// Why each stream that resolved still would not play, for the error message.
    private var playbackFailures: [String] = []
    private var failObserver: NSObjectProtocol?
    /// Set while Listen Together moves the player, so its own corrections
    /// are not taken for the listener's.
    var applyingParty = false
    /// Where and how a track should start: the party's, or the other
    /// version of the one playing, at the same moment of the music.
    private var partyStart: (videoId: String, at: Double, playing: Bool)?

    // MARK: Versions (MusicOnlyPlayback, the player menu's switch)

    /// Videos switched to by hand, which stay videos whatever the setting says.
    private var keptVideos: Set<String> = []
    /// Videos playing as themselves for now: no song was found for them.
    private var settledVideos: Set<String> = []
    /// Tracks whose other version was looked for and not found.
    @Published private(set) var missingVersions: Set<String> = []
    @Published private(set) var switchingVersion = false
    private var conversionTask: Task<Void, Never>?

    private init() {
        configureAudioSession()
        lyricsSettingsObserver = NotificationCenter.default.addObserver(
            forName: LyricsSettings.sourcesChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadLyrics() }
        }
        observePlayer()
        observeVolume()
        Task { @MainActor [weak self] in self?.seedTasteIfNeeded() }
        // Headphones in or out: normalisation may be off on the phone's speaker.
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.applyLoudness() } }
        }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            let type = (info?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            let options = (info?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0) }
            MainActor.assumeIsolated {
                if type == .ended, options?.contains(.shouldResume) == true { self?.resume() }
            }
        }
        setUpRemoteCommands()
        // Offline, a track that could not load waits; it loads as the network comes back.
        networkObserver = NotificationCenter.default.addObserver(
            forName: Connectivity.cameBack, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.networkCameBack() }
        }
    }

    // MARK: Queue

    func play(_ songs: [Song], startAt: Int = 0, source: String? = nil) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        guard songs.indices.contains(startAt) else { return }
        playingFrom = source
        resetAutoplay()
        resetMood()
        userQueuedIds = []
        shuffleEnabled = false
        unshuffledUpNext = nil
        queue = songs
        index = startAt
        loadCurrent()
    }

    func shuffle(_ songs: [Song], source: String? = nil) {
        play(songs.shuffled(), source: source)
        shuffleEnabled = true
        unshuffledUpNext = songs
    }

    /// A search hit or a shelf track (MainActivity.playRadio): the tapped song
    /// plays at once with what the listener queued after it, and AutoPlay
    /// builds the station on from there, so a slow radio never holds it up.
    func playRadio(_ song: Song, source: String? = nil) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        radioRequest += 1
        if source == SearchView.sourceLabel { learnTaste(.searched, song) }
        let upcoming = index + 1 <= queue.count
            ? queue[(index + 1)...].filter { userQueuedIds.contains($0.videoId) }
            : []
        play([song] + upcoming, source: source ?? song.title)
        userQueuedIds = Set(upcoming.map(\.videoId))
    }

    /// The station every song menu offers (MainActivity.startRadio): YouTube
    /// Music's radio for the song, loaded before the player is touched so a
    /// failed request leaves the current queue playing.
    func startRadio(from song: Song, source: String? = nil) {
        guard !refusedByHost else { return }
        radioRequest += 1
        let request = radioRequest
        let musicOnly = musicOnlyActive
        let taste = tasteRequest(seed: song, tail: [song])
        Task { [weak self] in
            let related = (try? await Self.loadAutoplayTracks(existing: [song], seedSong: song,
                                                               limit: Self.initialRadioTracks, musicOnly: musicOnly,
                                                               taste: taste)) ?? []
            guard let self, request == self.radioRequest else { return }
            guard !related.isEmpty else {
                Navigator.shared.show("Impossible de charger ces titres")
                return
            }
            self.resetAutoplay()
            self.playingFrom = source ?? song.title
            let station = self.withFavourites(related)
            if let current = self.current, current.videoId == song.videoId {
                // The song keeps playing where it is; only what follows changes.
                self.queue = [current] + station
                self.index = 0
                self.autoplayIds = Set(station.map(\.videoId))
            } else {
                self.queue = [song] + station
                self.index = 0
                self.autoplayIds = Set(station.map(\.videoId))
                self.loadCurrent()
            }
            self.localIntent()
        }
    }

    // MARK: Listen Together

    /// In a party the host has locked, nothing here moves the party; it says why.
    private var refusedByHost: Bool {
        guard !applyingParty, ListenTogether.shared.controlsLocked else { return false }
        Navigator.shared.show("Seul l'hôte peut contrôler la musique")
        return true
    }

    /// A change the listener made, for the party to follow.
    private func localIntent() {
        guard !applyingParty else { return }
        PartySync.shared.onLocalIntent()
    }

    /// The party's track, from its queue, at the party's position.
    func partyLoad(_ songs: [Song], index newIndex: Int, at seconds: Double, playing: Bool) {
        guard songs.indices.contains(newIndex) else { return }
        resetAutoplay()
        userQueuedIds = []
        shuffleEnabled = false
        unshuffledUpNext = nil
        queue = songs
        index = newIndex
        partyStart = (songs[newIndex].videoId, max(seconds, 0), playing)
        loadCurrent()
    }

    /// What follows the current track, as the party has it.
    func partyReplaceUpcoming(_ songs: [Song], autoplay ids: Set<String>) {
        guard queue.indices.contains(index) else { return }
        queue = Array(queue[...index]) + songs
        autoplayIds = ids
        userQueuedIds = userQueuedIds.intersection(songs.map(\.videoId))
    }

    func playNext(_ song: Song) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        guard current != nil else { return startRadio(from: song) }
        queue.insert(song, at: index + 1)
        userQueuedIds.insert(song.videoId)
    }

    func playNext(contentsOf songs: [Song]) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        guard !queue.isEmpty else { play(songs); return }
        queue.insert(contentsOf: songs, at: min(index + 1, queue.count))
        userQueuedIds.formUnion(songs.map(\.videoId))
    }

    /// To the end of what the listener queued, ahead of the playlist and AutoPlay (USER_QUEUE).
    func addToQueue(_ song: Song) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        guard current != nil else { return startRadio(from: song) }
        var at = index + 1
        while at < queue.count, userQueuedIds.contains(queue[at].videoId) { at += 1 }
        queue.insert(song, at: at)
        userQueuedIds.insert(song.videoId)
    }

    /// A song row swiped sideways (onSongSwipe): queued, or played next when
    /// the setting says swipes play next.
    func swipeQueue(_ song: Song) {
        if QueuePrefs.swipeToPlayNext {
            playNext(song)
            Navigator.shared.show("Lira ensuite")
        } else {
            addToQueue(song)
            Navigator.shared.show("Ajouté à la file")
        }
    }

    /// A queued row swiped toward the queue (QueueSwipeAction.QUEUE): it moves
    /// to the end of what the listener queued, or to its head when swipes play next.
    func requeue(at offset: Int) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        guard queue.indices.contains(offset), offset > index else { return }
        let song = queue.remove(at: offset)
        autoplayIds.remove(song.videoId)
        var at = index + 1
        if !QueuePrefs.swipeToPlayNext {
            while at < queue.count, userQueuedIds.contains(queue[at].videoId) { at += 1 }
        }
        queue.insert(song, at: at)
        userQueuedIds.insert(song.videoId)
    }

    /// Up to 25 tracks already played, above now playing (showQueueHistory).
    var history: [(offset: Int, element: Song)] {
        guard index > 0, index <= queue.count else { return [] }
        return (max(0, index - 25)..<index).map { ($0, queue[$0]) }
    }

    /// The queue's three groups (QueueTier): what the listener queued, what
    /// they chose to play, and what AutoPlay added.
    enum QueueTier { case user, context, autoplay }

    func tier(of song: Song) -> QueueTier {
        if userQueuedIds.contains(song.videoId) { return .user }
        if autoplayIds.contains(song.videoId) { return .autoplay }
        return .context
    }

    /// Reorders the entries at `offsets` (queue positions, one group's) among themselves.
    func move(_ offsets: [Int], from source: IndexSet, to destination: Int) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        guard offsets.allSatisfy(queue.indices.contains) else { return }
        var items = offsets.map { queue[$0] }
        let moving = source.sorted().compactMap { items.indices.contains($0) ? items[$0] : nil }
        for offset in source.sorted(by: >) where items.indices.contains(offset) { items.remove(at: offset) }
        let insertAt = min(max(destination - source.filter { $0 < destination }.count, 0), items.count)
        items.insert(contentsOf: moving, at: insertAt)
        for (slot, song) in zip(offsets, items) { queue[slot] = song }
    }

    /// Empties what the listener queued ("Effacer").
    func clearUserQueue() {
        guard !refusedByHost else { return }
        defer { localIntent() }
        guard index + 1 < queue.count else { return }
        let head = Array(queue[...index])
        let rest = queue[(index + 1)...].filter { !userQueuedIds.contains($0.videoId) }
        queue = head + rest
        userQueuedIds = []
    }

    func jump(to newIndex: Int) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        guard queue.indices.contains(newIndex) else { return }
        index = newIndex
        loadCurrent()
    }

    /// Reorders "Up next": offsets are positions in `upNext`, as a List hands them.
    func moveUpNext(from source: IndexSet, to destination: Int) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        let start = index + 1
        guard start <= queue.count else { return }
        var upcoming = Array(queue[start...])
        let moving = source.sorted().compactMap { upcoming.indices.contains($0) ? upcoming[$0] : nil }
        for offset in source.sorted(by: >) where upcoming.indices.contains(offset) { upcoming.remove(at: offset) }
        let insertAt = min(max(destination - source.filter { $0 < destination }.count, 0), upcoming.count)
        upcoming.insert(contentsOf: moving, at: insertAt)
        queue.replaceSubrange(start..., with: upcoming)
    }

    // MARK: Play reporting

    /// Tells YouTube Music the track started, so it lands in the account's history.
    private func startReport(for song: Song) {
        guard InnerTube.shared.session != nil, !LocalLibrary.isLocal(song.videoId) else { report = nil; return }
        let cpn = InnerTube.newCPN()
        report = (song.videoId, cpn, nil)
        Task { [weak self] in
            let tracking = await InnerTube.shared.playbackTracking(videoId: song.videoId)
            guard let self, self.report?.videoId == song.videoId, let tracking else { return }
            self.report?.tracking = tracking
            await InnerTube.shared.pingStats(tracking.playbackURL, cpn: cpn)
        }
    }

    /// How long the track was listened to, sent when it is left.
    private func finishReport() {
        guard let report, let watchtime = report.tracking?.watchtimeURL else { self.report = nil; return }
        let seconds = Int(position)
        self.report = nil
        guard seconds > 0 else { return }
        Task { await InnerTube.shared.pingStats(watchtime, cpn: report.cpn, watchedSeconds: seconds, final: true) }
    }

    /// Several entries out of the queue at once (QueueSelectionBar's Remove); never the one playing.
    func removeFromQueue(offsets: [Int]) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        for offset in Set(offsets).sorted(by: >) where queue.indices.contains(offset) && offset != index {
            learnTaste(.removed, queue[offset])
            queue.remove(at: offset)
            if offset < index { index -= 1 }
        }
    }

    func removeFromQueue(at offset: Int) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        guard queue.indices.contains(offset), offset != index else { return }
        learnTaste(.removed, queue[offset])
        queue.remove(at: offset)
        if offset < index { index -= 1 }
    }

    // MARK: Transport

    func togglePlay() {
        isPlaying ? pause() : resume()
    }

    func resume() {
        // A listener in a locked party starts and stops only this phone.
        if !applyingParty, ListenTogether.shared.controlsLocked { return PartySync.shared.lockedResume() }
        defer { localIntent() }
        guard current != nil else { return }
        if player.currentItem == nil {
            loadCurrent()
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
            outgoing?.play()
        }
    }

    func pause() {
        if !applyingParty, ListenTogether.shared.controlsLocked { PartySync.shared.locallyPaused = true }
        defer { localIntent() }
        player.pause()
        // Mid-crossfade the track running out stops with the one coming in.
        outgoing?.pause()
    }

    func next() {
        guard !refusedByHost else { return }
        defer { localIntent() }
        if index + 1 < queue.count {
            index += 1
            loadCurrent()
        } else if repeatMode == .all, !queue.isEmpty {
            index = 0
            loadCurrent()
        } else if autoplay, repeatMode != .all, current != nil {
            // End of the queue: nothing left to seed from, so AutoPlay forgets
            // its last seed and asks again (autoplayQueueNeedsRefresh).
            if autoplayTask == nil { autoplaySeed = nil }
            loadAutoplayForCurrentTrack()
            Task {
                await autoplayTask?.value
                if index + 1 < queue.count {
                    index += 1
                    loadCurrent()
                }
            }
        }
    }

    func previous() {
        guard !refusedByHost else { return }
        defer { localIntent() }
        if position > 3 || index == 0 {
            if position > 10 { noteReplay() }
            seek(to: 0)
        } else {
            // Going back is wanting the last one again, not turning this one down.
            tasteTrack?.backward = true
            index -= 1
            loadCurrent()
            if learning { noteReplay() }
        }
    }

    func seek(to seconds: Double) {
        guard !refusedByHost else { return }
        defer { localIntent() }
        // A seek is the listener's own: the fading track gets out of the way.
        endCrossfade()
        if seconds > 1, seconds < position - 5 { noteSeekBack() }
        position = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlayingInfo()
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    /// Shuffle as a mode (the queue's shuffle segment): on, what is still to
    /// come is shuffled; off, it goes back to the order it had, with anything
    /// added meanwhile kept after it.
    @Published private(set) var shuffleEnabled = false
    private var unshuffledUpNext: [Song]?

    func toggleShuffle() {
        guard !refusedByHost else { return }
        defer { localIntent() }
        if shuffleEnabled {
            if let original = unshuffledUpNext, index + 1 <= queue.count {
                var upcoming = Array(queue[(index + 1)...])
                var restored: [Song] = []
                for song in original {
                    if let at = upcoming.firstIndex(where: { $0.videoId == song.videoId }) {
                        restored.append(upcoming.remove(at: at))
                    }
                }
                queue = Array(queue[...index]) + restored + upcoming
            }
            unshuffledUpNext = nil
            shuffleEnabled = false
        } else {
            unshuffledUpNext = index + 1 <= queue.count ? Array(queue[(index + 1)...]) : []
            shuffleUpNext()
            shuffleEnabled = true
        }
    }

    func shuffleUpNext() {
        guard !refusedByHost else { return }
        defer { localIntent() }
        guard index + 1 < queue.count else { return }
        let head = Array(queue[...index])
        queue = head + queue[(index + 1)...].shuffled()
    }

    // MARK: Loading

    private func loadCurrent() {
        guard let song = current else { return }
        concludeTaste(before: song)
        // A skip, a new queue, anything but the crossfade's own handoff: the
        // track still fading out stops (CrossfadeController.onSkipRequested).
        if !crossfadeHandoff { endCrossfade() }
        // "Version musicale seule": a music video is heard as its song, and never starts as the video first.
        if wantsSong(song) {
            if let audio = Versions.cachedAudio(song.videoId) {
                if audio.videoId == song.videoId || audio.isVideo {
                    settledVideos.insert(song.videoId)
                } else {
                    replaceRow(index, with: audio)
                    return loadCurrent()
                }
            } else {
                holdForSong(song)
                return
            }
        }
        finishReport()
        startReport(for: song)
        loadTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        position = 0
        duration = song.durationSeconds ?? 0
        isLoading = true
        errorMessage = nil
        triedClients = []
        playbackFailures = []
        currentStream = nil
        streamLabel = nil
        artworkImage = nil
        LibraryStore.shared.recordPlay(song)
        updateNowPlayingInfo()
        loadArtwork(for: song)
        loadMotionArtwork(for: song)
        resolveLinks(for: song)
        loadLyrics(for: song)
        resolveAndPlay(song)
        loadAutoplayForCurrentTrack()
        convertUpNext()
    }

    /// Whether the music-only setting is in force: never in a party, where
    /// everyone hears the one cut.
    var musicOnlyActive: Bool {
        AppPrefs.preferMusicOnly && !ListenTogether.shared.inParty
    }

    /// Whether a music video shows its picture rather than its artwork.
    func showsPicture(_ song: Song) -> Bool {
        song.isVideo && (!musicOnlyActive || keptVideos.contains(song.videoId))
    }

    private func wantsSong(_ song: Song) -> Bool {
        musicOnlyActive && song.isVideo && !LocalLibrary.isLocal(song.videoId)
            && !keptVideos.contains(song.videoId) && !settledVideos.contains(song.videoId)
    }

    /// The video waits, loading, until its song is known (15 s at most);
    /// with none it plays as itself, its own audio without the picture.
    private func holdForSong(_ video: Song) {
        loadTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        position = 0
        isLoading = true
        errorMessage = nil
        updateNowPlayingInfo()
        conversionTask?.cancel()
        conversionTask = Task { [weak self] in
            let audio = await Self.withDeadline(15) { await Versions.audio(of: video) }
            guard let self, !Task.isCancelled, self.current?.videoId == video.videoId else { return }
            if audio == nil || audio?.videoId == video.videoId || audio?.isVideo == true {
                self.settledVideos.insert(video.videoId)
            } else if let audio {
                self.replaceRow(self.index, with: audio)
            }
            self.loadCurrent()
        }
    }

    /// The next row turned into its song ahead of time, so it starts as one.
    private func convertUpNext() {
        let next = index + 1
        guard musicOnlyActive, queue.indices.contains(next), wantsSong(queue[next]) else { return }
        let video = queue[next]
        Task { [weak self] in
            let audio = await Versions.audio(of: video)
            guard let self, audio.videoId != video.videoId, !audio.isVideo,
                  let at = self.queue.firstIndex(where: { $0.videoId == video.videoId }), at > self.index else { return }
            self.replaceRow(at, with: audio)
        }
    }

    /// `song` in the place of the row at `at`, keeping that row's place in the queue's tiers.
    private func replaceRow(_ at: Int, with song: Song) {
        guard queue.indices.contains(at) else { return }
        let old = queue[at].videoId
        queue[at] = song
        if userQueuedIds.remove(old) != nil { userQueuedIds.insert(song.videoId) }
        if autoplayIds.remove(old) != nil { autoplayIds.insert(song.videoId) }
    }

    /// The music-only setting changed: nothing decided under the old value stands.
    func musicOnlyChanged() {
        keptVideos = []
        settledVideos = []
        guard let song = current, wantsSong(song) else { return }
        switchVersion(automatic: true)
    }

    /// "Convertir en audio" / "Convertir en vidéo": the other cut of the
    /// track playing, at the same moment of the music. The track keeps
    /// playing while it is looked for.
    func switchVersion(automatic: Bool = false) {
        guard let song = current, !switchingVersion, !LocalLibrary.isLocal(song.videoId) else { return }
        if !automatic { guard !refusedByHost else { return } }
        let at = index
        switchingVersion = true
        Task { [weak self] in
            let target: Song?
            if song.isVideo {
                target = await Versions.audio(of: song)
            } else {
                target = await Versions.video(of: song)
            }
            guard let self else { return }
            self.switchingVersion = false
            guard self.index == at, self.current?.videoId == song.videoId else { return }
            guard let target, target.videoId != song.videoId, target.isVideo != song.isVideo else {
                self.missingVersions.insert(song.videoId)
                if song.isVideo { self.settledVideos.insert(song.videoId) }
                Navigator.shared.show(song.isVideo ? "Aucune version audio trouvée pour cette vidéo"
                                                   : "Aucune version vidéo trouvée pour ce titre")
                return
            }
            // The listener's own choice outranks the music-only setting.
            if target.isVideo { self.keptVideos.insert(target.videoId) } else { self.keptVideos.remove(song.videoId) }
            let ms = Int64(self.position * 1000)
            let mapped = Versions.timeMap(from: song.videoId, to: target.videoId).map { Double($0.map(ms)) / 1000 } ?? self.position
            self.partyStart = (target.videoId, mapped, self.isPlaying || self.isLoading)
            self.replaceRow(at, with: target)
            self.loadCurrent()
            self.localIntent()
        }
    }

    /// `work`, or nil once `seconds` have passed.
    nonisolated private static func withDeadline<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func resolveAndPlay(_ song: Song) {
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let stream = try await self.resolveStream(for: song)
                guard !Task.isCancelled, self.current?.videoId == song.videoId else { return }
                self.attach(stream)
            } catch {
                guard !Task.isCancelled, self.current?.videoId == song.videoId else { return }
                self.failedToPlay(([error.localizedDescription] + self.playbackFailures).joined(separator: "\n"))
            }
        }
    }

    /// The user's addons first (lossless when they have it), then YouTube.
    private func resolveStream(for song: Song) async throws -> ResolvedStream {
        // Found while the track before was running out (prefetchStream).
        if let ahead = prefetched, ahead.videoId == song.videoId, triedClients.isEmpty,
           Date().timeIntervalSince(ahead.at) < 600 {
            prefetched = nil
            return ahead.stream
        }
        // A file of the local music folder plays as it is.
        if LocalLibrary.isLocal(song.videoId) {
            guard let url = LocalMusic.shared.fileURL(for: song.videoId), FileManager.default.fileExists(atPath: url.path) else {
                throw NSError(domain: "BitChord", code: 404, userInfo: [NSLocalizedDescriptionKey: "Ce fichier n'est plus dans le dossier de musique locale."])
            }
            return ResolvedStream(url: url, headers: [:], isHLS: false, client: "Local", format: url.pathExtension.uppercased())
        }
        let addons = AddonStore.shared.active
        if addons.contains(where: { !triedClients.contains(AddonResolver.label($0)) }) {
            let (hit, failures) = await AddonResolver.resolve(song: song, addons: addons, excluding: triedClients)
            playbackFailures += failures
            if let hit { return hit }
            // None of them has it: don't ask them again for this track.
            for addon in addons { triedClients.insert(AddonResolver.label(addon)) }
        }
        let ceiling = AppPrefs.quality(metered: CanvasSettings.shared.metered).maxKbps
        return try await StreamResolver.resolve(videoId: song.videoId, excluding: triedClients, maxKbps: ceiling)
    }

    /// Stats for nerds: the stream playing, where it came from, and the
    /// gain normalisation puts on it.
    var nerdStats: String? {
        guard let stream = currentStream else { return nil }
        var parts = [stream.format, stream.client]
        if let db = stream.loudnessDb {
            let gain = AppPrefs.loudnessOn ? min(max(-db, -15), 0) : 0
            parts.append(String(format: "loudness %+.1f dB · gain %+.1f dB", db, gain))
        }
        return parts.joined(separator: " · ")
    }

    /// Loudness normalisation (loudnessGainMbFor): the track brought to
    /// YouTube's reference level, between -15 and +3 dB. AVPlayer cannot go
    /// past full volume, so a quiet track stays as it is.
    func applyLoudness() {
        playerGain = loudnessGain()
        player.volume = playerGain * fadeInGain
    }

    /// The level normalisation sets for the track on `player`, before any fade.
    private var playerGain: Float = 1

    private func loudnessGain() -> Float {
        let onSpeaker = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
        guard AppPrefs.loudnessOn, !(onSpeaker && AppPrefs.loudnessOffOnSpeakerOn),
              let db = currentStream?.loudnessDb else { return 1 }
        let gain = min(max(-db, -15), 3)
        return Float(min(1, pow(10, gain / 20)))
    }

    private func attach(_ stream: ResolvedStream, resumeAt: Double = 0) {
        currentStream = stream
        // Under the scrubber only an addon's source is named, as Android's
        // "Lossless": a YouTube or local track shows neither source nor bitrate.
        streamLabel = stream.client.hasPrefix("Addon ") ? "\(stream.format) · \(stream.client.dropFirst(6))" : nil
        triedClients.insert(stream.client)
        let asset = AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers])
        let item = AVPlayerItem(asset: asset)
        if stream.isHLS {
            // The HLS ladder is video; ask for its lightest rung, the audio is the same.
            item.preferredPeakBitRate = 200_000
            item.preferredMaximumResolution = CGSize(width: 256, height: 144)
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.itemDidFinish() }
        }
        let streamURL = stream.url
        itemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            let message = Self.describe(item.error)
            Task { @MainActor in
                if status == .failed { self?.streamFailed(message, url: streamURL) }
            }
        }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        // A URL can start fine and be refused later (HTTP 403 past the first range).
        failObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let message = Self.describe(error)
            MainActor.assumeIsolated { self?.streamFailed(message, url: streamURL) }
        }
        AudioEffects.shared.attach(to: item, asset: asset, isHLS: stream.isHLS) { [weak self, weak item] _, end in
            // A track fading out on the other player is no longer the queue's.
            guard let self, let item, self.player.currentItem === item else { return }
            self.silenceFound(endingAt: end)
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.replaceCurrentItem(with: item)
        applyLoudness()
        var startAt = resumeAt
        var autostart = true
        if let start = partyStart, start.videoId == current?.videoId {
            startAt = max(startAt, start.at)
            autostart = start.playing
        }
        partyStart = nil
        if startAt > 0.5 {
            position = startAt
            player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if autostart {
            player.play()
        } else {
            isLoading = false
        }
    }

    /// The error AVPlayer gives, with the underlying one (often the HTTP status).
    nonisolated private static func describe(_ error: Error?) -> String {
        guard let error = error as NSError? else { return "erreur inconnue" }
        var text = "\(error.localizedDescription) (\(error.domain) \(error.code))"
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += " ← \(underlying.domain) \(underlying.code)"
        }
        return text
    }

    private func streamFailed(_ message: String, url: URL) {
        // Both the status and the failure notification can fire for one item.
        guard let song = current, let stream = currentStream, stream.url == url else { return }
        currentStream = nil
        playbackFailures.append("\(stream.client) [\(stream.format)] : \(message)")
        // This client's URL would not play: try the next one before giving up.
        let resumeAt = position
        if triedClients.count < StreamResolver.clients.count + AddonStore.shared.active.count {
            loadTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let next = try await self.resolveStream(for: song)
                    guard !Task.isCancelled, self.current?.videoId == song.videoId else { return }
                    self.attach(next, resumeAt: resumeAt)
                } catch {
                    guard !Task.isCancelled, self.current?.videoId == song.videoId else { return }
                    self.failedToPlay(([error.localizedDescription] + self.playbackFailures).joined(separator: "\n"))
                }
            }
        } else {
            failedToPlay(playbackFailures.joined(separator: "\n"))
        }
    }

    /// Songs skipped in a row because they would not play. Past three the
    /// trouble is likely the connection, not the songs: the alert says so.
    private var unplayableStreak = 0

    /// A song that will not play gives way to the next, with a word, as
    /// Apple Music does; the alert and its details only when nothing is
    /// left to go to, the host holds the controls, or several failed in a row.
    private func failedToPlay(_ details: String) {
        isLoading = false
        // No network: skipping would run through the whole queue for nothing.
        if !Connectivity.shared.reachableNow {
            waitingForNetwork = true
            Navigator.shared.show("Pas de connexion : la lecture reprendra au retour du réseau")
            return
        }
        let somewhereToGo = index + 1 < queue.count || (repeatMode == .all && queue.count > 1) || autoplay
        let canSkip = applyingParty || !ListenTogether.shared.controlsLocked
        if somewhereToGo && canSkip && unplayableStreak < 3 {
            unplayableStreak += 1
            Navigator.shared.show("Titre illisible, passage au suivant")
            next()
        } else {
            unplayableStreak = 0
            errorMessage = "Lecture impossible.\n\(details)"
        }
    }

    /// Set while a track waits for the network to load.
    private var waitingForNetwork = false
    private var networkObserver: NSObjectProtocol?

    private func networkCameBack() {
        guard waitingForNetwork else { return }
        waitingForNetwork = false
        errorMessage = nil
        loadCurrent()
    }

    /// "Ignorer les silences": a quiet second is jumped over, and quiet up to
    /// the end of the track ends it. Not in a party, which plays as one.
    private func silenceFound(endingAt end: Double) {
        guard AudioEffects.shared.skipSilence, player.currentItem != nil, !ListenTogether.shared.inParty else { return }
        let target = end + 0.25
        if duration > 0, target >= duration - 0.5 {
            itemDidFinish()
        } else if target > livePosition {
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func itemDidFinish() {
        // In a party only the host moves on; everyone else follows it.
        if ListenTogether.shared.inParty && !ListenTogether.shared.isHost { return }
        if repeatMode == .one {
            noteLoop()
            seek(to: 0)
            player.play()
        } else {
            tasteTrack?.ended = true
            next()
        }
    }

    // MARK: Taste ("Recommandations personnalisées", TasteProfile)

    /// The track being learned from: how long it has been heard, and what was
    /// done with it. Each signal counts once a track.
    private struct TasteTrack {
        var song: Song
        var heard: Double = 0
        var ended = false
        var replayed = false
        var seekedBack = false
        var louder = false
        /// Left for the track before it (Previous).
        var backward = false
    }
    private var tasteTrack: TasteTrack?
    /// Tracks skipped one after another; three and the station changes mood.
    private var skipStreak: [Song] = []
    /// The artists of those skips: the station leans away from them for the session.
    private var moodAvoid: Set<String> = []
    private var volumeObservation: NSKeyValueObservation?
    private var lastVolume: Float = 0
    /// The last track heard through this session: the station starts again
    /// from it when the mood changes, not from the track being skipped.
    private var lastCompleted: Song?
    /// Set by a mood change, for the next AutoPlay batch.
    private var moodSeed: Song?
    /// Station tracks queued since the last favourite slipped in.
    private var sinceFavourite = 0
    /// Replay's most played, for the favourites (read with the seeding).
    private var replayTop: [Song] = []

    /// Starts the profile from the stars and Replay, once, and keeps Replay's
    /// most played at hand for the favourites.
    func seedTasteIfNeeded() {
        guard TasteSettings.enabled else { return }
        let liked = LibraryStore.shared.liked
        Task { [weak self] in
            let played = await Task.detached(priority: .utility) {
                ListeningStats.shared.summary(.allTime).songs.prefix(200).map { (song: $0.song, plays: $0.plays) }
            }.value
            TasteProfile.shared.seedIfNeeded(liked: liked, played: played)
            self?.replayTop = played.prefix(120).map(\.song)
        }
    }

    /// Learning stays off in a party: what plays there is not only the listener's.
    private var learning: Bool { TasteSettings.enabled && !ListenTogether.shared.inParty }

    func learnTaste(_ signal: TasteSignal, _ song: Song) {
        guard learning else { return }
        TasteProfile.shared.learn(signal, song: song, context: signal.isListening ? listeningContext : nil)
    }

    var listeningContext: ListeningContext {
        ListeningContext.at(Date(), route: Self.currentRoute())
    }

    private static func currentRoute() -> ListeningRoute {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType else { return .other }
        switch port {
        case .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: return .headphones
        case .builtInSpeaker, .builtInReceiver, .airPlay: return .speaker
        case .carAudio: return .car
        default: return .other
        }
    }

    /// What the station is asked for, while the option is on.
    /// `tail`: what the batch will follow (the queue's end unless said).
    private func tasteRequest(seed: Song, tail: [Song]? = nil) -> TasteRequest? {
        guard learning else { return nil }
        return TasteRequest(context: listeningContext, avoidArtists: moodAvoid, seedTitle: seed.title, seedArtist: seed.artist,
                            recent: tail ?? Array(queue.suffix(2)))
    }

    /// Where the favourites, the mixes and a change of direction are drawn from.
    var tastePool: [Song] { LibraryStore.shared.liked + replayTop }

    /// Whether two tracks share an artist: never back to back.
    private static func sameArtist(_ a: Song?, _ b: Song?) -> Bool {
        guard let a, let b else { return false }
        return !Set(TasteProfile.artistKeys(a)).isDisjoint(with: TasteProfile.artistKeys(b))
    }

    /// The track that stops, judged as it stops: heard through, or skipped
    /// early or late. Another cut of the same recording (the music-only
    /// switch, a retry) is still the same listen.
    private func concludeTaste(before song: Song) {
        if var track = tasteTrack, !track.ended, QueueBuilder.isSameRecording(track.song, song) {
            track.song = song
            tasteTrack = track
            return
        }
        let finished = tasteTrack
        tasteTrack = TasteTrack(song: song)
        guard let finished, learning else { return }
        let length = duration > 0 ? duration : (finished.song.durationSeconds ?? 0)
        let heard = finished.heard
        let signal: TasteSignal?
        if finished.ended || (length > 0 && heard >= length * 0.9) {
            signal = .completed
        } else if heard < 1 {
            // Never really started (a failed load, a fast flick through): says nothing.
            signal = nil
        } else if heard < 10 {
            signal = .skippedEarly
        } else if heard < 30 {
            signal = .skippedLate
        } else if length > 0 && heard >= length * 0.6 {
            signal = .completed
        } else {
            signal = nil
        }
        if finished.backward, signal != .completed { return }
        if let signal { learnTaste(signal, finished.song) }
        switch signal {
        case .skippedEarly?, .skippedLate?: skipStreak.append(finished.song)
        case .completed?:
            skipStreak = []
            lastCompleted = finished.song
        default: break
        }
        if skipStreak.count >= 3 { changeMood() }
    }

    /// Three skips in a row: those artists are set aside for the session and
    /// what the station had queued is asked for again, in the new mood.
    private func changeMood() {
        let skipped = skipStreak
        skipStreak = []
        for song in skipped { moodAvoid.formUnion(TasteProfile.artistKeys(song)) }
        guard autoplay, index + 1 < queue.count else { return }
        let upcoming = Array(queue[(index + 1)...])
        let dropped = upcoming.filter { autoplayIds.contains($0.videoId) }
        guard !dropped.isEmpty else { return }
        queue = Array(queue[...index]) + upcoming.filter { !autoplayIds.contains($0.videoId) }
        autoplayIds.subtract(dropped.map(\.videoId))
        autoplayTask?.cancel()
        autoplayTask = nil
        autoplaySeed = nil
        // A real turn: another of the listener's taste groups, picked by a
        // draw on how each has fared (TasteRanker.newDirection).
        let ranker = TasteRanker(state: TasteProfile.shared.snapshot(), now: Date().timeIntervalSince1970,
                                 context: listeningContext, discovery: TasteSettings.discovery,
                                 avoidArtists: moodAvoid, genres: { ArtistFacts.shared.genres(for: $0) })
        if learning, let turn = ranker.newDirection(pool: tastePool, skipped: skipped) {
            moodAvoid.formUnion(turn.avoid)
            moodSeed = turn.seed
            TasteProfile.shared.noteReason("Nouvelle direction : \(turn.label)", for: turn.seed.videoId)
            queue.insert(turn.seed, at: index + 1)
            autoplayIds.insert(turn.seed.videoId)
            Navigator.shared.show("On change d'ambiance : \(turn.label)")
            return
        }
        // From the last track heard through, not from one of those skipped.
        if let lastCompleted, !skipped.contains(where: { QueueBuilder.isSameRecording($0, lastCompleted) }) {
            moodSeed = lastCompleted
        }
        Navigator.shared.show("On change d'ambiance")
    }

    private func resetMood() {
        skipStreak = []
        moodAvoid = []
        moodSeed = nil
        sinceFavourite = 0
    }

    /// One of the listener's favourites that fits next to `station`, if the
    /// slider asks for one now.
    private func favourites(near station: [Song]) -> [Song] {
        guard learning else { return [] }
        let ranker = TasteRanker(state: TasteProfile.shared.snapshot(), now: Date().timeIntervalSince1970,
                                 context: listeningContext, discovery: TasteSettings.discovery,
                                 avoidArtists: moodAvoid, genres: { ArtistFacts.shared.genres(for: $0) })
        return ranker.favourites(tastePool, near: station + [current].compactMap { $0 },
                                 excluding: queue + sessionSongHistory)
    }

    private static let favouriteReason = "Un de vos favoris, proche de ce qui passe"

    /// A first batch with a favourite every few tracks (the explicit station).
    private func withFavourites(_ batch: [Song]) -> [Song] {
        guard let interval = TasteRanker.favouriteInterval(discovery: TasteSettings.discovery), learning,
              batch.count >= interval else { return batch }
        var picks = favourites(near: batch).filter { pick in !batch.contains { QueueBuilder.isSameRecording($0, pick) } }
        guard !picks.isEmpty else { return batch }
        var out: [Song] = []
        var due = false
        for (i, song) in batch.enumerated() {
            out.append(song)
            if (i + 1) % interval == 0 { due = true }
            // Slipped in where neither neighbour is by its artist, else at the next gap.
            let next = i + 1 < batch.count ? batch[i + 1] : nil
            if due, let index = picks.firstIndex(where: { !Self.sameArtist(song, $0) && !Self.sameArtist(next, $0) }) {
                let pick = picks.remove(at: index)
                TasteProfile.shared.noteReason(Self.favouriteReason, for: pick.videoId)
                out.append(pick)
                due = false
            }
        }
        return out
    }

    /// AutoPlay's top-ups, a track or two at a time: a favourite once enough
    /// station tracks have gone by.
    private func favouriteForTopUp(after fresh: [Song]) -> Song? {
        guard let interval = TasteRanker.favouriteInterval(discovery: TasteSettings.discovery), learning,
              !fresh.isEmpty else { return nil }
        sinceFavourite += fresh.count
        guard sinceFavourite >= interval,
              let pick = favourites(near: fresh).first(where: { !Self.sameArtist(fresh.last, $0) }) else { return nil }
        sinceFavourite = 0
        TasteProfile.shared.noteReason(Self.favouriteReason, for: pick.videoId)
        return pick
    }

    private func noteReplay() {
        guard let track = tasteTrack, !track.replayed else { return }
        tasteTrack?.replayed = true
        learnTaste(.replayed, track.song)
    }

    /// Repeat-one came round: one more listen, and a replay the first time.
    private func noteLoop() {
        guard let track = tasteTrack else { return }
        learnTaste(.completed, track.song)
        tasteTrack?.heard = 0
        noteReplay()
    }

    private func noteSeekBack() {
        guard let track = tasteTrack, !track.seekedBack else { return }
        tasteTrack?.seekedBack = true
        learnTaste(.seekedBack, track.song)
    }

    /// Turned up while it plays: a little in its favour, once a track.
    private func observeVolume() {
        let session = AVAudioSession.sharedInstance()
        lastVolume = session.outputVolume
        volumeObservation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let volume = change.newValue else { return }
            Task { @MainActor in self?.volumeChanged(volume) }
        }
    }

    private func volumeChanged(_ volume: Float) {
        defer { lastVolume = volume }
        guard volume > lastVolume + 0.01, isPlaying, let track = tasteTrack, !track.louder else { return }
        tasteTrack?.louder = true
        learnTaste(.louder, track.song)
    }

    // MARK: AutoPlay (Autoplay.kt, PlaybackService.loadAutoplayForCurrentTrack)

    /// Most AutoPlay-suggested tracks kept queued ahead of the current one.
    static let maxQueuedAutoplay = 10
    /// The explicit station's first batch.
    static let initialRadioTracks = 24

    /// Loads and de-duplicates one AutoPlay batch off the seed's radio. A
    /// music video plays on with music videos, as YouTube Music does, unless
    /// "Version musicale seule" would only convert them again (`musicOnly`).
    nonisolated static func loadAutoplayTracks(existing: [Song], seedSong: Song, limit: Int,
                                               musicOnly: Bool, taste: TasteRequest? = nil) async throws -> [Song] {
        let videos = seedSong.isVideo && !musicOnly
        var related = try await InnerTube.shared.radio(videoId: seedSong.videoId, preferVideo: videos)
        // "Recommandations personnalisées": the same station, in the listener's order.
        if let taste { related = TasteProfile.shared.rerank(related, taste) }
        return QueueBuilder.extend(existing, related, limit: limit, preferVideos: videos)
    }

    private func resetAutoplay() {
        autoplayTask?.cancel()
        autoplayTask = nil
        autoplaySeed = nil
        autoplayIds = []
    }

    private func autoplayStillFor(_ song: Song) -> Bool {
        autoplay && repeatMode != .all && current?.videoId == song.videoId
    }

    private var queuedAutoplay: Int {
        guard index + 1 < queue.count else { return 0 }
        return queue[(index + 1)...].filter { autoplayIds.contains($0.videoId) }.count
    }

    /// Tops the queue back up to ten AutoPlay tracks ahead of the current one,
    /// on every track change, so a played suggestion is replaced by a new one
    /// at the end rather than everything arriving in one burst.
    private func loadAutoplayForCurrentTrack() {
        guard autoplay, repeatMode != .all, let current, !LocalLibrary.isLocal(current.videoId) else { return }
        // In a party one device supplies AutoPlay for everyone.
        let party = ListenTogether.shared
        if party.inParty && (party.you?.memberId == nil || party.autoplaySupplierId != party.you?.memberId) { return }
        if dontRepeatSuggestions { sessionSongHistory.append(current) }
        let needed = Self.maxQueuedAutoplay - queuedAutoplay
        if needed <= 0 { return }
        if autoplaySeed == current.videoId { return }
        autoplaySeed = current.videoId
        autoplayTask?.cancel()
        autoplayTask = Task { [weak self] in
            defer { if let self, self.autoplaySeed == current.videoId { self.autoplayTask = nil } }
            var remaining = needed
            var emptyRefreshesRemaining = 1
            // Which song seeds the radio: this one first, then, when its radio
            // has nothing new left, the songs before it, one further back each time.
            var seedBack = 0
            while !Task.isCancelled {
                guard let model = self, model.autoplayStillFor(current) else { return }
                let existing = model.queue + (model.dontRepeatSuggestions ? model.sessionSongHistory : [])
                let at = model.index - seedBack
                let seedSong = model.moodSeed ?? (seedBack == 0 || at < 0 ? current : model.queue[at])
                let resolved = (try? await Self.loadAutoplayTracks(existing: existing, seedSong: seedSong, limit: remaining,
                                                                   musicOnly: model.musicOnlyActive,
                                                                   taste: model.tasteRequest(seed: seedSong))) ?? []
                guard !Task.isCancelled, let latest = self, latest.autoplayStillFor(current) else { return }
                // The mood's new seed is used once; after it, the usual seeds.
                latest.moodSeed = nil
                if !resolved.isEmpty {
                    // The queue may have changed while the request was out.
                    let room = Self.maxQueuedAutoplay - latest.queuedAutoplay
                    let fresh = resolved
                        .filter { song in !latest.queue.contains { QueueBuilder.isSameRecording($0, song) } }
                        .prefix(max(room, 0))
                    latest.queue.append(contentsOf: fresh)
                    latest.autoplayIds.formUnion(fresh.map(\.videoId))
                    if let favourite = latest.favouriteForTopUp(after: Array(fresh)) {
                        latest.queue.append(favourite)
                        latest.autoplayIds.insert(favourite.videoId)
                    }
                    if !fresh.isEmpty { PartySync.shared.onQueueGrew() }
                    if latest.dontRepeatSuggestions { latest.sessionSongHistory += resolved }
                    return
                }
                // Nothing new: while this song is the end of the queue, ask
                // again, once quickly, then every 15 s while it plays.
                let end = latest.index
                guard end == latest.queue.count - 1 else { return }
                if emptyRefreshesRemaining > 0 {
                    emptyRefreshesRemaining -= 1
                    try? await Task.sleep(for: .seconds(2))
                } else {
                    try? await Task.sleep(for: .seconds(15))
                    // Paused: wait for play rather than asking on behalf of nobody.
                    while !Task.isCancelled, self?.player.timeControlStatus == .paused {
                        try? await Task.sleep(for: .seconds(15))
                    }
                    seedBack = end - (seedBack + 1) >= 0 ? seedBack + 1 : 0
                }
                remaining = Self.maxQueuedAutoplay
            }
        }
    }

    private func loadArtwork(for song: Song) {
        artworkTask?.cancel()
        guard let url = song.thumbnailURL else { return }
        artworkTask = Task { [weak self] in
            // Decoded off the main thread and shared with the views' own copy.
            guard let image = await ImagePipeline.shared.image(for: url),
                  let self, self.current?.videoId == song.videoId else { return }
            self.artworkImage = image
            self.updateNowPlayingInfo()
        }
    }

    private func lyricsQuery(_ song: Song) -> LyricsQuery {
        LyricsQuery(videoId: song.videoId, title: song.title, artist: song.artist, album: song.album,
                    durationMs: Int((song.durationSeconds ?? 0) * 1000))
    }

    private func loadLyrics(for song: Song) {
        lyricsTask?.cancel()
        providerTask?.cancel()
        translationTask?.cancel()
        clearRomanization()
        lyrics = []
        lyricsSource = nil
        translations = [:]
        translating = false
        lyricsState = .loading
        providerLines = [:]
        let settings = LyricsSettings.shared
        let query = lyricsQuery(song)
        let order = settings.order
        let enabled = settings.enabled
        let preferWordSync = settings.preferWordSync
        var asking: [LyricsSource: LyricsProviderState] = [:]
        for source in LyricsSource.ordered(order) { asking[source] = enabled.contains(source) ? .fetching : .notFetched }
        lyricsProviders = asking
        let videoId = song.videoId
        lyricsTask = Task { [weak self] in
            let result = await LyricsRepository.lyrics(query, order: order, enabled: enabled,
                                                       preferWordSync: preferWordSync) { [weak self] source, lines in
                await self?.noteProvider(source, lines, videoId: videoId)
            }
            guard let self, !Task.isCancelled, self.current?.videoId == song.videoId else { return }
            // Sources the lookup stopped before reading were never really asked.
            for (source, state) in self.lyricsProviders where state == .fetching { self.lyricsProviders[source] = .notFetched }
            self.showLyrics(result?.lines ?? [], from: result?.source)
        }
    }

    private func noteProvider(_ source: LyricsSource, _ lines: [LyricLine]?, videoId: String) {
        guard current?.videoId == videoId else { return }
        providerLines[source] = lines
        lyricsProviders[source] = lines == nil ? .notFound : .found
    }

    private func showLyrics(_ lines: [LyricLine], from source: LyricsSource?) {
        translationTask?.cancel()
        clearRomanization()
        translations = [:]
        translating = false
        lyrics = lines
        lyricsSource = source
        lyricsState = lines.isEmpty ? .empty : .loaded
        if LyricsSettings.shared.autoTranslate { translateLyrics() }
    }

    /// The lyrics from `source` instead (LyricsProviderSheet): at once when it
    /// already answered, else asked now.
    func chooseLyricsSource(_ source: LyricsSource) {
        guard let song = current, source != lyricsSource else { return }
        if let lines = providerLines[source] {
            showLyrics(lines, from: source)
            return
        }
        guard lyricsProviders[source] != .notFound else { return }
        lyricsTask?.cancel()
        providerTask?.cancel()
        lyricsProviders[source] = .fetching
        let query = lyricsQuery(song)
        let videoId = song.videoId
        providerTask = Task { [weak self] in
            let lines = await LyricsRepository.single(source, query)
            guard let self, !Task.isCancelled, self.current?.videoId == videoId else { return }
            self.providerLines[source] = lines
            self.lyricsProviders[source] = lines == nil ? .notFound : .found
            if let lines { self.showLyrics(lines, from: source) }
        }
    }

    /// The lyric clock: the playhead less the lyrics offset (adjustedLyricsPosition), in ms.
    var lyricsMs: Double { max(position * 1000 - Double(LyricsSettings.shared.offsetMs), 0) }
    /// The same, read straight off the player for drawing every frame.
    var liveLyricsMs: Double { max(livePosition * 1000 - Double(LyricsSettings.shared.offsetMs), 0) }

    /// Seeks to where a line is heard, the offset put back (adjustedLyricsSeekTarget).
    func seekToLyric(_ seconds: Double) {
        seek(to: max(seconds + Double(LyricsSettings.shared.offsetMs) / 1000, 0))
    }

    /// Reloads the lyrics after the sources changed in Settings.
    func reloadLyrics() {
        if let song = current { loadLyrics(for: song) }
    }

    /// Translates the current lyrics into the language chosen in Settings.
    func translateLyrics() {
        translationTask?.cancel()
        showingRomanization = false
        translations = [:]
        let target = LyricsSettings.shared.translationLanguage
        guard !target.isEmpty, !lyrics.isEmpty, let videoId = current?.videoId else { translating = false; return }
        translating = true
        let lines = lyrics
        translationTask = Task { [weak self] in
            let answer = await LyricsTranslation.translate(lines, to: target)
            guard let self, !Task.isCancelled, self.current?.videoId == videoId else { return }
            self.translating = false
            if let answer {
                self.translations = answer.texts
            } else {
                Navigator.shared.show("Pas de traduction pour ces paroles")
            }
        }
    }

    func clearTranslation() {
        translationTask?.cancel()
        translations = [:]
        translating = false
    }

    /// Puts the translation back under the lines, asking for it if it isn't there.
    func showTranslation() {
        if translations.isEmpty { translateLyrics() } else { showingRomanization = false }
    }

    /// Shows or hides the lyrics in Latin letters, asking for them the first
    /// time (toggleRomanization). Shown, they take the translation's place.
    func toggleRomanization() {
        guard !romanizing else { return }
        if showingRomanization {
            showingRomanization = false
            return
        }
        if !romanizations.isEmpty {
            showingRomanization = true
            return
        }
        guard !lyrics.isEmpty, let videoId = current?.videoId else { return }
        romanizing = true
        let lines = lyrics
        let target = LyricsSettings.shared.translationLanguage
        romanizationTask = Task { [weak self] in
            let answer = await LyricsTranslation.romanize(lines, target: target)
            guard let self, !Task.isCancelled, self.current?.videoId == videoId else { return }
            self.romanizing = false
            switch answer {
            case .romanized(let texts):
                self.romanizations = texts
                self.showingRomanization = true
            case .alreadyLatin:
                Navigator.shared.show("Ces paroles utilisent déjà l'alphabet latin")
            case .unavailable:
                Navigator.shared.show("La romanisation n'est pas disponible pour ces paroles")
            }
        }
    }

    private func clearRomanization() {
        romanizationTask?.cancel()
        romanizations = [:]
        romanizing = false
        showingRomanization = false
    }

    /// The playhead read straight off AVPlayer, for drawing the word sweep
    /// every frame (the published position only moves four times a second).
    var livePosition: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : position
    }

    // MARK: Crossfade (CrossfadeController's plain fade)

    /// The track running out, still sounding while the next one comes in.
    private var outgoing: AVPlayer?
    /// Its level when the fade began (its loudness normalisation).
    private var outgoingGain: Float = 1
    /// How long the fade lasts, measured on the incoming track's own clock, so
    /// a pause or a slow start parks it where it stands (driveFade).
    private var fadeLength: Double = 0
    private var fadeStarted = Date.distantPast
    private var fadeTask: Task<Void, Never>?
    /// Set while the crossfade itself moves the queue on, so loadCurrent keeps the fade.
    private var crossfadeHandoff = false
    /// The next track's stream, found while this one runs out.
    private var prefetched: (videoId: String, stream: ResolvedStream, at: Date)?
    private var prefetchTask: Task<Void, Never>?
    /// How long before the fade the next stream is looked for.
    private static let prefetchLead: Double = 12

    /// Where the queue goes when this track runs out, if a fade can take it
    /// there: never into the same recording (a one-track repeat-all).
    private var crossfadeTarget: Int? {
        if index + 1 < queue.count { return index + 1 }
        if repeatMode == .all, queue.count > 1 { return 0 }
        return nil
    }

    /// Run on every tick. As on Android, a fade belongs to a track running
    /// out, never to a skip; not on repeat-one, not in a party, and not
    /// between music videos, whose picture follows the player's clock.
    private func considerCrossfade() {
        let seconds = Double(AppPrefs.crossfadeSeconds)
        guard seconds > 0, outgoing == nil, repeatMode != .one, !ListenTogether.shared.inParty,
              player.timeControlStatus == .playing, let song = current, !showsPicture(song),
              let target = crossfadeTarget, !showsPicture(queue[target]), duration > 0 else { return }
        let next = queue[target]
        // Kept off tracks too short to spend it on (fadeFor, effectiveFadeSpan).
        var fade = min(seconds, duration / 3)
        if let incoming = next.durationSeconds, incoming > 0 { fade = min(fade, incoming / 3) }
        let remaining = duration - position
        guard fade >= 0.5, remaining > 0 else { return }
        if remaining <= fade + Self.prefetchLead { prefetchStream(for: next) }
        if remaining <= fade { beginCrossfade(into: target, length: remaining) }
    }

    private func prefetchStream(for song: Song) {
        guard prefetched?.videoId != song.videoId, prefetchTask == nil else { return }
        prefetchTask = Task { [weak self] in
            let stream = try? await Self.resolveAhead(song)
            guard let self else { return }
            self.prefetchTask = nil
            if let stream { self.prefetched = (song.videoId, stream, Date()) }
        }
    }

    /// The stream resolveStream would find first, without touching the
    /// playing track's record of what failed.
    private static func resolveAhead(_ song: Song) async throws -> ResolvedStream? {
        if LocalLibrary.isLocal(song.videoId) {
            guard let url = LocalMusic.shared.fileURL(for: song.videoId) else { return nil }
            return ResolvedStream(url: url, headers: [:], isHLS: false, client: "Local", format: url.pathExtension.uppercased())
        }
        let addons = AddonStore.shared.active
        if !addons.isEmpty {
            let (hit, _) = await AddonResolver.resolve(song: song, addons: addons, excluding: [])
            if let hit { return hit }
        }
        let ceiling = AppPrefs.quality(metered: CanvasSettings.shared.metered).maxKbps
        return try await StreamResolver.resolve(videoId: song.videoId, excluding: [], maxKbps: ceiling)
    }

    /// The track running out stays on the player it is on, and fades; the
    /// queue moves on to a fresh player, which becomes `player`.
    private func beginCrossfade(into target: Int, length: Double) {
        let fading = player
        tasteTrack?.ended = true
        releaseObservers(of: fading)
        outgoing = fading
        outgoingGain = fading.volume
        fadeLength = max(length, 0.5)
        fadeStarted = Date()
        player = AVPlayer()
        observePlayer()
        index = target
        crossfadeHandoff = true
        loadCurrent()
        crossfadeHandoff = false
        fadeTask?.cancel()
        fadeTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.stepFade() else { return }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    /// 0 to 1 through the fade, on the incoming track's clock.
    private var fadeProgress: Double {
        guard outgoing != nil, fadeLength > 0, player.currentItem != nil else { return 0 }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? min(max(seconds / fadeLength, 0), 1) : 0
    }

    /// The incoming track's share of its level: the equal-power rise.
    private var fadeInGain: Float {
        outgoing == nil ? 1 : Float(sin(fadeProgress * .pi / 2))
    }

    /// One step of the equal-power pair (riseGain, fallGain); false once over.
    private func stepFade() -> Bool {
        guard let outgoing else { return false }
        let progress = fadeProgress
        outgoing.volume = outgoingGain * Float(cos(progress * .pi / 2))
        player.volume = playerGain * Float(sin(progress * .pi / 2))
        let outDuration = outgoing.currentItem?.duration.seconds ?? 0
        let outDone = outgoing.currentItem == nil
            || (outDuration.isFinite && outDuration > 0 && outgoing.currentTime().seconds >= outDuration - 0.05)
        if outDone { outgoing.pause() }
        // Over once the new track is in; or when the old one has ended and the
        // new one is not coming (an error, a version still being looked for);
        // or when the new one, not paused, has still not started long after.
        let stalled = outDone && player.timeControlStatus != .playing
        let neverStarted = progress == 0 && player.timeControlStatus != .paused
            && Date().timeIntervalSince(fadeStarted) > fadeLength + 20
        if progress >= 1 || stalled || neverStarted {
            endCrossfade()
            return false
        }
        return true
    }

    /// Stops the fading track, if there is one, and gives the playing one its full level.
    private func endCrossfade() {
        fadeTask?.cancel()
        fadeTask = nil
        guard let outgoing else { return }
        outgoing.pause()
        outgoing.replaceCurrentItem(with: nil)
        self.outgoing = nil
        fadeLength = 0
        player.volume = playerGain
    }

    /// The playhead and play state, read off whichever player the queue is on.
    private func observePlayer() {
        let observed = player
        timeObserver = observed.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        statusObservation = observed.observe(\.timeControlStatus, options: [.new]) { [weak self] observed, _ in
            let status = observed.timeControlStatus
            Task { @MainActor in
                guard let self, self.player === observed else { return }
                self.timeControlChanged(status)
            }
        }
    }

    /// A player handed to the fade no longer speaks for the queue: its end, its
    /// failures and its clock are let go.
    private func releaseObservers(of old: AVPlayer) {
        if let timeObserver { old.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObservation = nil
        itemObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = nil
    }

    // MARK: Observers

    private func tick(_ time: CMTime) {
        guard player.currentItem != nil else { return }
        // Replay's listening: a sample a second while sound comes out.
        if player.timeControlStatus == .playing, let song = current,
           Date().timeIntervalSince(lastListenSample) >= 1 {
            lastListenSample = Date()
            ListeningRecorder.shared.onSample(song, durationMs: Int64(max(duration, 0) * 1000))
            Scrobbler.shared.onSample(song, durationSeconds: Int(max(duration, song.durationSeconds ?? 0)))
        }
        let seconds = time.seconds
        if seconds.isFinite {
            // Time actually heard, not where the playhead was dragged to.
            let step = seconds - position
            if player.timeControlStatus == .playing, step > 0, step < 1.5 { tasteTrack?.heard += step }
            position = seconds
        }
        if let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0,
           abs(itemDuration - duration) > 0.5 {
            duration = itemDuration
            updateNowPlayingInfo()
        }
        considerCrossfade()
    }

    private func timeControlChanged(_ status: AVPlayer.TimeControlStatus) {
        if status == .paused {
            ListeningRecorder.shared.onStopped()
            Scrobbler.shared.onPaused()
        }
        isPlaying = status != .paused
        if status == .playing { unplayableStreak = 0 }
        isLoading = status == .waitingToPlayAtSpecifiedRate || (player.currentItem == nil && errorMessage == nil && current != nil)
        updateNowPlayingInfo()
    }

    // MARK: System integration

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
    }

    private func updateNowPlayingInfo() {
        // The home screen widget, as the lock screen.
        WidgetShare.update(song: current, isPlaying: isPlaying, artwork: artworkImage)
        guard let song = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let album = song.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let artworkImage { info[MPMediaItemPropertyArtwork] = Self.artwork(artworkImage) }
        for (key, value) in motionInfo { info[key] = value }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: Album and artist links (TrackLinks)

    /// The track's album and artist channel, filled in if it came without them,
    /// so the player's title and artist lines always lead somewhere.
    private func resolveLinks(for song: Song) {
        guard song.albumId == nil || song.artistId == nil, !LocalLibrary.isLocal(song.videoId) else { return }
        Task { [weak self] in
            let resolved = await TrackLinks.resolve(song)
            guard let self, resolved != song, self.current?.videoId == song.videoId,
                  self.queue.indices.contains(self.index) else { return }
            self.queue[self.index] = resolved
            self.updateNowPlayingInfo()
        }
    }

    // MARK: Lock screen motion artwork (iOS 26)

    /// The track's animated artwork for the lock screen, by Now Playing key:
    /// the square clip, and the 3:4 one that iOS shows over the whole screen.
    private var motionInfo: [String: Any] = [:]
    private var motionTask: Task<Void, Never>?

    /// The clip the player shows, offered to the lock screen too. Nothing is
    /// fetched here: iOS asks for the file only once the artwork is looked at.
    private func loadMotionArtwork(for song: Song) {
        motionTask?.cancel()
        motionInfo = [:]
        guard #available(iOS 26.0, *) else { return }
        guard CanvasSettings.shared.allowedNow, !song.isVideo, !LocalLibrary.isLocal(song.videoId) else { return }
        motionTask = Task { [weak self] in
            guard let clip = await CanvasRepository.shared.canvas(for: song) else { return }
            guard let self, !Task.isCancelled, self.current?.videoId == song.videoId else { return }
            self.motionInfo = Self.motionEntries(clip)
            if !self.motionInfo.isEmpty { self.updateNowPlayingInfo() }
        }
    }

    @available(iOS 26.0, *)
    nonisolated private static func motionEntries(_ clip: CanvasArtwork) -> [String: Any] {
        let supported = Set(MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys)
        var out: [String: Any] = [:]
        let square = clip.url != clip.portraitURL ? clip.url : nil
        for (key, url, aspect) in [(MPNowPlayingInfoProperty1x1AnimatedArtwork, square, CGFloat(1)),
                                   (MPNowPlayingInfoProperty3x4AnimatedArtwork, clip.portraitURL, CGFloat(3) / 4)] {
            guard let url, supported.contains(key) else { continue }
            out[key] = MPMediaItemAnimatedArtwork(
                artworkID: url.absoluteString,
                previewImageRequestHandler: { _ in await Self.motionPreview(url, aspect: aspect) },
                videoAssetFileURLRequestHandler: { _ in await Self.motionFile(url, aspect: aspect) }
            )
        }
        return out
    }

    /// The clip as a file, if it has the shape its key promises: otherwise
    /// iOS would drop it anyway, and keep the still art.
    nonisolated private static func motionFile(_ url: URL, aspect: CGFloat) async -> URL? {
        guard let file = await MotionClipFile.localFile(for: url) else { return nil }
        guard let shape = await videoAspect(file), abs(shape - aspect) < 0.03 else { return nil }
        return file
    }

    nonisolated private static func videoAspect(_ file: URL) async -> CGFloat? {
        let asset = AVURLAsset(url: file)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let loaded = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let shown = loaded.0.applying(loaded.1)
        let width = abs(shown.width), height = abs(shown.height)
        return height > 0 ? width / height : nil
    }

    /// The first frame once the clip is here; until then the still art, cut to the clip's shape.
    nonisolated private static func motionPreview(_ url: URL, aspect: CGFloat) async -> UIImage? {
        if let folder = MotionClipFile.folder {
            let file = folder.appendingPathComponent(MotionClipFile.fileName(url))
            if FileManager.default.fileExists(atPath: file.path) {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
                generator.appliesPreferredTrackTransform = true
                if let frame = try? await generator.image(at: .zero).image { return UIImage(cgImage: frame) }
            }
        }
        guard let still = await MainActor.run(body: { PlayerModel.shared.artworkImage }) else { return nil }
        return cropped(still, to: aspect)
    }

    nonisolated private static func cropped(_ image: UIImage, to aspect: CGFloat) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let width = CGFloat(cg.width), height = CGFloat(cg.height)
        var rect = CGRect(x: 0, y: 0, width: width, height: height)
        if width / height > aspect {
            rect.size.width = (height * aspect).rounded()
            rect.origin.x = ((width - rect.width) / 2).rounded()
        } else {
            rect.size.height = (width / aspect).rounded()
            rect.origin.y = ((height - rect.height) / 2).rounded()
        }
        return cg.cropping(to: rect).map { UIImage(cgImage: $0) }
    }

    /// Built outside the main actor: the system calls the closure on its own queue.
    nonisolated private static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlay() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = event.positionTime
            Task { @MainActor in self?.seek(to: target) }
            return .success
        }
    }
}

/// Which song plays and whether it is playing, for list rows. Watching the
/// whole model redrew every row on screen at each of its changes (lyrics
/// in, loading, translation…); this changes only when a row would.
@MainActor
final class PlayingMark: ObservableObject {
    static let shared = PlayingMark()
    @Published fileprivate(set) var videoId: String?
    @Published fileprivate(set) var playing = false
    private init() {}
}

/// The playhead alone, for the few views that draw it: the scrubber, the
/// lyrics, the best-part pill. Kept off `PlayerModel` so the rest of the app
/// doesn't redraw on every tick.
@MainActor
final class PlaybackProgress: ObservableObject {
    static let shared = PlaybackProgress()
    @Published var position: Double = 0
    private init() {}
}
