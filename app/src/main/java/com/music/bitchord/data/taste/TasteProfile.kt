package com.music.bitchord.data.taste

import com.music.bitchord.data.model.HomeShelf
import com.music.bitchord.data.model.Song
import com.music.bitchord.playback.QueueBuilder
import kotlinx.serialization.json.Json
import java.io.File
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.IsoFields
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.abs

/**
 * The listener's taste, kept in a file next to the listening history
 * (BitChord iOS: TasteProfile). Every method is safe from any thread.
 *
 * @param isEnabled the "Recommandations personnalisées" option.
 * @param discovery the "Familier ↔ Découverte" slider, 0 to 1.
 * @param genresOf an artist's genres, when the app knows them (Last.fm).
 */
class TasteProfile(
    private val file: File?,
    private val isEnabled: () -> Boolean = { TasteSettings.enabled },
    private val discovery: () -> Double = { TasteSettings.discovery },
    private val genresOf: (String) -> List<String> = { TasteSettings.genres(it) },
) {
    private val lock = Any()
    private var state = TasteState()
    private var writeScheduled = false

    /** Why each track the station offered is there, for "Pourquoi ce titre ?". */
    private val reasons = HashMap<String, String>()

    /** The seed artists of the station each track came from, for the links. */
    private val stationSeeds = HashMap<String, List<String>>()

    /** The artists of the last tracks heard through, for the co-occurrences. */
    private val recentHeard = ArrayList<List<String>>()

    init {
        val saved = file
        if (saved != null && saved.exists()) {
            runCatching { json.decodeFromString(TasteState.serializer(), saved.readText()) }
                .getOrNull()
                ?.let { state = it }
        }
    }

    fun snapshot(): TasteState = synchronized(lock) { state.deepCopy() }

    /** Learns from one thing the listener did, while the option is on. */
    fun learn(signal: TasteSignal, song: Song, context: ListeningContext? = null) {
        if (!isEnabled()) return
        record(signal, song, genresOf(song.artist), context)
    }

    /** Learns from one thing the listener did. */
    fun record(
        signal: TasteSignal,
        song: Song,
        genres: List<String> = emptyList(),
        context: ListeningContext? = null,
        now: Double = nowSeconds(),
    ) {
        val t = now
        synchronized(lock) {
            apply(signal.weight, song, genres, if (signal.isListening) context else null, t)
            if (signal.isListening) {
                state.lastPlayed[song.videoId] = t
                state.offered.remove(song.videoId)
            }
            if (signal == TasteSignal.COMPLETED || signal == TasteSignal.REPLAYED) noteHeard(artistKeys(song))
            // A discovery: whether it was a good one tunes how much to explore.
            val why = reasons[song.videoId]
            if (why != null && why.startsWith(TasteRanker.DISCOVERY_REASON)) {
                val stat = state.exploration ?: BetaStat()
                state.exploration = when (signal) {
                    TasteSignal.COMPLETED, TasteSignal.REPLAYED, TasteSignal.LIKED, TasteSignal.PLAYLISTED ->
                        stat.recorded(true)
                    TasteSignal.SKIPPED_EARLY, TasteSignal.NOT_INTERESTED -> stat.recorded(false)
                    else -> stat
                }
            }
            // A track the algorithm put there: how it fared counts for the week.
            if (why != null) {
                val key = weekKey(t)
                val weeks = state.weekly
                val week = weeks[key] ?: WeekStat()
                when (signal) {
                    TasteSignal.COMPLETED -> weeks[key] = week.copy(completed = week.completed + 1)
                    TasteSignal.SKIPPED_EARLY, TasteSignal.SKIPPED_LATE, TasteSignal.NOT_INTERESTED ->
                        weeks[key] = week.copy(skipped = week.skipped + 1)
                    else -> {}
                }
                if (weeks.size > 60) {
                    val kept = weeks.entries.sortedByDescending { it.key }.take(52).associate { it.key to it.value }
                    weeks.clear()
                    weeks.putAll(kept)
                }
            }
            // Heard through or turned down off a station: its seed and this
            // artist are neighbours, or less so.
            stationSeeds[song.videoId]?.let { seeds ->
                val amount = when (signal) {
                    TasteSignal.COMPLETED, TasteSignal.REPLAYED, TasteSignal.LIKED, TasteSignal.PLAYLISTED -> 0.6
                    TasteSignal.SKIPPED_EARLY, TasteSignal.NOT_INTERESTED -> -0.4
                    else -> 0.0
                }
                if (amount != 0.0) link(seeds, artistKeys(song), amount, t)
            }
            trim(t)
        }
        scheduleWrite()
    }

    /**
     * Heard through: its artists and those of the last few tracks heard count
     * as heard together. Under the lock.
     */
    private fun noteHeard(keys: List<String>) {
        if (keys.isEmpty()) return
        val rows = state.cooc
        for ((distance, earlier) in recentHeard.reversed().withIndex()) {
            val w = 1.0 / (distance + 1)
            for (a in keys) {
                for (b in earlier) {
                    if (a == b) continue
                    val rowA = rows.getOrPut(a) { HashMap() }
                    rowA[b] = (rowA[b] ?: 0.0) + w
                    val rowB = rows.getOrPut(b) { HashMap() }
                    rowB[a] = (rowB[a] ?: 0.0) + w
                }
            }
        }
        for (key in (keys + recentHeard.flatten()).toSet()) {
            val row = rows[key] ?: continue
            if (row.size > MAX_COOC_ROW + 5) {
                val kept = row.entries.sortedByDescending { it.value }.take(MAX_COOC_ROW)
                rows[key] = HashMap(kept.associate { it.key to it.value })
            }
        }
        if (rows.size > MAX_ARTISTS + 100) {
            val kept = rows.entries.sortedByDescending { it.value.values.sum() }.take(MAX_ARTISTS)
            rows.clear()
            kept.forEach { rows[it.key] = it.value }
        }
        recentHeard.add(keys)
        if (recentHeard.size > COOC_WINDOW) recentHeard.removeAt(0)
    }

    /** A run of tracks heard through, as from the listening (tests, imports). */
    fun recordSequence(songs: List<Song>) {
        synchronized(lock) { songs.forEach { noteHeard(artistKeys(it)) } }
        scheduleWrite()
    }

    /** One signal's weight spread over the track, its artists, album and genres. Under the lock. */
    private fun apply(w: Double, song: Song, genres: List<String>, context: ListeningContext?, t: Double) {
        state.songs.add(song.videoId, w, t, TasteDecay.SONG)
        for (artist in artistKeys(song)) {
            state.artists.add(artist, w * 0.6, t, TasteDecay.ARTIST)
            if (context != null) {
                state.contextArtists.add("${context.key}#$artist", w * 0.5, t, TasteDecay.CONTEXT)
            }
        }
        albumKey(song)?.let { state.albums.add(it, w * 0.4, t, TasteDecay.ALBUM) }
        for (genre in genres.take(2)) {
            state.genres.add(genre.lowercase(Locale.ROOT), w * 0.3, t, TasteDecay.GENRE)
        }
    }

    /** Every artist of [left] a neighbour of every artist of [right]. Under the lock. */
    private fun link(left: List<String>, right: List<String>, amount: Double, t: Double) {
        for (a in left) {
            for (b in right) {
                if (a == b) continue
                state.links.add(linkKey(a, b), amount, t, TasteDecay.LINK)
            }
        }
    }

    /** Neighbours by name, from outside a station: YouTube's "Fans might also like". */
    fun linkArtists(name: String, related: List<String>, amount: Double = 1.0, now: Double = nowSeconds()) {
        val left = QueueBuilder.artistSet(name).sorted()
        val right = related.flatMap { QueueBuilder.artistSet(it) }
        if (left.isEmpty() || right.isEmpty()) return
        synchronized(lock) {
            link(left, right, amount, now)
            trim(now)
        }
        scheduleWrite()
    }

    /** "Artistes que vous aimez": picked or let go. */
    fun choose(artist: ChosenArtist, chosen: Boolean) {
        val keys = QueueBuilder.artistSet(artist.name).sorted()
        if (keys.isEmpty()) return
        synchronized(lock) {
            for (key in keys) {
                if (chosen) {
                    state.chosenArtists[key] = artist
                    state.blockedArtists.remove(key)
                } else {
                    state.chosenArtists.remove(key)
                }
            }
        }
        scheduleWrite()
    }

    val chosenArtists: List<ChosenArtist>
        get() = snapshot().chosenArtists.values.toSet()
            .sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })

    /**
     * The first time the option is on, the profile starts from what the app
     * already knows: the liked tracks and Replay's most played. Not again, not
     * even after a reset. Whether it ran.
     */
    fun seedIfNeeded(
        liked: List<Song>,
        played: List<Pair<Song, Int>>,
        genres: (String) -> List<String> = genresOf,
        now: Double = nowSeconds(),
    ): Boolean {
        if (snapshot().seeded) return false
        val likedGenres = liked.take(300).map { it to genres(it.artist) }
        val playedGenres = played.take(200).map { Triple(it.first, it.second, genres(it.first.artist)) }
        synchronized(lock) {
            if (state.seeded) return false
            for ((song, names) in likedGenres) apply(TasteSignal.LIKED.weight, song, names, null, now)
            for ((song, plays, names) in playedGenres) {
                if (plays > 0) apply(seedWeight(plays), song, names, null, now)
            }
            state.seeded = true
            trim(now)
        }
        scheduleWrite()
        return true
    }

    /**
     * The station YouTube Music offered, in the listener's order, with the
     * tracks they turned down taken out; why each one is there is kept.
     */
    fun rerank(candidates: List<Song>, request: TasteRequest, now: Double = nowSeconds()): List<Song> {
        if (candidates.isEmpty()) return candidates
        val ranked = TasteRanker(
            state = snapshot(),
            now = now,
            context = request.context,
            discovery = discovery(),
            avoidArtists = request.avoidArtists,
            seedTitle = request.seedTitle,
            genres = genresOf,
            recent = request.recent,
        ).rank(candidates)
        val seeds = request.seedArtist?.let { QueueBuilder.artistSet(it).sorted() }.orEmpty()
        synchronized(lock) {
            if (reasons.size > 2_000) reasons.clear()
            if (stationSeeds.size > 2_000) stationSeeds.clear()
            for (item in ranked) reasons[item.song.videoId] = item.reason
            // Near the front of the station: offered. Once a half-day at most.
            val offered = state.offered
            for (item in ranked.take(10)) {
                if (state.lastPlayed[item.song.videoId] != null) continue
                val last = offered[item.song.videoId]?.at ?: 0.0
                if (now - last > TasteDecay.DAY / 2) offered.add(item.song.videoId, 1.0, now, TasteDecay.OFFERED)
            }
            if (offered.size > MAX_SONGS) {
                val kept = offered.filter { it.value.value(now, TasteDecay.OFFERED) > 0.5 }
                offered.clear()
                offered.putAll(kept)
            }
            if (seeds.isNotEmpty()) {
                // YouTube put them in one station: neighbours, a little.
                for (item in ranked.take(25)) {
                    stationSeeds[item.song.videoId] = seeds
                    link(seeds, artistKeys(item.song), 0.08, now)
                }
                trim(now)
            }
        }
        scheduleWrite()
        return ranked.map { it.song }
    }

    /** Home's shelves in the listener's order, while the option is on. */
    fun orderShelves(shelves: List<HomeShelf>, keepFirst: Boolean, now: Double = nowSeconds()): List<HomeShelf> {
        if (!isEnabled()) return shelves
        val snapshot = snapshot()
        if (snapshot.isEmpty) return shelves
        return TasteRanker(snapshot, now, null, discovery()).ordered(shelves, keepFirst)
    }

    /** The last [count] weeks, oldest first, this one last (empty weeks too). */
    fun weeklyStats(count: Int = 8, now: Double = nowSeconds()): List<Pair<String, WeekStat>> {
        val weeks = snapshot().weekly
        return (count - 1 downTo 0).map { back ->
            val key = weekKey(now - back * 7 * TasteDecay.DAY)
            key to (weeks[key] ?: WeekStat())
        }
    }

    fun noteReason(reason: String, videoId: String) {
        synchronized(lock) { reasons[videoId] = reason }
    }

    /** Why the station offered this track, if it did. */
    fun reason(videoId: String): String? = synchronized(lock) { reasons[videoId] }

    /** The artists the profile leans on most, strongest first, for the settings page. */
    fun topArtists(count: Int, now: Double = nowSeconds()): List<Pair<String, Double>> =
        snapshot().artists
            .map { it.key to it.value.value(now, TasteDecay.ARTIST) }
            .filter { it.second > 0.5 }
            .sortedByDescending { it.second }
            .take(count)

    fun block(song: Song) {
        synchronized(lock) {
            for (key in artistKeys(song)) state.blockedArtists[key] = song.artist
        }
        scheduleWrite()
    }

    fun unblock(key: String) {
        synchronized(lock) { state.blockedArtists.remove(key) }
        scheduleWrite()
    }

    /** "Réinitialiser le profil": everything learned goes, the blocked artists with it. */
    fun reset() {
        synchronized(lock) {
            // From zero, as the dialog says: not started again from the likes.
            state = TasteState(seeded = true)
            reasons.clear()
        }
        scheduleWrite()
    }

    private fun trim(now: Double) {
        fun keep(map: HashMap<String, Affinity>, limit: Int, halfLife: Double) {
            if (map.size <= limit + limit / 10) return
            val kept = map.entries
                .sortedByDescending { abs(it.value.value(now, halfLife)) }
                .take(limit)
                .associate { it.key to it.value }
            map.clear()
            map.putAll(kept)
        }
        keep(state.songs, MAX_SONGS, TasteDecay.SONG)
        keep(state.artists, MAX_ARTISTS, TasteDecay.ARTIST)
        keep(state.albums, MAX_ARTISTS, TasteDecay.ALBUM)
        keep(state.genres, 300, TasteDecay.GENRE)
        keep(state.contextArtists, MAX_CONTEXT, TasteDecay.CONTEXT)
        keep(state.links, MAX_LINKS, TasteDecay.LINK)
        if (state.lastPlayed.size > MAX_SONGS + MAX_SONGS / 10) {
            val kept = state.lastPlayed.entries.sortedByDescending { it.value }.take(MAX_SONGS)
                .associate { it.key to it.value }
            state.lastPlayed.clear()
            state.lastPlayed.putAll(kept)
        }
    }

    /** Written a moment later, once, however many signals came in meanwhile. */
    private fun scheduleWrite() {
        val file = file ?: return
        synchronized(lock) {
            if (writeScheduled) return
            writeScheduled = true
        }
        writer.schedule({
            val copy = synchronized(lock) {
                writeScheduled = false
                state.deepCopy()
            }
            runCatching {
                file.parentFile?.mkdirs()
                val tmp = File(file.parentFile, file.name + ".tmp")
                tmp.writeText(json.encodeToString(TasteState.serializer(), copy))
                if (!tmp.renameTo(file)) {
                    file.delete()
                    tmp.renameTo(file)
                }
            }
        }, 2, TimeUnit.SECONDS)
    }

    companion object {
        /** Kept to this many entries each, the faintest let go first. */
        const val MAX_SONGS = 3_000
        const val MAX_ARTISTS = 1_500
        const val MAX_CONTEXT = 3_000
        const val MAX_LINKS = 5_000

        /** Tracks heard this many apart or closer count as heard together. */
        const val COOC_WINDOW = 3
        const val MAX_COOC_ROW = 30

        private val json = Json {
            ignoreUnknownKeys = true
            encodeDefaults = false
        }

        private val writer = Executors.newSingleThreadScheduledExecutor { runnable ->
            Thread(runnable, "bitchord-taste").apply { isDaemon = true }
        }

        @Volatile
        private var instance: TasteProfile? = null

        /** The app's profile: in memory until [init] names its file. */
        val shared: TasteProfile
            get() = instance ?: synchronized(this) {
                instance ?: TasteProfile(null).also { instance = it }
            }

        /** Opens the profile kept in the app's files, once, at launch. */
        fun init(filesDir: File) {
            synchronized(this) {
                if (instance?.file != null) return
                instance = TasteProfile(File(filesDir, "taste-profile.json"))
            }
        }

        fun nowSeconds(): Double = System.currentTimeMillis() / 1000.0

        /** The artists a credit names, as keys (QueueBuilder's split). */
        fun artistKeys(song: Song): List<String> = QueueBuilder.artistSet(song.artist).sorted()

        fun albumKey(song: Song): String? {
            song.albumId?.takeIf { it.isNotEmpty() }?.let { return it }
            val album = song.albumName?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            return album.lowercase(Locale.ROOT) + "|" + (artistKeys(song).firstOrNull() ?: "")
        }

        fun linkKey(a: String, b: String): String = if (a < b) "$a|$b" else "$b|$a"

        /**
         * Weight of a track Replay counted [plays] times: a play is a listen,
         * up to about the weight of a like and a half.
         */
        fun seedWeight(plays: Int): Double = minOf(maxOf(plays, 0), 10).toDouble() * 0.45

        /** "2026-W49": the ISO week a moment falls in. */
        fun weekKey(epochSeconds: Double, zone: ZoneId = ZoneId.systemDefault()): String {
            val date = Instant.ofEpochMilli((epochSeconds * 1000).toLong()).atZone(zone).toLocalDate()
            val year = date.get(IsoFields.WEEK_BASED_YEAR)
            val week = date.get(IsoFields.WEEK_OF_WEEK_BASED_YEAR)
            return String.format(Locale.ROOT, "%04d-W%02d", year, week)
        }
    }
}
