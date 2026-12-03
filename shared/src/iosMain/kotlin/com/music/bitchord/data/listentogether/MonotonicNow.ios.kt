package com.music.bitchord.data.listentogether

import kotlin.time.TimeSource

private val origin = TimeSource.Monotonic.markNow()

internal actual fun monotonicNowMs(): Long = origin.elapsedNow().inWholeMilliseconds
