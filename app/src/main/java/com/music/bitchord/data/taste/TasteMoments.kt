package com.music.bitchord.data.taste

import com.music.bitchord.data.model.HomeShelf
import com.music.bitchord.data.model.Song
import com.music.bitchord.playback.QueueBuilder
import java.time.Instant
import java.time.ZoneId
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor
import kotlin.random.Random

// More of "Recommandations personnalisées" (BitChord iOS: Core/TasteMoments.swift):
// the station leaning with the moment, Home's shelves in the listener's order,
// and the daily mixes.

/**
 * What the moment asks of the station. There is no audio analysis to read a
 * track's energy from, so it is guessed from its genres and its title.
 */
enum class MomentMood {
    CALM, LIVELY, NEUTRAL;

    /** How well a track of that energy fits the moment, -1 to 1. */
    fun fit(energy: Double): Double = when (this) {
        CALM -> -energy
        LIVELY -> energy
        NEUTRAL -> 0.0
    }

    val reason: String
        get() = when (this) {
            CALM -> "Plus calme, pour la fin de soirée"
            LIVELY -> "Plus énergique, pour la route"
            NEUTRAL -> "Pour ce moment"
        }

    companion object {
        /** Late at night calm; on the road, or on the way to work, lively. */
        fun of(context: ListeningContext): MomentMood {
            if (context.route == ListeningRoute.CAR) return LIVELY
            if (context.hour >= 22 || context.hour < 6) return CALM
            if (!context.weekend && context.route == ListeningRoute.HEADPHONES && context.hour in 7 until 10) return LIVELY
            return NEUTRAL
        }

        val calmWords = listOf(
            "acoustic", "acoustique", "ambient", "ballad", "ballade", "bossa", "chill", "classical", "classique",
            "folk", "jazz", "lofi", "lo-fi", "lullaby", "piano", "singer-songwriter", "sleep", "slowed", "soul",
            "unplugged", "instrumental", "new age", "easy listening", "bolero", "chanson",
        )
        val livelyWords = listOf(
            "dance", "edm", "electro", "house", "techno", "trance", "drum and bass", "dnb", "dubstep", "hardstyle",
            "metal", "punk", "rock", "hip hop", "hip-hop", "rap", "trap", "drill", "reggaeton", "funk", "disco",
            "workout", "remix", "club", "sped up", "phonk", "pop punk", "grime",
        )

        /** From -1 (calm) to 1 (lively); 0 when nothing says. */
        fun energy(title: String, genres: List<String>): Double {
            var calm = 0
            var lively = 0
            val texts = genres.map { it.lowercase(Locale.ROOT) } + title.lowercase(Locale.ROOT)
            for (text in texts) {
                if (calmWords.any { text.contains(it) }) calm += 1
                if (livelyWords.any { text.contains(it) }) lively += 1
            }
            val total = calm + lively
            return if (total == 0) 0.0 else (lively - calm).toDouble() / total
        }
    }
}

/**
 * "Mix du jour": a handful of the listener's favourite artists, their close
 * neighbours, and tracks the radio finds around them (Daily Mix).
 */
data class DailyMix(
    val number: Int,
    /** The artists it is made of, as shown. */
    val artists: List<String>,
    val keys: List<String>,
    /** Tracks already loved by those artists. */
    val familiar: List<Song>,
    val artworkUrls: List<String>,
) {
    val title: String get() = "Mix du jour $number"
    val subtitle: String
        get() = when (artists.size) {
            0 -> ""
            1 -> artists[0]
            2 -> "${artists[0]} et ${artists[1]}"
            else -> "${artists[0]}, ${artists[1]} et plus"
        }
}

/** Three skips running: where the station turns, and what it now leaves aside. */
data class TasteDirection(val seed: Song, val label: String, val avoid: Set<String>)

private val YEAR = Regex("""\b(19|20)\d{2}\b""")

/** The year a card's subtitle names ("Album • Artist • 2024"), or 0. */
internal fun yearOf(subtitle: String): Int = YEAR.findAll(subtitle).lastOrNull()?.value?.toIntOrNull() ?: 0

/**
 * How much the listener is drawn to a card: its artists (learned, chosen, or
 * neighbours of loved ones) and, for a track, the track.
 */
fun TasteRanker.appeal(artist: String, videoId: String?, loved: List<Pair<String, Double>>): Double {
    val keys = QueueBuilder.artistSet(artist).sorted()
    if (keys.isEmpty()) return 0.0
    var best = 0.0
    for (key in keys) {
        var v = state.artists[key]?.value(now, TasteDecay.ARTIST) ?: 0.0
        if (state.chosenArtists[key] != null) v += TasteRanker.CHOSEN_AFFINITY
        if (state.blockedArtists[key] != null) v -= 6
        if (abs(v) > abs(best)) best = v
    }
    val song = Song(videoId = videoId ?: "", title = "", artist = artist, thumbnailUrl = null)
    val near = neighbourTerm(song, loved).first
    val track = videoId?.let { state.songs[it]?.value(now, TasteDecay.SONG) } ?: 0.0
    return soft(best, 4.0) + soft(near, 1.5) * 0.6 + soft(track, 3.0) * 0.5
}

/** A shelf's pull: its best few cards, as a shelf is judged at a glance. */
fun TasteRanker.appeal(shelf: HomeShelf, loved: List<Pair<String, Double>>): Double {
    val year = Instant.ofEpochMilli((now * 1000).toLong()).atZone(ZoneId.systemDefault()).year
    val values = shelf.items.take(12)
        .map { item ->
            val pull = appeal(item.subtitle, item.videoId, loved)
            // A release of this year by an artist the listener is drawn to: fresh.
            val fresh = pull > 0.3 && yearOf(item.subtitle) >= year
            pull + if (fresh) 0.3 else 0.0
        }
        .sortedDescending()
    val top = values.take(5)
    return if (top.isEmpty()) 0.0 else top.sum() / top.size
}

/**
 * Home's shelves, those the listener is drawn to first. A stable sort: shelves
 * that say nothing keep YouTube's order between them; [keepFirst] leaves the
 * lead shelf (YouTube's own picks) where it is.
 */
fun TasteRanker.ordered(shelves: List<HomeShelf>, keepFirst: Boolean): List<HomeShelf> {
    if (shelves.size <= 1) return shelves
    val loved = lovedArtists
    val head = if (keepFirst) shelves.take(1) else emptyList()
    val rest = shelves.drop(head.size)
    // Bucketed, so near-equal shelves keep their order.
    val sorted = rest.withIndex()
        .map { Triple(it.index, it.value, schoolbookRound(appeal(it.value, loved) * 4)) }
        .sortedWith(compareByDescending<Triple<Int, HomeShelf, Long>> { it.third }.thenBy { it.first })
    // Cards by blocked artists are left out.
    val cleaned = sorted.map { (_, shelf, _) ->
        shelf.copy(
            items = shelf.items.filterNot { item ->
                QueueBuilder.artistSet(item.subtitle).any { state.blockedArtists[it] != null }
            },
        )
    }
    return head + cleaned.filter { it.items.isNotEmpty() }
}

/** Halves away from zero, as Swift's `rounded()` does. */
private fun schoolbookRound(x: Double): Long = if (x >= 0) floor(x + 0.5).toLong() else -floor(-x + 0.5).toLong()

const val MAX_DAILY_MIXES = 4

/**
 * The listener's taste groups, one mix each. Greedy clustering of the loved
 * artists: the strongest not yet placed leads, the loved artists most related
 * to it (named together, or heard together) join it, then its closest
 * neighbours, heard or not.
 */
fun TasteRanker.dailyMixes(pool: List<Song>): List<DailyMix> {
    val loved = lovedArtists
    val used = HashSet<String>()
    val mixes = ArrayList<DailyMix>()
    val seen = HashSet<String>()
    val songs = pool.filter { seen.add(it.videoId) && !isFiltered(it) }
    // Everyone the profile links to anyone, as candidate neighbours.
    val linked = state.links.keys.flatMap { it.split("|") }.toSet() + state.cooc.keys

    for ((lead, _) in loved) {
        if (lead in used) continue
        if (mixes.size >= MAX_DAILY_MIXES) break
        val keys = mutableListOf(lead)
        keys += loved.map { it.first }
            .filter { it != lead && it !in used }
            .map { it to relatedness(lead, it) }
            .filter { it.second > 0.3 }
            .sortedByDescending { it.second }
            .take(3)
            .map { it.first }
        keys += linked
            .filter { it !in keys && it !in used && state.blockedArtists[it] == null }
            .map { it to relatedness(lead, it) }
            .filter { it.second > 0.45 }
            .sortedByDescending { it.second }
            .take(2)
            .map { it.first }
        val keySet = keys.toSet()
        val familiar = songs
            .filter { song -> TasteProfile.artistKeys(song).any { it in keySet } }
            .map { it to (state.songs[it.videoId]?.value(now, TasteDecay.SONG) ?: 0.0) }
            .filter { it.second > 0 }
            .sortedByDescending { it.second }
            .take(20)
            .map { it.first }
        // A mix needs something to start from: a loved track, or an artist picked by hand.
        if (familiar.isEmpty() && state.chosenArtists[lead] == null) continue
        used += keys
        val names = keys.map { key ->
            state.chosenArtists[key]?.name
                ?: songs.firstOrNull { TasteProfile.artistKeys(it) == listOf(key) }?.artist
                ?: key.capitalizedWords()
        }
        val art = familiar.mapNotNull { it.thumbnailUrl }.toMutableList()
        state.chosenArtists[lead]?.thumbnailUrl?.let { art.add(0, it) }
        mixes += DailyMix(
            number = mixes.size + 1,
            artists = names,
            keys = keys.toList(),
            familiar = familiar,
            artworkUrls = art.take(4),
        )
    }
    return mixes
}

/**
 * How alike two tracks are, for the diversity: the same artist is the same,
 * otherwise as related as their artists are.
 */
fun TasteRanker.trackLikeness(a: Song, b: Song): Double {
    val ka = TasteProfile.artistKeys(a)
    val kb = TasteProfile.artistKeys(b)
    if (ka.any { it in kb }) return 1.0
    var best = 0.0
    for (x in ka) for (y in kb) best = maxOf(best, relatedness(x, y))
    return best
}

/**
 * Picks in order by Maximal Marginal Relevance: each next track as relevant
 * as can be, less what it shares with the last few picked; never the artist
 * just played while another will do.
 */
fun TasteRanker.diversified(
    candidates: List<Pair<Song, Double>>,
    length: Int,
    lambda: Double = 0.7,
    balance: ((Song) -> Int)? = null,
): List<Song> {
    val pool = candidates.toMutableList()
    val out = ArrayList<Song>()
    var lastGroup: Int? = null
    while (out.size < length && pool.isNotEmpty()) {
        var bestIndex = 0
        var bestValue = Double.NEGATIVE_INFINITY
        val window = out.takeLast(4)
        for ((i, item) in pool.withIndex()) {
            val similar = window.maxOfOrNull { trackLikeness(it, item.first) } ?: 0.0
            var value = lambda * item.second - (1 - lambda) * similar
            val last = out.lastOrNull()
            if (last != null && TasteProfile.artistKeys(last).any { it in TasteProfile.artistKeys(item.first) }) {
                value -= TasteRanker.BACK_TO_BACK
            }
            // Known and new by turns, when the caller tells them apart.
            if (balance != null && lastGroup != null && balance(item.first) == lastGroup) value -= 0.25
            if (value > bestValue) {
                bestValue = value
                bestIndex = i
            }
        }
        val chosen = pool.removeAt(bestIndex)
        lastGroup = balance?.invoke(chosen.first)
        out += chosen.first
    }
    return out
}

/**
 * One mix's tracks: its loved tracks (in a new order every day) and what the
 * radio found around them, in the listener's order, spread by MMR.
 */
fun TasteRanker.mixTracks(mix: DailyMix, radio: List<Song>, day: Int, length: Int = 30): List<Song> {
    val seen = HashSet<String>()
    val familiar = mix.familiar.filter { seen.add(it.videoId) }
    val known = familiar.shuffled(Random(day.toLong() * 31 + mix.number))
    val fresh = rank(radio.filter { song -> familiar.none { QueueBuilder.isSameRecording(it, song) } })
        .filter { seen.add(it.song.videoId) }
    val knownIds = known.map { it.videoId }.toSet()
    val candidates = known.mapIndexed { i, song -> song to 0.9 - i * 0.01 } +
        fresh.map { it.song to soft(it.score, 3.0) }
    return diversified(candidates, length, balance = { if (it.videoId in knownIds) 0 else 1 })
}

/**
 * Three skips running: which way to turn. Each taste group the skips did not
 * touch, nor anything close to them, is a direction; a draw from how its
 * artists have fared (Thompson sampling, at this moment of the day too) picks
 * one, and its best loved track not heard lately starts the station again.
 * With it, the skipped artists' close neighbours to set aside as well, so the
 * station really turns.
 */
fun TasteRanker.newDirection(pool: List<Song>, skipped: List<Song>): TasteDirection? {
    val skippedKeys = skipped.flatMap { TasteProfile.artistKeys(it) }.toSet()
    if (skippedKeys.isEmpty()) return null
    val near = lovedArtists.map { it.first }
        .filter { key -> skippedKeys.any { relatedness(it, key) > 0.6 } }
        .toSet()
    val avoid = skippedKeys + near
    var best: Triple<Double, Song, DailyMix>? = null
    for (mix in dailyMixes(pool)) {
        if (mix.keys.any { it in avoid }) continue
        var a = 1.0
        var b = 1.0
        for (key in mix.keys) {
            val v = state.artists[key]?.value(now, TasteDecay.ARTIST) ?: 0.0
            a += maxOf(v, 0.0) / 2
            b += maxOf(-v, 0.0) / 2
            if (context != null) {
                state.contextArtists["${context.key}#$key"]?.value(now, TasteDecay.CONTEXT)?.let { c ->
                    a += maxOf(c, 0.0) / 2
                    b += maxOf(-c, 0.0) / 2
                }
            }
        }
        val seed = mix.familiar.firstOrNull { song ->
            skipped.none { QueueBuilder.isSameRecording(it, song) } &&
                (state.lastPlayed[song.videoId]?.let { now - it > TasteDecay.DAY } ?: true)
        } ?: continue
        val draw = BetaStat(a, b).sample(random)
        if (best == null || draw > best.first) best = Triple(draw, seed, mix)
    }
    val found = best ?: return null
    return TasteDirection(found.second, found.third.artists.firstOrNull() ?: found.second.artist, avoid)
}
