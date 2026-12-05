package com.music.bitchord.data.taste

import com.music.bitchord.data.model.Song
import com.music.bitchord.playback.QueueBuilder
import java.util.Locale
import kotlin.math.sqrt
import kotlin.math.tanh
import kotlin.random.Random

/** The station, re-ranked for the listener (BitChord iOS: TasteRanker). */
class TasteRanker(
    val state: TasteState,
    val now: Double,
    val context: ListeningContext?,
    /** 0 sticks to what is known, 1 leans on what has never been heard. */
    val discovery: Double,
    /** Artists the listener has just been skipping: the session's mood moved away from them. */
    val avoidArtists: Set<String> = emptySet(),
    /** The track the station grew from, for "Pourquoi ce titre ?". */
    val seedTitle: String? = null,
    val genres: (String) -> List<String> = { emptyList() },
    /** The tracks just before the batch, oldest first: the batch does not open on their artist. */
    val recent: List<Song> = emptyList(),
    /** Where the exploration's dice come from (fixed in the tests). */
    val random: () -> Double = { Random.nextDouble() },
) {
    data class Scored(val song: Song, val score: Double, val reason: String)

    /**
     * How often a slot goes to an artist never heard (epsilon-greedy): the
     * slider sets it, and a draw from how the discoveries fared moves it, up
     * when they are liked, down when they are skipped (Thompson).
     */
    val exploreRate: Double
        get() {
            val stat = state.exploration ?: BetaStat()
            val luck = (stat.sample(random) / 0.5).coerceIn(0.3, 1.6)
            return (discovery * 0.5 * luck).coerceIn(0.0, 0.6)
        }

    /**
     * How alike two artists are from the listening: the cosine of their
     * co-occurrence rows, each counting itself, so being heard together and
     * being heard with the same others both bring them close.
     */
    fun likeness(a: String, b: String): Double {
        if (a == b) return 1.0
        val ra = state.cooc[a] ?: return 0.0
        val rb = state.cooc[b] ?: return 0.0
        val selfA = ra.values.maxOrNull() ?: 1.0
        val selfB = rb.values.maxOrNull() ?: 1.0
        var dot = (ra[b] ?: 0.0) * selfB + (rb[a] ?: 0.0) * selfA
        for ((key, v) in ra) {
            if (key == b || key == a) continue
            rb[key]?.let { dot += v * it }
        }
        val na = sqrt(ra.values.sumOf { it * it } + selfA * selfA)
        val nb = sqrt(rb.values.sumOf { it * it } + selfB * selfB)
        return if (na > 0 && nb > 0) dot / (na * nb) else 0.0
    }

    /** Neighbours by either road: named together (links) or heard together (likeness). */
    fun relatedness(a: String, b: String): Double {
        val link = state.links[TasteProfile.linkKey(a, b)]?.value(now, TasteDecay.LINK) ?: 0.0
        return maxOf(soft(maxOf(link, 0.0), 1.0), likeness(a, b))
    }

    fun soft(value: Double, scale: Double): Double = tanh(value / scale)

    /** The artists the listener loves most, with how much: chosen ones and the strongest learned. */
    val lovedArtists: List<Pair<String, Double>> by lazy {
        val out = HashMap<String, Double>()
        for (key in state.chosenArtists.keys) out[key] = CHOSEN_AFFINITY
        for ((key, a) in state.artists) {
            val v = a.value(now, TasteDecay.ARTIST)
            if (v > 1) out[key] = maxOf(out[key] ?: 0.0, v)
        }
        out.entries.sortedByDescending { it.value }.take(40).map { it.key to it.value }
    }

    /** How close an artist sits to the ones the listener loves (the links), and the closest one. */
    fun neighbourTerm(song: Song, loved: List<Pair<String, Double>>): Pair<Double, String?> {
        if (state.links.isEmpty() && state.cooc.isEmpty()) return 0.0 to null
        val keys = TasteProfile.artistKeys(song)
        var total = 0.0
        var best: Pair<Double, String>? = null
        for ((lovedKey, love) in loved) {
            if (lovedKey in keys) continue
            for (key in keys) {
                val r = relatedness(lovedKey, key)
                if (r <= 0.05) continue
                val part = r * soft(love, 4.0)
                total += part
                if (best == null || part > best.first) best = part to lovedKey
            }
        }
        // Named as it was picked, or from the key.
        return total to best?.let { state.chosenArtists[it.second]?.name ?: it.second.capitalizedWords() }
    }

    private data class ArtistTerms(val affinity: Double, val context: Double, val known: Boolean, val name: String)

    private fun artistTerms(song: Song): ArtistTerms {
        var best = Double.NEGATIVE_INFINITY
        var bestContext = 0.0
        var known = false
        for (key in TasteProfile.artistKeys(song)) {
            val chosen = state.chosenArtists[key] != null
            if (chosen) {
                known = true
                best = maxOf(best, CHOSEN_AFFINITY)
            }
            state.artists[key]?.let { a ->
                known = known || a.count > 0
                best = maxOf(best, a.value(now, TasteDecay.ARTIST) + if (chosen) CHOSEN_AFFINITY else 0.0)
            }
            if (context != null) {
                state.contextArtists["${context.key}#$key"]?.let { c ->
                    bestContext = maxOf(bestContext, c.value(now, TasteDecay.CONTEXT))
                }
            }
        }
        return ArtistTerms(if (best == Double.NEGATIVE_INFINITY) 0.0 else best, bestContext, known, song.artist)
    }

    private fun genreTerm(song: Song): Pair<Double, String?> {
        val names = genres(song.artist)
        var total = 0.0
        var top: Pair<Double, String>? = null
        for (name in names) {
            val v = state.genres[name.lowercase(Locale.ROOT)]?.value(now, TasteDecay.GENRE) ?: 0.0
            total += v
            if (top == null || v > top.first) top = v to name
        }
        return (if (names.isEmpty()) 0.0 else total / names.size) to top?.second
    }

    /** Whether a track is kept out of the station altogether. */
    fun isFiltered(song: Song): Boolean {
        if (TasteProfile.artistKeys(song).any { state.blockedArtists[it] != null }) return true
        val songValue = state.songs[song.videoId]?.value(now, TasteDecay.SONG) ?: 0.0
        return songValue <= REJECTED_BELOW
    }

    /** One track's score at [position] of [count] in YouTube's own order. */
    fun score(song: Song, position: Int, count: Int): Scored = score(song, position, count, lovedArtists)

    private fun score(song: Song, position: Int, count: Int, loved: List<Pair<String, Double>>): Scored {
        // YouTube's order is how close the track is to the seed: it stays the backbone.
        val prior = if (count > 1) 1 - position.toDouble() / (count - 1) else 1.0
        val songValue = state.songs[song.videoId]?.value(now, TasteDecay.SONG) ?: 0.0
        val artist = artistTerms(song)
        val albumValue = TasteProfile.albumKey(song)?.let { state.albums[it] }?.value(now, TasteDecay.ALBUM) ?: 0.0
        val (genreValue, genreName) = genreTerm(song)

        val songTerm = soft(songValue, 3.0) * 1.6
        val artistTerm = soft(artist.affinity, 4.0) * 1.4
        val albumTerm = soft(albumValue, 4.0) * 0.5
        val contextTerm = soft(artist.context, 3.0) * 1.0
        val genreTerm = soft(genreValue, 5.0) * 0.6
        val (neighbourValue, neighbourOf) = neighbourTerm(song, loved)
        val nearTerm = soft(neighbourValue, 1.5) * 0.9
        val familiar = songTerm + artistTerm + albumTerm + contextTerm + genreTerm + nearTerm
        val liked = maxOf(familiar, 0.0)
        val disliked = minOf(familiar, 0.0)
        val novelty = if (artist.known) (if (state.songs[song.videoId] == null) 0.3 else 0.0) else 1.0
        // Something new from an artist the listener loves: a track never
        // heard, off an album never heard (a new release, most of the time).
        val albumHeard = TasteProfile.albumKey(song)?.let { state.albums[it] != null } ?: false
        val fresh = artist.affinity > 1.5 && state.songs[song.videoId] == null && !albumHeard
        val freshTerm = if (fresh) 0.45 * (1 - discovery * 0.3) else 0.0
        // Put near the front time and again and never played: it is not drawing them.
        val offeredCount = state.offered[song.videoId]?.value(now, TasteDecay.OFFERED) ?: 0.0
        val ignoredTerm = if (songValue == 0.0 && offeredCount >= 3) -0.2 * minOf(offeredCount - 2, 4.0) else 0.0

        var total = prior + disliked * 1.5 + freshTerm + ignoredTerm +
            (1 - discovery) * liked * 1.5 +
            discovery * (novelty * 1.3 + liked * 0.3)
        val keys = TasteProfile.artistKeys(song)
        if (keys.any { it in avoidArtists }) total -= 1.5
        // The moment: calmer late at night, livelier on the road.
        val mood = context?.let { MomentMood.of(it) } ?: MomentMood.NEUTRAL
        val moodTerm = mood.fit(MomentMood.energy(song.title, genres(song.artist))) * 0.4
        total += moodTerm
        // Picked by hand: room for them whatever YouTube's order, less toward discovery.
        if (keys.any { state.chosenArtists[it] != null }) total += 0.5 * (1 - discovery * 0.5)
        val heard = state.lastPlayed[song.videoId]
        if (heard != null && songValue < 3) {
            val ago = now - heard
            if (ago < TasteDecay.DAY) total -= 2 else if (ago < RECENT_WINDOW) total -= 1
        }

        val reason = when {
            songTerm > 0.8 -> "Vous écoutez souvent ce titre"
            contextTerm > 0.35 && context != null -> "Vous écoutez souvent ${artist.name} ${context.label}"
            fresh -> "Du nouveau de ${artist.name}, que vous aimez"
            artistTerm > 0.5 -> "Vous aimez ${artist.name}"
            moodTerm > 0.2 -> mood.reason
            nearTerm > 0.25 && neighbourOf != null -> "Proche de $neighbourOf, que vous aimez"
            genreTerm > 0.25 && genreName != null -> "Proche de ce que vous écoutez : $genreName"
            !artist.known && discovery >= 0.4 -> "$DISCOVERY_REASON : un artiste que vous n'avez pas encore écouté"
            seedTitle != null -> "Dans la radio de « $seedTitle »"
            else -> "Suggéré par la radio YouTube Music"
        }
        return Scored(song, total, reason)
    }

    /**
     * The listener's favourites from [pool] that sit well next to [station]:
     * by an artist the station plays, or of a genre it plays, or by an artist
     * they listen to at this moment. Never one heard in the last three days,
     * already queued, turned down or set aside this session. Best first.
     */
    fun favourites(pool: List<Song>, station: List<Song>, excluding: List<Song>): List<Song> {
        val stationArtists = station.flatMap { TasteProfile.artistKeys(it) }.toSet()
        val stationGenres = station.flatMap { s -> genres(s.artist).map { it.lowercase(Locale.ROOT) } }.toSet()
        val seen = HashSet<String>()
        val scored = ArrayList<Pair<Song, Double>>()
        for (song in pool) {
            if (!seen.add(song.videoId)) continue
            if (isFiltered(song) || excluding.any { QueueBuilder.isSameRecording(it, song) }) continue
            val heard = state.lastPlayed[song.videoId]
            if (heard != null && now - heard < RECENT_WINDOW) continue
            val keys = TasteProfile.artistKeys(song)
            if (keys.any { it in avoidArtists }) continue
            val value = state.songs[song.videoId]?.value(now, TasteDecay.SONG) ?: 0.0
            if (value < FAVOURITE_FLOOR) continue
            var fit = 0.0
            if (keys.any { it in stationArtists }) fit += 2
            if (genres(song.artist).any { it.lowercase(Locale.ROOT) in stationGenres }) fit += 1
            if (keys.any { key ->
                    stationArtists.any { (state.links[TasteProfile.linkKey(it, key)]?.value(now, TasteDecay.LINK) ?: 0.0) > 0.5 }
                }
            ) {
                fit += 1
            }
            // Only one close to the station: its artists, their genre, or
            // artists linked to them. Loved at this hour is a bonus, never a
            // reason on its own, or a favourite from another mood slipped in
            // every few tracks (Julien, Android: the station must keep its mood).
            if (fit <= 0) continue
            if (context != null) {
                val moment = keys.mapNotNull {
                    state.contextArtists["${context.key}#$it"]?.value(now, TasteDecay.CONTEXT)
                }.maxOrNull() ?: 0.0
                if (moment > 1) fit += 1
            }
            scored += song to fit * 2 + soft(value, 4.0)
        }
        return scored.sortedByDescending { it.second }.map { it.first }
    }

    /**
     * The station in the listener's order: rejected tracks out, then a greedy
     * pick that spreads the artists and keeps genres flowing from one to the next.
     */
    fun rank(candidates: List<Song>): List<Scored> {
        val genreCache = HashMap<String, Set<String>>()
        for (song in candidates) {
            if (song.artist !in genreCache) {
                genreCache[song.artist] = genres(song.artist).map { it.lowercase(Locale.ROOT) }.toSet()
            }
        }
        val loved = lovedArtists
        val pool = candidates.withIndex()
            .filter { !isFiltered(it.value) }
            .map { score(it.value, it.index, candidates.size, loved) }
            .toMutableList()
        var lastArtists: List<String> = recent.lastOrNull()?.let { TasteProfile.artistKeys(it) }.orEmpty()
        var beforeLast: List<String> =
            if (recent.size > 1) TasteProfile.artistKeys(recent[recent.size - 2]) else emptyList()
        val picked = ArrayList<Scored>()
        val perArtist = HashMap<String, Int>()
        var lastGenres: Set<String> = emptySet()
        val epsilon = exploreRate
        val unknown: (Scored) -> Boolean = { item ->
            TasteProfile.artistKeys(item.song).none { key ->
                state.artists[key] != null || state.chosenArtists[key] != null
            }
        }
        while (pool.isNotEmpty()) {
            var bestIndex = 0
            var bestValue = Double.NEGATIVE_INFINITY
            // Now and then the slot goes to a discovery, the best one there is.
            val exploring = random() < epsilon && pool.any(unknown)
            for ((i, item) in pool.withIndex()) {
                if (exploring && !unknown(item)) continue
                var value = item.score
                val keys = TasteProfile.artistKeys(item.song)
                val repeats = keys.maxOfOrNull { perArtist[it] ?: 0 } ?: 0
                value -= 0.6 * repeats
                // Never the same artist twice in a row while another will do,
                // and rarely one track apart.
                if (keys.any { it in lastArtists }) value -= BACK_TO_BACK
                if (keys.any { it in beforeLast }) value -= 0.8
                val itemGenres = genreCache[item.song.artist].orEmpty()
                if (lastGenres.isNotEmpty() && lastGenres.any { it in itemGenres }) {
                    value += 0.3
                } else if (lastArtists.isNotEmpty() && lastArtists.any { last ->
                        keys.any { (state.links[TasteProfile.linkKey(last, it)]?.value(now, TasteDecay.LINK) ?: 0.0) > 0.5 }
                    }
                ) {
                    // No genres to go by: an artist heard as a neighbour of the last one flows as well.
                    value += 0.3
                }
                if (value > bestValue) {
                    bestValue = value
                    bestIndex = i
                }
            }
            var chosen = pool.removeAt(bestIndex)
            if (exploring) chosen = chosen.copy(reason = "$DISCOVERY_REASON : un artiste que vous n'avez pas encore écouté")
            for (key in TasteProfile.artistKeys(chosen.song)) perArtist[key] = (perArtist[key] ?: 0) + 1
            lastGenres = genreCache[chosen.song.artist].orEmpty()
            beforeLast = lastArtists
            lastArtists = TasteProfile.artistKeys(chosen.song)
            picked += chosen
        }
        return picked
    }

    companion object {
        /** The start of every discovery's reason, how its outcome is told apart. */
        const val DISCOVERY_REASON = "Découverte"

        /** A track heard this recently is held back (unless it is a favourite). */
        const val RECENT_WINDOW: Double = 3 * TasteDecay.DAY

        /** Below this a track is not offered again. */
        const val REJECTED_BELOW: Double = -3.0

        /**
         * What following the last track's artist costs: more than any score gap
         * but a real one, so it only happens when every track left is theirs.
         */
        const val BACK_TO_BACK: Double = 6.0

        /** An artist picked in "Artistes que vous aimez" counts as one loved, for good. */
        const val CHOSEN_AFFINITY: Double = 4.0

        /** Below this a track is not a favourite. */
        const val FAVOURITE_FLOOR: Double = 2.0

        /**
         * How many station tracks between two favourites: more the more
         * familiar the slider, none near the discovery end.
         */
        fun favouriteInterval(discovery: Double): Int? =
            if (discovery >= 0.9) null else 4 + Math.round(discovery * 8).toInt()
    }
}
