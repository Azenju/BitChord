package com.music.bitchord.playback

import android.os.SystemClock
import com.music.bitchord.data.YtMusicRepository
import com.music.bitchord.data.listentogether.ListenTogether
import com.music.bitchord.data.model.Song
import com.music.bitchord.data.stats.ListeningStats
import com.music.bitchord.data.stats.ReplayPeriod
import com.music.bitchord.data.taste.ListeningContext
import com.music.bitchord.data.taste.ListeningRoute
import com.music.bitchord.data.taste.TasteDirection
import com.music.bitchord.data.taste.TasteProfile
import com.music.bitchord.data.taste.TasteRanker
import com.music.bitchord.data.taste.TasteRequest
import com.music.bitchord.data.taste.TasteSettings
import com.music.bitchord.data.taste.TasteSignal
import com.music.bitchord.data.taste.newDirection
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Where "Recommandations personnalisées" meets the player (BitChord iOS: the
 * Taste part of PlayerModel): when to learn a signal, the listening moment,
 * the session's mood (three skips and the station turns), and the favourites
 * slipped into the radio. One per process, shared by [PlaybackService] and the
 * screens that start a station.
 */
object TasteSession {

    /**
     * The track being learned from: how long it has been heard, and what was
     * done with it. Each signal counts once a track.
     */
    private class TasteTrack(
        var song: Song,
        var heardMs: Long = 0,
        /** Since when it has been playing, on [SystemClock.elapsedRealtime]; null while not. */
        var playingSince: Long? = null,
        var lengthMs: Long = 0,
        var ended: Boolean = false,
        var replayed: Boolean = false,
        var seekedBack: Boolean = false,
        var louder: Boolean = false,
        /** Left for the track before it (Previous). */
        var backward: Boolean = false,
    )

    private var track: TasteTrack? = null

    /** Tracks skipped one after another; three and the station changes mood. */
    private val skipStreak = ArrayList<Song>()

    /** The artists of those skips: the station leans away from them for the session. */
    @Volatile
    var moodAvoid: Set<String> = emptySet()
        private set

    /**
     * The last track heard through this session: the station starts again
     * from it when the mood changes, not from the track being skipped.
     */
    private var lastCompleted: Song? = null

    /** Set by a mood change, for the next AutoPlay batch. */
    @Volatile
    var moodSeed: Song? = null

    /** Station tracks queued since the last favourite slipped in. */
    private var sinceFavourite = 0

    /** Going back to the track before: once it is current, it counts as wanted again. */
    private var replayNext = false

    /** The account's liked songs, as the library last read them. */
    @Volatile
    var likedSongs: List<Song> = emptyList()

    /** Replay's most played, for the favourites (read with the seeding). */
    @Volatile
    private var replayTop: List<Song> = emptyList()

    private val seeding = AtomicBoolean(false)

    /** Where the sound goes now: set by [PlaybackService], which has the audio manager. */
    @Volatile
    var route: () -> ListeningRoute = { ListeningRoute.OTHER }

    const val FAVOURITE_REASON = "Un de vos favoris, proche de ce qui passe"

    /** Learning stays off in a party: what plays there is not only the listener's. */
    val learning: Boolean get() = TasteSettings.enabled && !ListenTogether.state.value.inParty

    fun listeningContext(): ListeningContext =
        ListeningContext.at(TasteProfile.nowSeconds(), runCatching { route() }.getOrDefault(ListeningRoute.OTHER))

    /** Where the favourites, the mixes and a change of direction are drawn from. */
    val pool: List<Song> get() = likedSongs + replayTop

    fun learn(signal: TasteSignal, song: Song) {
        if (!learning) return
        TasteProfile.shared.learn(signal, song, if (signal.isListening) listeningContext() else null)
    }

    /**
     * Starts the profile from the likes and Replay, once, and keeps Replay's
     * most played at hand for the favourites.
     */
    fun seedIfNeeded() = seedIfNeeded(ownScope)

    /** For work that must outlive the screen that started it (the settings page's switch). */
    private val ownScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    fun seedIfNeeded(scope: CoroutineScope) {
        if (!TasteSettings.enabled || !seeding.compareAndSet(false, true)) return
        scope.launch(Dispatchers.IO) {
            try {
                val played = runCatching { ListeningStats.summary(ReplayPeriod.ALL_TIME) }.getOrNull()
                    ?.songs.orEmpty().take(200).map { it.song to it.plays }
                var liked = likedSongs
                if (liked.isEmpty() && !TasteProfile.shared.snapshot().seeded) {
                    // The library may not have been opened yet: Liked Music's
                    // first page. Signed out, there is none, and that is fine.
                    liked = YtMusicRepository.browseSongs(YtMusicRepository.LIKED_MUSIC).getOrNull()
                        ?.songs.orEmpty()
                    if (liked.isNotEmpty() && likedSongs.isEmpty()) likedSongs = liked
                }
                TasteProfile.shared.seedIfNeeded(liked, played)
                replayTop = played.take(120).map { it.first }
            } finally {
                seeding.set(false)
            }
        }
    }

    /** What the station is asked for, while the option is on. [tail]: what the batch will follow. */
    fun request(seed: Song, tail: List<Song>): TasteRequest? {
        if (!learning) return null
        return TasteRequest(
            context = listeningContext(),
            avoidArtists = moodAvoid,
            seedTitle = seed.title,
            seedArtist = seed.artist,
            recent = tail,
        )
    }

    private fun ranker(): TasteRanker = TasteRanker(
        state = TasteProfile.shared.snapshot(),
        now = TasteProfile.nowSeconds(),
        context = listeningContext(),
        discovery = TasteSettings.discovery,
        avoidArtists = moodAvoid,
        genres = { TasteSettings.genres(it) },
    )

    /** Whether two tracks share an artist: never back to back. */
    private fun sameArtist(a: Song?, b: Song?): Boolean {
        if (a == null || b == null) return false
        val left = TasteProfile.artistKeys(a)
        return TasteProfile.artistKeys(b).any { it in left }
    }

    /** The listener's favourites that fit next to [station], best first. */
    private fun favourites(station: List<Song>, current: Song?, excluding: List<Song>): List<Song> {
        if (!learning) return emptyList()
        return ranker().favourites(pool, station + listOfNotNull(current), excluding)
    }

    /** A first batch with a favourite every few tracks (the explicit station). */
    @Synchronized
    fun withFavourites(
        batch: List<Song>,
        current: Song?,
        excluding: List<Song>,
        accept: (Song) -> Boolean = { true },
    ): List<Song> {
        val interval = TasteRanker.favouriteInterval(TasteSettings.discovery) ?: return batch
        if (!learning || batch.size < interval) return batch
        val picks = favourites(batch, current, excluding)
            .filter { pick -> accept(pick) && batch.none { QueueBuilder.isSameRecording(it, pick) } }
            .toMutableList()
        if (picks.isEmpty()) return batch
        val out = ArrayList<Song>()
        var due = false
        for ((i, song) in batch.withIndex()) {
            out += song
            if ((i + 1) % interval == 0) due = true
            // Slipped in where neither neighbour is by its artist, else at the next gap.
            val next = batch.getOrNull(i + 1)
            if (due) {
                val index = picks.indexOfFirst { !sameArtist(song, it) && !sameArtist(next, it) }
                if (index >= 0) {
                    val pick = picks.removeAt(index)
                    TasteProfile.shared.noteReason(FAVOURITE_REASON, pick.videoId)
                    out += pick
                    due = false
                }
            }
        }
        return out
    }

    /** AutoPlay's top-ups, a track or two at a time: a favourite once enough station tracks have gone by. */
    @Synchronized
    fun favouriteForTopUp(
        fresh: List<Song>,
        current: Song?,
        excluding: List<Song>,
        accept: (Song) -> Boolean = { true },
    ): Song? {
        val interval = TasteRanker.favouriteInterval(TasteSettings.discovery) ?: return null
        if (!learning || fresh.isEmpty()) return null
        sinceFavourite += fresh.size
        if (sinceFavourite < interval) return null
        val pick = favourites(fresh, current, excluding)
            .firstOrNull { accept(it) && !sameArtist(fresh.last(), it) } ?: return null
        sinceFavourite = 0
        TasteProfile.shared.noteReason(FAVOURITE_REASON, pick.videoId)
        return pick
    }

    /**
     * The track that stops, judged as it stops: heard through, or skipped early
     * or late. Another cut of the same recording (the music-only switch, a
     * retry) is still the same listen. Returns true when three skips in a row
     * ask the station to change mood.
     */
    @Synchronized
    fun conclude(next: Song?, previousEnded: Boolean, repeated: Boolean): Boolean {
        val now = SystemClock.elapsedRealtime()
        val current = track
        // Repeat-one came round: one more listen, and a replay the first time.
        if (repeated && current != null && next != null && current.song.videoId == next.videoId) {
            noteLoop()
            return false
        }
        if (current != null && next != null && !previousEnded && !current.ended &&
            QueueBuilder.isSameRecording(current.song, next)
        ) {
            current.song = next
            return false
        }
        val wasPlaying = current?.playingSince != null
        track = next?.let { TasteTrack(it, playingSince = if (wasPlaying) now else null) }
        val turn = current != null && learning && judge(current, previousEnded, now)
        if (replayNext) {
            replayNext = false
            if (learning) noteReplay()
        }
        return turn
    }

    /** Learns how [finished] went; true when it makes three skips running. */
    private fun judge(finished: TasteTrack, ended: Boolean, now: Long): Boolean {
        val heard = (finished.heardMs + (finished.playingSince?.let { now - it } ?: 0L)) / 1000.0
        val length = (finished.lengthMs.takeIf { it > 0 } ?: durationMs(finished.song) ?: 0L) / 1000.0
        val signal = when {
            ended || finished.ended || (length > 0 && heard >= length * 0.9) -> TasteSignal.COMPLETED
            // Never really started (a failed load, a fast flick through): says nothing.
            heard < 1 -> null
            heard < 10 -> TasteSignal.SKIPPED_EARLY
            heard < 30 -> TasteSignal.SKIPPED_LATE
            length > 0 && heard >= length * 0.6 -> TasteSignal.COMPLETED
            else -> null
        }
        if (finished.backward && signal != TasteSignal.COMPLETED) return false
        if (signal != null) learn(signal, finished.song)
        when (signal) {
            TasteSignal.SKIPPED_EARLY, TasteSignal.SKIPPED_LATE -> skipStreak += finished.song
            TasteSignal.COMPLETED -> {
                skipStreak.clear()
                lastCompleted = finished.song
            }
            else -> {}
        }
        return skipStreak.size >= 3
    }

    /** "3:20" → 200 000 ms, for a track whose length the player never said. */
    private fun durationMs(song: Song): Long? {
        val parts = song.durationText?.split(":")?.map { it.trim().toLongOrNull() ?: return null } ?: return null
        if (parts.isEmpty()) return null
        return parts.fold(0L) { total, part -> total * 60 + part } * 1000
    }

    /**
     * Three skips in a row: those artists are set aside for the session. The
     * skipped tracks, for [direction]; the player drops what AutoPlay had queued.
     */
    @Synchronized
    fun takeSkips(): List<Song> {
        val skipped = skipStreak.toList()
        skipStreak.clear()
        moodAvoid = moodAvoid + skipped.flatMap { TasteProfile.artistKeys(it) }
        return skipped
    }

    /**
     * A real turn: another of the listener's taste groups, picked by a draw on
     * how each has fared, its seed set for the next AutoPlay batch. Without
     * one, the station starts again from the last track heard through.
     */
    @Synchronized
    fun direction(skipped: List<Song>): TasteDirection? {
        val turn = if (learning) ranker().newDirection(pool, skipped) else null
        if (turn != null) {
            moodAvoid = moodAvoid + turn.avoid
            moodSeed = turn.seed
            TasteProfile.shared.noteReason("Nouvelle direction : ${turn.label}", turn.seed.videoId)
            return turn
        }
        val last = lastCompleted
        if (last != null && skipped.none { QueueBuilder.isSameRecording(it, last) }) moodSeed = last
        return null
    }

    /** A new queue: a new session mood. */
    @Synchronized
    fun resetMood() {
        skipStreak.clear()
        moodAvoid = emptySet()
        moodSeed = null
        sinceFavourite = 0
    }

    /** Playing or not: the time heard is the time it played. */
    @Synchronized
    fun onPlaying(isPlaying: Boolean, song: Song?) {
        val now = SystemClock.elapsedRealtime()
        var current = track
        if (current == null && song != null) {
            current = TasteTrack(song)
            track = current
        }
        current ?: return
        if (isPlaying) {
            if (current.playingSince == null) current.playingSince = now
        } else {
            current.playingSince?.let { current.heardMs += now - it }
            current.playingSince = null
        }
    }

    /** The playing track's length, once the player knows it. */
    @Synchronized
    fun noteLength(durationMs: Long) {
        if (durationMs > 0) track?.lengthMs = durationMs
    }

    /** Ended by itself (not skipped): heard through, whatever the clock says. */
    @Synchronized
    fun noteEnded() {
        track?.ended = true
    }

    @Synchronized
    fun noteReplay() {
        val current = track ?: return
        if (current.replayed) return
        current.replayed = true
        learn(TasteSignal.REPLAYED, current.song)
    }

    /** Repeat-one came round: one more listen, and a replay the first time. */
    private fun noteLoop() {
        val current = track ?: return
        learn(TasteSignal.COMPLETED, current.song)
        current.heardMs = 0
        current.playingSince = current.playingSince?.let { SystemClock.elapsedRealtime() }
        noteReplay()
    }

    @Synchronized
    fun noteSeekBack() {
        val current = track ?: return
        if (current.seekedBack) return
        current.seekedBack = true
        learn(TasteSignal.SEEKED_BACK, current.song)
    }

    /** Turned up while it plays: a little in its favour, once a track. */
    @Synchronized
    fun noteLouder(isPlaying: Boolean) {
        val current = track ?: return
        if (!isPlaying || current.louder) return
        current.louder = true
        learn(TasteSignal.LOUDER, current.song)
    }

    /**
     * Going back to the track before: this one is not turned down for it
     * (unless heard through), and the one before counts as wanted again.
     */
    @Synchronized
    fun noteBackward() {
        track?.backward = true
        replayNext = true
    }
}
