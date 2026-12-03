package com.music.bitchord.data.listentogether

internal actual fun monotonicNowMs(): Long = System.nanoTime() / 1_000_000L
