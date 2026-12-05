package com.music.bitchord.data.taste

import com.music.bitchord.data.model.HomeShelf
import com.music.bitchord.data.model.ShelfItem
import com.music.bitchord.data.model.Song
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId
import kotlin.math.abs

/**
 * The checks BitChord iOS runs on the same algorithm (Tools/AddonCheck,
 * groups "taste", "taste more" and "taste mixes"), one for one.
 */
class TasteProfileTest {

    private fun song(id: String, title: String, artist: String) =
        Song(videoId = id, title = title, artist = artist, thumbnailUrl = null, durationText = "3:00")

    private fun profile() = TasteProfile(file = null, isEnabled = { true }, discovery = { 0.3 }, genresOf = { emptyList() })

    private val day = TasteDecay.DAY
    private val now = 1_000 * day
    private val lovedSong = song("love1", "Loved", "Loved Band")
    private val hatedSong = song("hate1", "Hated", "Hated Band")
    private val station = listOf(
        song("s1", "Station One", "Stranger"),
        song("s2", "Another Hated", "Hated Band"),
        hatedSong,
        song("s3", "Deep Cut", "Loved Band"),
    )

    private fun ranker(
        state: TasteState,
        now: Double = this.now,
        context: ListeningContext? = null,
        discovery: Double = 0.3,
        recent: List<Song> = emptyList(),
        random: () -> Double = { 1.0 },
    ) = TasteRanker(state, now, context, discovery, recent = recent, random = random)

    @Test
    fun `a score fades over its half-life and adds up`() {
        var fading = Affinity().added(4.0, 0.0, 100.0)
        assertTrue(abs(fading.value(100.0, 100.0) - 2) < 0.001 && abs(fading.value(0.0, 100.0) - 4) < 0.001)
        fading = fading.added(1.0, 100.0, 100.0)
        assertTrue(abs(fading.score - 3) < 0.001 && fading.count == 2)
    }

    @Test
    fun `the station is re-ranked and filtered`() {
        val p = profile()
        repeat(4) { p.record(TasteSignal.COMPLETED, lovedSong, now = now - 5 * day) }
        p.record(TasteSignal.LIKED, lovedSong, now = now - 5 * day)
        p.record(TasteSignal.SKIPPED_EARLY, hatedSong, now = now)
        p.record(TasteSignal.NOT_INTERESTED, hatedSong, now = now)
        val familiar = ranker(p.snapshot(), discovery = 0.0).rank(station).map { it.song.videoId }
        assertFalse("a track turned down leaves the station", "hate1" in familiar)
        assertEquals("familiar leans on the artists the listener loves", "s3", familiar.first())
        assertEquals("a disliked artist sinks", "s2", familiar.last())
        val discovery = ranker(p.snapshot(), discovery = 1.0).rank(station).map { it.song.videoId }
        assertEquals("discovery leans on artists never heard", "s1", discovery.first())
    }

    @Test
    fun `a track heard an hour ago waits`() {
        val p = profile()
        p.record(TasteSignal.COMPLETED, station[0], now = now - 3600)
        val order = ranker(p.snapshot()).rank(listOf(station[0], song("n1", "New", "Newcomer"))).map { it.song.videoId }
        assertEquals("n1", order.first())
    }

    @Test
    fun `one artist does not play twice running`() {
        val spread = ranker(TasteState(), now = 0.0).rank(
            listOf(song("a1", "A1", "Alpha"), song("a2", "A2", "Alpha"), song("b1", "B1", "Beta")),
        ).map { it.song.videoId }
        assertEquals(listOf("a1", "b1", "a2"), spread)
    }

    @Test
    fun `a blocked artist is never offered`() {
        val state = TasteState()
        state.blockedArtists["stranger"] = "Stranger"
        assertTrue(ranker(state, now = 0.0).isFiltered(station[0]))
    }

    @Test
    fun `the listening moment`() {
        val evening = ListeningContext.at(0.0, ListeningRoute.HEADPHONES, ZoneId.of("UTC"))
        assertEquals("night", evening.slot)
        assertEquals("night|week|headphones", evening.key)
        assertEquals("la nuit, au casque", evening.label)
        val p = profile()
        p.record(TasteSignal.COMPLETED, lovedSong, context = evening, now = now)
        assertNotNull("listening learns the artist for the moment too", p.snapshot().contextArtists["night|week|headphones#loved band"])
        p.record(TasteSignal.LIKED, hatedSong, context = evening, now = now)
        assertNull("a like is not about the moment", p.snapshot().contextArtists["night|week|headphones#hated band"])
        p.reset()
        assertTrue("the profile resets", p.snapshot().isEmpty)
    }

    private val starred = song("star1", "Starred", "Fav Artist")
    private val mostPlayed = song("top1", "Most Played", "Fav Artist")

    @Test
    fun `seeded once from the likes and Replay`() {
        val p = profile()
        assertTrue("runs the first time", p.seedIfNeeded(listOf(starred), listOf(mostPlayed to 12), { emptyList() }, now))
        val seeded = p.snapshot()
        assertTrue(seeded.seeded && seeded.songs["star1"]?.score == 3.0)
        assertTrue(abs((seeded.songs["top1"]?.score ?: 0.0) - 4.5) < 0.001 && seeded.lastPlayed.isEmpty())
        assertFalse("never twice", p.seedIfNeeded(listOf(starred), emptyList(), { emptyList() }, now))
        p.reset()
        assertTrue(p.snapshot().seeded && p.snapshot().songs.isEmpty())
        assertFalse("a reset starts from zero", p.seedIfNeeded(listOf(starred), emptyList(), { emptyList() }, now))
    }

    @Test
    fun `favourites slipped into the station`() {
        val p = profile()
        p.seedIfNeeded(listOf(starred), listOf(mostPlayed to 12), { emptyList() }, now)
        val favStation = listOf(song("r1", "Radio Track", "Fav Artist"))
        val r = ranker(p.snapshot())
        assertEquals(listOf("top1", "star1"), r.favourites(listOf(starred, mostPlayed, lovedSong), favStation, emptyList()).map { it.videoId })
        assertTrue(r.favourites(listOf(starred), listOf(station[0]), emptyList()).isEmpty())
        assertEquals(listOf("star1"), r.favourites(listOf(starred, mostPlayed), favStation, listOf(mostPlayed)).map { it.videoId })
        p.record(TasteSignal.COMPLETED, starred, now = now - 3600)
        assertTrue(ranker(p.snapshot()).favourites(listOf(starred), favStation, emptyList()).none { it.videoId == "star1" })
        assertEquals(4, TasteRanker.favouriteInterval(0.0))
        assertEquals(6, TasteRanker.favouriteInterval(0.3))
        assertNull(TasteRanker.favouriteInterval(0.95))
    }

    private val pickStation = listOf(
        song("u1", "Unknown One", "Somebody"),
        song("u2", "Unknown Two", "Someone Else"),
        song("p1", "Picked Song", "Picked Star"),
    )

    @Test
    fun `artists picked by hand`() {
        val p = profile()
        p.choose(ChosenArtist("Picked Star", "UCp"), true)
        assertEquals("p1", ranker(p.snapshot()).rank(pickStation).first().song.videoId)
        assertEquals(listOf("Picked Star"), p.chosenArtists.map { it.name })
        p.choose(ChosenArtist("Picked Star", "UCp"), false)
        assertTrue(p.chosenArtists.isEmpty())
    }

    @Test
    fun `neighbours learned without genres`() {
        val p = profile()
        p.choose(ChosenArtist("Picked Star"), true)
        p.linkArtists("Picked Star", listOf("Someone Else"), now = now)
        val r = ranker(p.snapshot())
        val nearStation = listOf(pickStation[0], pickStation[1]) + (3..6).map { song("f$it", "Filler $it", "Filler $it") }
        assertEquals("u2", r.rank(nearStation).first().song.videoId)
        assertEquals("Proche de Picked Star, que vous aimez", r.score(pickStation[1], 0, 1).reason)
        assertNotNull(p.snapshot().links[TasteProfile.linkKey("picked star", "someone else")])
        assertEquals(TasteProfile.linkKey("a", "b"), TasteProfile.linkKey("b", "a"))

        val stationProfile = profile()
        stationProfile.rerank(pickStation, TasteRequest(seedTitle = "Seed", seedArtist = "Seed Artist"), now)
        val weak = stationProfile.snapshot().links[TasteProfile.linkKey("seed artist", "somebody")]?.score ?: 0.0
        stationProfile.record(TasteSignal.COMPLETED, pickStation[0], now = now)
        val strong = stationProfile.snapshot().links[TasteProfile.linkKey("seed artist", "somebody")]?.score ?: 0.0
        assertTrue("a station links a little, a full listen confirms it", weak > 0 && strong > weak + 0.5)
    }

    @Test
    fun `a batch does not open on the artist the queue ends with`() {
        val order = ranker(TasteState(), now = 0.0, recent = listOf(song("al1", "Alpha One", "Alpha")))
            .rank(listOf(song("al2", "Alpha Two", "Alpha"), song("be1", "Beta One", "Beta")))
            .map { it.song.videoId }
        assertEquals(listOf("be1", "al2"), order)
    }

    @Test
    fun `the station leans with the moment`() {
        val car = ListeningContext(15, true, ListeningRoute.CAR)
        val late = ListeningContext(23, false, ListeningRoute.SPEAKER)
        assertEquals(MomentMood.LIVELY, MomentMood.of(car))
        assertEquals(MomentMood.CALM, MomentMood.of(late))
        assertEquals(MomentMood.NEUTRAL, MomentMood.of(ListeningContext(15, true, ListeningRoute.SPEAKER)))
        assertTrue(MomentMood.energy("Piano Ballad (Acoustic)", emptyList()) < 0)
        assertTrue(MomentMood.energy("Club Remix", listOf("house")) > 0)
        assertEquals(0.0, MomentMood.energy("Song", emptyList()), 0.0)
        val calm = song("calm", "Night Piano", "Quiet One")
        val loud = song("loud", "Club Remix", "Loud One")
        val plain = song("plain", "Song", "Plain One")
        val lateOrder = ranker(TasteState(), now = 0.0, context = late, discovery = 0.0).rank(listOf(loud, calm, plain))
        val roadOrder = ranker(TasteState(), now = 0.0, context = car, discovery = 0.0).rank(listOf(calm, loud, plain))
        assertEquals("calm", lateOrder.first().song.videoId)
        assertEquals("loud", roadOrder.first().song.videoId)
    }

    @Test
    fun `only the algorithm's picks count in the week`() {
        val p = profile()
        val weekStation = listOf(song("w1", "W1", "Wa"), song("w2", "W2", "Wb"))
        p.rerank(weekStation, TasteRequest(), now)
        p.record(TasteSignal.COMPLETED, weekStation[0], now = now)
        p.record(TasteSignal.SKIPPED_EARLY, weekStation[1], now = now)
        p.record(TasteSignal.COMPLETED, lovedSong, now = now)
        val weeks = p.weeklyStats(4, now)
        assertEquals(4, weeks.size)
        assertEquals(WeekStat(1, 1), weeks.last().second)
        assertEquals(TasteProfile.weekKey(now), weeks.last().first)
        assertNull(WeekStat(3, 1).rate)
        assertEquals(0.8, WeekStat(4, 1).rate!!, 1e-9)
    }

    @Test
    fun `artists heard together are alike, both ways`() {
        val p = profile()
        fun co(artist: String, n: Int) = song("$artist$n", "T$n", artist)
        p.recordSequence(listOf(co("Ana", 1), co("Bo", 1), co("Ana", 2), co("Bo", 2), co("Cy", 1)))
        p.recordSequence(listOf(co("Dee", 1), co("Eli", 1)))
        val r = ranker(p.snapshot())
        assertTrue(r.likeness("ana", "bo") > 0.5)
        assertTrue(r.likeness("ana", "bo") > r.likeness("ana", "eli"))
        assertTrue(abs(r.likeness("ana", "bo") - r.likeness("bo", "ana")) < 1e-9)
    }

    @Test
    fun `exploration is learned`() {
        var beta = BetaStat()
        repeat(200) { beta = beta.recorded(true) }
        assertTrue(beta.a + beta.b <= 60.001 && beta.mean > 0.9)
        val state = TasteState()
        state.artists["known star"] = Affinity().added(5.0, 0.0, TasteDecay.ARTIST)
        val explored = ranker(state, now = 0.0, discovery = 1.0, random = { 0.0 })
            .rank(listOf(song("k1", "K", "Known Star"), song("n9", "N", "Nobody Yet")))
        assertEquals("n9", explored.first().song.videoId)
        assertTrue(explored.first().reason.startsWith(TasteRanker.DISCOVERY_REASON))
        assertEquals(0.0, ranker(state, now = 0.0, discovery = 0.0, random = { 0.0 }).exploreRate, 0.0)
        val good = TasteState(exploration = BetaStat(40.0, 5.0))
        val bad = TasteState(exploration = BetaStat(5.0, 40.0))
        assertTrue(
            ranker(good, now = 0.0, discovery = 0.5, random = { 0.5 }).exploreRate >
                ranker(bad, now = 0.0, discovery = 0.5, random = { 0.5 }).exploreRate,
        )
        val fresh = ranker(state, now = 0.0).score(song("new", "New One", "Known Star"), 0, 1)
        assertEquals("Du nouveau de Known Star, que vous aimez", fresh.reason)
    }

    @Test
    fun `offered time and again and never played, it sinks`() {
        val p = profile()
        val ignored = song("ig", "Ignored", "Somebody Else")
        for (d in 0 until 4) p.rerank(listOf(ignored), TasteRequest(), now + d * day)
        val r = ranker(p.snapshot(), now = now + 4 * day)
        assertTrue(r.score(ignored, 0, 1).score < r.score(song("other", "Other", "Somebody Else"), 0, 1).score)
    }

    @Test
    fun `Home's shelves in the listener's order, the lead kept`() {
        val state = TasteState()
        state.artists["known star"] = Affinity().added(5.0, 0.0, TasteDecay.ARTIST)
        fun shelf(title: String, subtitle: String) =
            HomeShelf(title = title, items = listOf(ShelfItem(title = "x", subtitle = subtitle, thumbnailUrl = null, videoId = null, browseId = null)))
        val order = ranker(state, now = 0.0).ordered(
            listOf(shelf("Lead", "Nobody"), shelf("Plain", "Nobody"), shelf("Loved", "Album • Known Star • 2020")),
            keepFirst = true,
        ).map { it.title }
        assertEquals(listOf("Lead", "Loved", "Plain"), order)
    }

    @Test
    fun `daily mixes and a change of direction`() {
        val p = profile()
        val groupA = (1..3).map { song("ma$it", "A$it", "Rock Hero") }
        val groupB = (1..3).map { song("mb$it", "B$it", "Jazz Queen") }
        p.seedIfNeeded(groupA + groupB, emptyList(), { emptyList() }, now)
        val mixRanker = ranker(p.snapshot(), random = { 0.9 })
        val twoMixes = mixRanker.dailyMixes(groupA + groupB)
        assertTrue("one mix per taste group", twoMixes.size == 2 && twoMixes.all { it.familiar.size == 3 })
        p.linkArtists("Rock Hero", listOf("Jazz Queen"), amount = 3.0, now = now)
        val joined = ranker(p.snapshot()).dailyMixes(groupA + groupB)
        assertTrue("related artists share a mix", joined.size == 1 && joined[0].keys.size == 2)
        val radio = (1..6).map { song("mr$it", "R$it", "Other $it") }
        val rockMix = twoMixes.first { "rock hero" in it.keys }
        val list = mixRanker.mixTracks(rockMix, radio, day = 3)
        val backToBack = list.zipWithNext().any { (a, b) ->
            TasteProfile.artistKeys(a).any { it in TasteProfile.artistKeys(b) }
        }
        assertTrue("spread out", list.size >= 6 && !backToBack)
        assertEquals("the same all day", list, mixRanker.mixTracks(rockMix, radio, day = 3))
        val turn = mixRanker.newDirection(groupA + groupB, groupA)
        assertEquals(listOf("jazz queen"), turn?.let { TasteProfile.artistKeys(it.seed) })
        assertTrue(turn?.avoid?.contains("rock hero") == true)
    }

    @Test
    fun `the profile survives a restart`() {
        val dir = kotlin.io.path.createTempDirectory("taste").toFile()
        val file = java.io.File(dir, "taste-profile.json")
        val p = TasteProfile(file, isEnabled = { true }, discovery = { 0.3 }, genresOf = { emptyList() })
        p.record(TasteSignal.LIKED, lovedSong, now = now)
        p.choose(ChosenArtist("Picked Star", "UCp"), true)
        Thread.sleep(2_600)
        val reopened = TasteProfile(file, isEnabled = { true }, discovery = { 0.3 }, genresOf = { emptyList() })
        assertEquals(3.0, reopened.snapshot().songs["love1"]?.score ?: 0.0, 1e-9)
        assertEquals(listOf("Picked Star"), reopened.chosenArtists.map { it.name })
        dir.deleteRecursively()
    }
}
