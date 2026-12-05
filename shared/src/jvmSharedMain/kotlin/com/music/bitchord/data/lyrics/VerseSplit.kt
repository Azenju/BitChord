package com.music.bitchord.data.lyrics

import kotlin.math.abs

/**
 * A verse translated in one piece, cut back over its lines.
 *
 * Translating line by line loses the sentence that runs across them ("I've
 * been waiting / for you all night" comes back as two halves that don't join
 * up). The verse is sent whole, so it reads as one; its answer is then cut at
 * word boundaries into as many pieces as the verse has lines, each piece about
 * as long, in proportion, as the line it stands for, a cut after punctuation
 * preferred when one is close.
 */
internal object VerseSplit {
    private val SPACES = Regex("\\s+")
    private const val PUNCTUATION = ",.;:!?…»)\""

    /**
     * Groups of line indices to translate together: the lines between blank
     * lines, section headers or a long pause, at most [MAX_LINES] at a time.
     * [texts] holds each line's lead text ("" for a gap), [times] its start.
     */
    fun verses(texts: List<String>, times: List<Long>, headers: List<Boolean>): List<List<Int>> {
        val verses = mutableListOf<List<Int>>()
        var current = mutableListOf<Int>()
        fun flush() {
            if (current.isNotEmpty()) verses += current
            current = mutableListOf()
        }
        texts.forEachIndexed { index, text ->
            if (text.isBlank()) {
                flush()
                return@forEachIndexed
            }
            if (headers[index]) {
                flush()
                verses += listOf(index)
                return@forEachIndexed
            }
            val last = current.lastOrNull()
            if (last != null) {
                val pause = times[index] - times[last]
                if (times[last] > 0 && pause > MAX_PAUSE_MS) flush()
            }
            if (current.size >= MAX_LINES) flush()
            current += index
        }
        flush()
        return verses
    }

    /**
     * [translated] cut into [lengths].size pieces, sized like the original
     * lines. Null when it has fewer words than there are lines.
     */
    fun split(translated: String, lengths: List<Int>): List<String>? {
        val count = lengths.size
        val text = translated.trim()
        if (count <= 1) return listOf(text)
        val words = text.split(SPACES).filter { it.isNotEmpty() }
        if (words.size < count) return null

        // Where each word ends, counting one space between words.
        val ends = IntArray(words.size)
        var length = 0
        words.forEachIndexed { index, word ->
            length += word.length + if (index > 0) 1 else 0
            ends[index] = length
        }
        val total = length.toDouble()
        val original = lengths.sumOf { it.coerceAtLeast(1) }.toDouble()
        // How far a cut may move to land after punctuation instead.
        val slack = total / count * 0.35

        val cuts = IntArray(count - 1)
        var sum = 0
        var previous = -1
        for (piece in 0 until count - 1) {
            sum += lengths[piece].coerceAtLeast(1)
            val target = total * sum / original
            val first = previous + 1
            // Leave at least one word for every piece still to come.
            val last = words.size - (count - piece)
            var best = first
            var bestCost = Double.MAX_VALUE
            for (index in first..last) {
                var cost = abs(ends[index] - target)
                if (words[index].last() in PUNCTUATION) cost -= slack
                if (cost < bestCost) {
                    bestCost = cost
                    best = index
                }
            }
            cuts[piece] = best
            previous = best
        }

        val pieces = ArrayList<String>(count)
        var start = 0
        for (cut in cuts) {
            pieces += words.subList(start, cut + 1).joinToString(" ")
            start = cut + 1
        }
        pieces += words.subList(start, words.size).joinToString(" ")
        return pieces
    }

    const val MAX_LINES = 8
    /** A pause this long between two lines ends the verse. */
    const val MAX_PAUSE_MS = 9_000L
}
