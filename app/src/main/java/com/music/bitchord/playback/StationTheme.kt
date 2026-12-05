package com.music.bitchord.playback

import com.music.bitchord.data.model.Song
import java.text.Normalizer
import java.util.Locale

/**
 * A station started from a song of a season keeps to that season: a Christmas
 * song's radio plays Christmas songs, not whatever YouTube Music drifts to
 * (Julien, 2026-12-05). Told by the title or the album, in the languages the
 * listeners here are likely to meet.
 */
enum class StationTheme(private val words: List<String>) {
    CHRISTMAS(
        listOf(
            "noel", "christmas", "xmas", "x-mas", "navidad", "natale", "weihnacht", "nadal",
            "santa claus", "jingle bell", "rudolph", "mistletoe", "sleigh", "silent night",
            "douce nuit", "petit papa", "minuit chretien", "il est ne le divin", "vive le vent",
            "winter wonderland", "holly jolly", "let it snow", "o holy night", "joy to the world",
            "deck the hall", "adeste fideles", "anges dans nos campagnes", "feliz navidad",
            "stille nacht", "o tannenbaum", "mon beau sapin", "white christmas", "noel blanc",
            "santa baby", "frosty the snowman", "little drummer boy", "hark the herald",
            "o come all ye faithful", "go tell it on the mountain", "have yourself a merry",
        ),
    );

    fun matches(song: Song): Boolean {
        val text = folded("${song.title} ${song.albumName.orEmpty()}")
        return words.any { word -> Regex("\\b${Regex.escape(word)}").containsMatchIn(text) }
    }

    companion object {
        /** The theme [song] belongs to, if any. */
        fun of(song: Song): StationTheme? = entries.firstOrNull { it.matches(song) }

        private val MARKS = Regex("\\p{Mn}+")

        private fun folded(text: String): String =
            MARKS.replace(Normalizer.normalize(text, Normalizer.Form.NFD), "").lowercase(Locale.ROOT)
    }
}
