package com.music.bitchord.data.listentogether

/**
 * Milliseconds on a monotonic clock — the default timeline [ServerClock] measures
 * against. The JVMs read `System.nanoTime`, exactly as before; iOS reads its own
 * monotonic clock. Only differences between two readings mean anything.
 */
internal expect fun monotonicNowMs(): Long
