package com.music.bitchord.data.taste

import com.music.bitchord.data.settings.AppSettings
import com.music.bitchord.data.stats.ArtistFacts

/** The option and its slider, read where they are needed (BitChord iOS: TasteSettings). */
object TasteSettings {
    /** "Recommandations personnalisées": off unless turned on. */
    val enabled: Boolean get() = AppSettings.recsEnabled.value

    /** "Familier ↔ Découverte", 0 to 1. */
    val discovery: Double get() = AppSettings.recsDiscovery.value.toDouble().coerceIn(0.0, 1.0)

    /** An artist's genres, when "Déterminer les genres" has found them (Last.fm). */
    fun genres(artist: String): List<String> = runCatching { ArtistFacts.genresFor(artist) }.getOrDefault(emptyList())
}
