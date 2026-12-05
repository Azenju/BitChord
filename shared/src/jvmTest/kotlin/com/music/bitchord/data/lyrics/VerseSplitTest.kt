package com.music.bitchord.data.lyrics

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class VerseSplitTest {
    @Test
    fun aVerseIsCutBackIntoItsLines() {
        val pieces = VerseSplit.split(
            "Je t'ai attendu toute la nuit, mais tu n'es jamais venue",
            listOf("I've been waiting".length, "for you all night,".length, "but you never came".length),
        )!!
        assertEquals(3, pieces.size)
        assertEquals("Je t'ai attendu toute la nuit, mais tu n'es jamais venue", pieces.joinToString(" "))
        // The cut lands after the comma.
        assert(pieces[1].endsWith("nuit,")) { pieces.toString() }
    }

    @Test
    fun everyLineGetsAtLeastOneWord() {
        val pieces = VerseSplit.split("Oh oh oh ouais", listOf(2, 2, 2, 4))!!
        assertEquals(listOf("Oh", "oh", "oh", "ouais"), pieces)
    }

    @Test
    fun tooFewWordsGivesUp() {
        assertNull(VerseSplit.split("Ouais", listOf(4, 4)))
    }

    @Test
    fun versesEndAtBlankLinesHeadersAndPauses() {
        val texts = listOf("[Couplet 1]", "a", "b", "", "c", "d", "e")
        val times = listOf(0L, 1_000, 3_000, 5_000, 6_000, 8_000, 30_000)
        val headers = listOf(true, false, false, false, false, false, false)
        assertEquals(
            listOf(listOf(0), listOf(1, 2), listOf(4, 5), listOf(6)),
            VerseSplit.verses(texts, times, headers),
        )
    }

    @Test
    fun longVersesAreCapped() {
        val texts = List(10) { "ligne $it" }
        val verses = VerseSplit.verses(texts, List(10) { it * 1_000L }, List(10) { false })
        assertEquals(listOf(VerseSplit.MAX_LINES, 10 - VerseSplit.MAX_LINES), verses.map { it.size })
    }
}
