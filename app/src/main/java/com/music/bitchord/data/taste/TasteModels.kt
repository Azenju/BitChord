package com.music.bitchord.data.taste

import com.music.bitchord.data.model.Song
import kotlinx.serialization.Serializable
import java.time.DayOfWeek
import java.time.Instant
import java.time.ZoneId
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.pow
import kotlin.math.sqrt

// "Recommandations personnalisées", ported one for one from BitChord iOS
// (Core/TasteProfile.swift). An option on top of the station (QueueBuilder),
// off by default: what the listener does with each track is learned on the
// phone, and the radio YouTube Music offers is re-ranked and filtered with it
// before QueueBuilder takes its pick. Nothing leaves the phone.

/** What the station is asked for: the moment, and the session's mood. */
data class TasteRequest(
    val context: ListeningContext? = null,
    /** Artists the listener has just skipped several times in a row. */
    val avoidArtists: Set<String> = emptySet(),
    val seedTitle: String? = null,
    /** The seed's credit: the station's artists are learned as its neighbours. */
    val seedArtist: String? = null,
    /** The last tracks before the batch (the queue's tail): its first track should not be by the same artist. */
    val recent: List<Song> = emptyList(),
)

/** An artist picked in "Artistes que vous aimez". */
@Serializable
data class ChosenArtist(
    val name: String,
    val browseId: String? = null,
    val thumbnailUrl: String? = null,
)

/** What the listener did with a track, and how much it says. */
enum class TasteSignal(val weight: Double) {
    /** Skipped in its first 10 seconds. */
    SKIPPED_EARLY(-3.0),
    /** Skipped between 10 and 30 seconds in. */
    SKIPPED_LATE(-1.0),
    /** Heard to the end (or nearly). */
    COMPLETED(1.0),
    /** Started again, by hand or on repeat. */
    REPLAYED(2.5),
    /** Picked from a search. */
    SEARCHED(2.0),
    /** Added to a playlist. */
    PLAYLISTED(2.5),
    /** Liked. */
    LIKED(3.0),
    /** Taken back a little to hear a bit again. */
    SEEKED_BACK(0.6),
    /** Turned up while it played. */
    LOUDER(0.4),
    /** Taken out of the queue. */
    REMOVED(-2.0),
    /** "Pas intéressé", or "Je n'aime pas". */
    NOT_INTERESTED(-4.0),
    ;

    /**
     * Signals that come from listening, which say something about the moment
     * (the hour, the day, the output) and not only about the track.
     */
    val isListening: Boolean
        get() = when (this) {
            SKIPPED_EARLY, SKIPPED_LATE, COMPLETED, REPLAYED, SEEKED_BACK, LOUDER -> true
            else -> false
        }
}

/** Where the sound goes. */
enum class ListeningRoute(val key: String) {
    HEADPHONES("headphones"),
    SPEAKER("speaker"),
    CAR("car"),
    OTHER("other"),
}

/** When and how the listener is listening. */
data class ListeningContext(
    val hour: Int,
    val weekend: Boolean,
    val route: ListeningRoute,
) {
    /** Night (0–5), morning (6–11), afternoon (12–17), evening (18–23). */
    val slot: String
        get() = when (hour) {
            in 0 until 6 -> "night"
            in 6 until 12 -> "morning"
            in 12 until 18 -> "afternoon"
            else -> "evening"
        }

    val key: String get() = "$slot|${if (weekend) "weekend" else "week"}|${route.key}"

    /** The words "Pourquoi ce titre ?" uses for this moment. */
    val label: String
        get() {
            val time = when (slot) {
                "night" -> "la nuit"
                "morning" -> "le matin"
                "afternoon" -> "l'après-midi"
                else -> "le soir"
            }
            return when (route) {
                ListeningRoute.HEADPHONES -> "$time, au casque"
                ListeningRoute.CAR -> "$time, en voiture"
                ListeningRoute.SPEAKER -> "$time, sur le haut-parleur"
                ListeningRoute.OTHER -> if (weekend) "$time, le week-end" else time
            }
        }

    companion object {
        fun at(epochSeconds: Double, route: ListeningRoute, zone: ZoneId = ZoneId.systemDefault()): ListeningContext {
            val time = Instant.ofEpochMilli((epochSeconds * 1000).toLong()).atZone(zone)
            val day = time.dayOfWeek
            return ListeningContext(
                hour = time.hour,
                weekend = day == DayOfWeek.SATURDAY || day == DayOfWeek.SUNDAY,
                route = route,
            )
        }
    }
}

/** A score that fades: halved every `halfLife` seconds since it last moved. */
@Serializable
data class Affinity(
    val score: Double = 0.0,
    /** When it last moved (seconds since 1970). */
    val at: Double = 0.0,
    val count: Int = 0,
) {
    fun value(now: Double, halfLife: Double): Double {
        if (score == 0.0) return 0.0
        return score * 0.5.pow(maxOf(now - at, 0.0) / halfLife)
    }

    fun added(amount: Double, now: Double, halfLife: Double): Affinity =
        Affinity(score = value(now, halfLife) + amount, at = now, count = count + 1)
}

/** One signal added to the entry under [key], created when missing. */
internal fun MutableMap<String, Affinity>.add(key: String, amount: Double, now: Double, halfLife: Double) {
    this[key] = (this[key] ?: Affinity()).added(amount, now, halfLife)
}

/**
 * A success rate learned from few trials: Beta(a, b), drawn from for
 * Thompson sampling. Kept to about 60 trials so it follows the listener.
 */
@Serializable
data class BetaStat(val a: Double = 1.0, val b: Double = 1.0) {
    val mean: Double get() = a / (a + b)

    fun recorded(success: Boolean): BetaStat {
        var na = if (success) a + 1 else a
        var nb = if (success) b else b + 1
        val total = na + nb
        if (total > 60) {
            na *= 60 / total
            nb *= 60 / total
        }
        return BetaStat(na, nb)
    }

    /**
     * One draw: the mean, spread as much as the trials leave in doubt (the
     * normal approximation of the Beta, plenty here).
     */
    fun sample(random: () -> Double): Double {
        val n = a + b
        val sd = sqrt(a * b / (n * n * (n + 1)))
        val u1 = maxOf(random(), 1e-9)
        val u2 = random()
        val z = sqrt(-2 * ln(u1)) * cos(2 * Math.PI * u2)
        return (mean + sd * z).coerceIn(0.0, 1.0)
    }
}

/** One week of the algorithm's picks: heard through, or skipped. */
@Serializable
data class WeekStat(val completed: Int = 0, val skipped: Int = 0) {
    val total: Int get() = completed + skipped

    /** Share heard through, once there is enough to say. */
    val rate: Double? get() = if (total >= 5) completed.toDouble() / total else null
}

/** Everything learned, as it is saved. Copied whole by [TasteProfile.snapshot]. */
@Serializable
data class TasteState(
    val songs: HashMap<String, Affinity> = HashMap(),
    val artists: HashMap<String, Affinity> = HashMap(),
    val albums: HashMap<String, Affinity> = HashMap(),
    val genres: HashMap<String, Affinity> = HashMap(),
    /** An artist in one listening moment: "<context key>#<artist key>". */
    val contextArtists: HashMap<String, Affinity> = HashMap(),
    /** When each track was last heard (seconds since 1970). */
    val lastPlayed: HashMap<String, Double> = HashMap(),
    /** Never recommended again: artist key → the name as it was shown. */
    val blockedArtists: HashMap<String, String> = HashMap(),
    /** Whether the profile was started from the likes and Replay (once). */
    var seeded: Boolean = false,
    /**
     * Artists heard as neighbours, "a|b" (keys in order): found together in a
     * station, confirmed by listening, or named by YouTube's "Fans might also
     * like". It stands in for genres when there are none.
     */
    val links: HashMap<String, Affinity> = HashMap(),
    /** "Artistes que vous aimez": artist key → the artist. They do not fade. */
    val chosenArtists: HashMap<String, ChosenArtist> = HashMap(),
    /** How the tracks the algorithm picked fared, week by week ("2026-W49"). */
    val weekly: HashMap<String, WeekStat> = HashMap(),
    /**
     * Artists heard close together in the listening, a few tracks apart:
     * artist key → artist key → weight. Its rows, compared by cosine, are the
     * artists' learned likeness (item2vec's idea, kept to counts).
     */
    val cooc: HashMap<String, HashMap<String, Double>> = HashMap(),
    /** Tracks the station put near the front without them being played. */
    val offered: HashMap<String, Affinity> = HashMap(),
    /** How the discoveries fared: heard through or skipped. */
    var exploration: BetaStat? = null,
) {
    val isEmpty: Boolean
        get() = songs.isEmpty() && artists.isEmpty() && blockedArtists.isEmpty() &&
            chosenArtists.isEmpty() && links.isEmpty()

    /** A copy that shares nothing mutable with this one. */
    fun deepCopy(): TasteState = TasteState(
        songs = HashMap(songs),
        artists = HashMap(artists),
        albums = HashMap(albums),
        genres = HashMap(genres),
        contextArtists = HashMap(contextArtists),
        lastPlayed = HashMap(lastPlayed),
        blockedArtists = HashMap(blockedArtists),
        seeded = seeded,
        links = HashMap(links),
        chosenArtists = HashMap(chosenArtists),
        weekly = HashMap(weekly),
        cooc = HashMap(cooc.mapValues { HashMap(it.value) }),
        offered = HashMap(offered),
        exploration = exploration,
    )
}

object TasteDecay {
    const val DAY: Double = 24.0 * 3600
    const val SONG = 60 * DAY
    const val ARTIST = 45 * DAY
    const val ALBUM = 45 * DAY
    const val GENRE = 60 * DAY
    const val CONTEXT = 30 * DAY
    const val LINK = 120 * DAY
    const val OFFERED = 30 * DAY
}

/** "picked star" → "Picked Star": an artist key as a name to show. */
fun String.capitalizedWords(): String =
    split(" ").joinToString(" ") { word -> word.replaceFirstChar { it.uppercase() } }
