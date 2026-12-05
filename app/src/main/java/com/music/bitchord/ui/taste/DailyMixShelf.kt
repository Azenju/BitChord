package com.music.bitchord.ui.taste

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import com.music.bitchord.data.YtMusicRepository
import com.music.bitchord.data.model.CARD_ART_PX
import com.music.bitchord.data.model.SearchFilter
import com.music.bitchord.data.model.SearchResult
import com.music.bitchord.data.model.Song
import com.music.bitchord.data.model.artworkAt
import com.music.bitchord.data.taste.DailyMix
import com.music.bitchord.data.taste.ListeningContext
import com.music.bitchord.data.taste.TasteDecay
import com.music.bitchord.data.taste.TasteProfile
import com.music.bitchord.data.taste.TasteRanker
import com.music.bitchord.data.taste.TasteSettings
import com.music.bitchord.data.taste.dailyMixes
import com.music.bitchord.data.taste.mixTracks
import com.music.bitchord.playback.TasteSession
import com.music.bitchord.ui.components.PAGE_GUTTER
import com.music.bitchord.ui.components.SHELF_CARD_WIDTH
import com.music.bitchord.ui.components.thumbnailBorder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * "Vos mix du jour" (Spotify's Daily Mix; BitChord iOS: DailyMixModel): one mix
 * per taste group, made on the phone from the profile, the radio filling in
 * around the loved tracks.
 */
object DailyMixModel {
    private val _mixes = MutableStateFlow<List<DailyMix>>(emptyList())
    val mixes: StateFlow<List<DailyMix>> = _mixes.asStateFlow()

    /** The mix being put together, its card showing a spinner. */
    private val _preparing = MutableStateFlow<Int?>(null)
    val preparing: StateFlow<Int?> = _preparing.asStateFlow()

    /** Today's tracks per mix, kept for the day. */
    private val made = HashMap<String, List<Song>>()
    private var builtOn: Int? = null

    val today: Int get() = (TasteProfile.nowSeconds() / TasteDecay.DAY).toInt()

    /** The groups, worked out again once a day (or when asked). */
    suspend fun refresh(pool: List<Song>, force: Boolean = false) {
        if (!TasteSettings.enabled) {
            _mixes.value = emptyList()
            return
        }
        val day = today
        if (!force && builtOn == day && _mixes.value.isNotEmpty()) return
        val state = TasteProfile.shared.snapshot()
        val built = withContext(Dispatchers.Default) {
            TasteRanker(state, TasteProfile.nowSeconds(), null, TasteSettings.discovery).dailyMixes(pool)
        }
        _mixes.value = built
        builtOn = day
    }

    /**
     * Puts the mix together (the radio of a loved track or two of its artists,
     * in the listener's order, spread by MMR) and hands it to [onReady].
     */
    fun play(
        mix: DailyMix,
        scope: CoroutineScope,
        context: ListeningContext?,
        onReady: (List<Song>) -> Unit,
        onFailed: () -> Unit,
    ) {
        val key = "$today#${mix.number}"
        made[key]?.takeIf { it.isNotEmpty() }?.let { return start(it, mix, onReady) }
        if (_preparing.value != null) return
        _preparing.value = mix.number
        scope.launch {
            try {
                val seeds = mix.familiar.take(1).toMutableList()
                // A second artist of the group widens the radio.
                mix.familiar.firstOrNull { song ->
                    seeds.none { seed ->
                        TasteProfile.artistKeys(seed).intersect(TasteProfile.artistKeys(song).toSet()).isNotEmpty()
                    }
                }?.let { seeds += it }
                val name = mix.artists.firstOrNull()
                if (seeds.isEmpty() && name != null) {
                    YtMusicRepository.search(name, SearchFilter.SONGS).getOrNull().orEmpty()
                        .firstNotNullOfOrNull { row ->
                            when (row) {
                                is SearchResult.Track -> row.song
                                is SearchResult.TopTrack -> row.song
                                else -> null
                            }
                        }
                        ?.let { seeds += it }
                }
                val radio = ArrayList<Song>()
                for (seed in seeds) {
                    radio += YtMusicRepository.radio(seed.videoId).getOrNull().orEmpty()
                }
                val tracks = withContext(Dispatchers.Default) {
                    TasteRanker(
                        state = TasteProfile.shared.snapshot(),
                        now = TasteProfile.nowSeconds(),
                        context = context,
                        discovery = TasteSettings.discovery,
                        genres = { TasteSettings.genres(it) },
                    ).mixTracks(mix, radio, today)
                }
                if (tracks.isEmpty()) {
                    onFailed()
                    return@launch
                }
                made[key] = tracks
                start(tracks, mix, onReady)
            } finally {
                _preparing.value = null
            }
        }
    }

    private fun start(tracks: List<Song>, mix: DailyMix, onReady: (List<Song>) -> Unit) {
        // The algorithm's picks: how they fare counts in the weekly figure.
        for (song in tracks) TasteProfile.shared.noteReason("Dans votre ${mix.title}", song.videoId)
        onReady(tracks)
    }
}

/** The mixes on Home, under Top Picks (BitChord iOS: DailyMixShelf). */
@Composable
fun DailyMixShelf(onPlay: (DailyMix) -> Unit) {
    val mixes by DailyMixModel.mixes.collectAsStateWithLifecycle()
    val preparing by DailyMixModel.preparing.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { DailyMixModel.refresh(TasteSession.pool) }
    if (mixes.isEmpty()) return
    Column(Modifier.fillMaxWidth().padding(bottom = 20.dp)) {
        Column(Modifier.padding(horizontal = PAGE_GUTTER, vertical = 10.dp)) {
            Text(
                text = "Vos mix du jour",
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.onBackground,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = "Vos artistes préférés et ceux qui leur ressemblent",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        LazyRow(
            contentPadding = PaddingValues(horizontal = PAGE_GUTTER),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(mixes, key = { it.number }) { mix ->
                DailyMixCard(mix = mix, preparing = preparing == mix.number, onClick = { onPlay(mix) })
            }
        }
    }
}

private val MIX_COLOURS = listOf(Color(0xFFE0533D), Color(0xFF3D7BE0), Color(0xFF2FA36B), Color(0xFFB04FD0))

/** A mix's sleeve: four of its tracks' covers, its number on a band of colour. */
@Composable
private fun DailyMixCard(mix: DailyMix, preparing: Boolean, onClick: () -> Unit, size: Dp = SHELF_CARD_WIDTH) {
    val colour = MIX_COLOURS[(mix.number - 1).mod(MIX_COLOURS.size)]
    val shape = RoundedCornerShape(12.dp)
    Column(Modifier.width(size).clickable(onClick = onClick)) {
        Box(
            Modifier
                .size(size)
                .clip(shape)
                .thumbnailBorder(shape),
            contentAlignment = Alignment.BottomStart,
        ) {
            val urls = mix.artworkUrls
            when {
                urls.size >= 4 -> Column(Modifier.fillMaxSize()) {
                    Row(Modifier.weight(1f)) {
                        Tile(urls[0], Modifier.weight(1f))
                        Tile(urls[1], Modifier.weight(1f))
                    }
                    Row(Modifier.weight(1f)) {
                        Tile(urls[2], Modifier.weight(1f))
                        Tile(urls[3], Modifier.weight(1f))
                    }
                }
                urls.isNotEmpty() -> Tile(urls[0], Modifier.fillMaxSize())
                else -> Box(Modifier.fillMaxSize().background(colour))
            }
            Text(
                text = "Mix ${mix.number}",
                style = MaterialTheme.typography.bodyLarge.copy(fontSize = 15.sp, fontWeight = FontWeight.Black),
                color = Color.White,
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colour.copy(alpha = 0.92f))
                    .padding(horizontal = 10.dp, vertical = 6.dp),
            )
            if (preparing) {
                Box(
                    Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.35f)),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(Modifier.size(28.dp), color = Color.White, strokeWidth = 2.5.dp)
                }
            }
        }
        Spacer(Modifier.height(10.dp))
        Text(
            text = mix.title,
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onBackground,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            text = mix.subtitle,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun Tile(url: String, modifier: Modifier) {
    AsyncImage(
        model = url.artworkAt(CARD_ART_PX) ?: url,
        contentDescription = null,
        contentScale = ContentScale.Crop,
        modifier = modifier.fillMaxSize(),
    )
}
