package com.music.bitchord.playback

import com.music.bitchord.data.model.Song
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StationThemeTest {
    private fun song(title: String, album: String? = null) =
        Song(videoId = title, title = title, artist = "x", thumbnailUrl = null, albumName = album)

    @Test
    fun christmasSongsAreToldByTitleOrAlbum() {
        assertEquals(StationTheme.CHRISTMAS, StationTheme.of(song("Petit Papa Noël")))
        assertEquals(StationTheme.CHRISTMAS, StationTheme.of(song("Last Christmas")))
        assertEquals(StationTheme.CHRISTMAS, StationTheme.of(song("Let It Snow! Let It Snow! Let It Snow!")))
        assertEquals(StationTheme.CHRISTMAS, StationTheme.of(song("Feliz Navidad")))
        assertEquals(StationTheme.CHRISTMAS, StationTheme.of(song("Blue", album = "A Very Merry Christmas")))
    }

    @Test
    fun otherSongsHaveNoTheme() {
        assertNull(StationTheme.of(song("Let It Be")))
        assertNull(StationTheme.of(song("Bohemian Rhapsody")))
        // A word inside another one is not the word.
        assertFalse(StationTheme.CHRISTMAS.matches(song("Pantoufle", album = "Santana")))
        assertTrue(StationTheme.CHRISTMAS.matches(song("Noel")))
    }
}
