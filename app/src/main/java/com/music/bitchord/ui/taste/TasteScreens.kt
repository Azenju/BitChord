package com.music.bitchord.ui.taste

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Explore
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import com.music.bitchord.data.YtMusicRepository
import com.music.bitchord.data.model.CARD_ART_PX
import com.music.bitchord.playback.QueueBuilder
import com.music.bitchord.data.model.SearchFilter
import com.music.bitchord.data.model.SearchResult
import com.music.bitchord.data.model.artworkAt
import com.music.bitchord.data.settings.AppSettings
import com.music.bitchord.data.stats.ArtistFacts
import com.music.bitchord.data.stats.ListeningStats
import com.music.bitchord.data.stats.ReplayPeriod
import com.music.bitchord.data.taste.BetaStat
import com.music.bitchord.data.taste.ChosenArtist
import com.music.bitchord.data.taste.TasteProfile
import com.music.bitchord.data.taste.WeekStat
import com.music.bitchord.data.taste.capitalizedWords
import com.music.bitchord.playback.TasteSession
import com.music.bitchord.ui.components.ALERT_CORNER
import com.music.bitchord.ui.components.ALERT_WIDTH
import com.music.bitchord.ui.components.AlertAction
import com.music.bitchord.ui.components.AlertRule
import com.music.bitchord.ui.components.IosSwitch
import com.music.bitchord.ui.components.SearchField
import com.music.bitchord.ui.components.tasteWords
import com.music.bitchord.ui.icons.SfIcons
import com.music.bitchord.ui.screens.DestructiveRow
import com.music.bitchord.ui.screens.ICON_GAP
import com.music.bitchord.ui.screens.ICON_SIZE
import com.music.bitchord.ui.screens.ROW_INSET
import com.music.bitchord.ui.screens.RowDivider
import com.music.bitchord.ui.screens.SettingsGroup
import com.music.bitchord.ui.screens.SettingsPageTitle
import com.music.bitchord.ui.screens.SettingsRow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

// The screens of "Recommandations personnalisées" (BitChord iOS: TasteViews.swift):
// its page in the settings, and "Artistes que vous aimez".

/**
 * Réglages › Préférences de contenu › Recommandations personnalisées
 * (BitChord iOS: RecommendationsPage).
 */
@Composable
fun RecommendationsScreen(
    contentPadding: PaddingValues,
    onOpenArtists: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val enabled by AppSettings.recsEnabled.collectAsStateWithLifecycle()
    val discovery by AppSettings.recsDiscovery.collectAsStateWithLifecycle()
    var state by remember { mutableStateOf(TasteProfile.shared.snapshot()) }
    var confirmReset by remember { mutableStateOf(false) }
    // Read again each time the page is shown or the option flips.
    LaunchedEffect(enabled) { state = TasteProfile.shared.snapshot() }
    val topArtists = remember(state) { TasteProfile.shared.topArtists(8) }
    val weeks = remember(state) { TasteProfile.shared.weeklyStats() }
    val chosenCount = state.chosenArtists.values.toSet().size

    Column(
        modifier = modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(contentPadding)
            .padding(bottom = 32.dp),
    ) {
        SettingsPageTitle("Recommandations")

        SettingsGroup(
            footer = "Désactivées, la radio suit l'ordre de YouTube Music, comme avant.",
        ) {
            val toggle = { on: Boolean ->
                AppSettings.setRecsEnabled(on)
                // Turned on: the profile starts from the liked songs and Replay.
                if (on) TasteSession.seedIfNeeded()
            }
            SettingsRow(
                icon = SfIcons.AutoAwesome,
                title = "Recommandations personnalisées",
                subtitle = "La radio et la lecture automatique apprennent de ce que vous écoutez, " +
                    "passez, aimez ou ajoutez à une playlist. Tout reste sur ce téléphone",
                trailing = { IosSwitch(checked = enabled, onCheckedChange = toggle) },
                onClick = { toggle(!enabled) },
            )
        }

        if (enabled) {
            SettingsGroup {
                SettingsRow(
                    icon = SfIcons.Groups,
                    title = "Artistes que vous aimez",
                    subtitle = "Choisissez-en quelques-uns : la radio leur fera plus de place, " +
                        "et à ceux qui leur ressemblent",
                    value = if (chosenCount > 0) "$chosenCount" else null,
                    onClick = onOpenArtists,
                )
            }

            SettingsGroup {
                DiscoveryRow(discovery)
            }

            TasteProgressGroup(weeks = weeks, exploration = state.exploration, discovery = discovery.toDouble())

            if (topArtists.isNotEmpty()) {
                SettingsGroup(header = "Vos artistes du moment") {
                    topArtists.forEachIndexed { index, (key, value) ->
                        if (index > 0) RowDivider()
                        PlainRow(key.capitalizedWords(), tasteWords(value))
                    }
                }
            }

            SettingsGroup(header = "Artistes bloqués") {
                if (state.blockedArtists.isEmpty()) {
                    Text(
                        text = "Aucun. « Ne plus recommander cet artiste » dans le menu d'un titre les ajoute ici.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = ROW_INSET, vertical = 14.dp),
                    )
                } else {
                    state.blockedArtists.entries.sortedBy { it.value }.forEachIndexed { index, entry ->
                        if (index > 0) RowDivider()
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .padding(start = ROW_INSET, end = ROW_INSET, top = 12.dp, bottom = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = entry.value,
                                modifier = Modifier.weight(1f),
                                style = MaterialTheme.typography.bodyLarge,
                                color = MaterialTheme.colorScheme.onBackground,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = "Débloquer",
                                style = MaterialTheme.typography.bodyLarge,
                                color = MaterialTheme.colorScheme.primary,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable {
                                        TasteProfile.shared.unblock(entry.key)
                                        state = TasteProfile.shared.snapshot()
                                    }
                                    .padding(horizontal = 6.dp, vertical = 2.dp),
                            )
                        }
                    }
                }
            }

            SettingsGroup(footer = "Efface tout ce qui a été appris, artistes bloqués compris.") {
                DestructiveRow(label = "Réinitialiser le profil", enabled = !state.isEmpty) {
                    confirmReset = true
                }
            }
        }
    }

    if (confirmReset) {
        ResetProfileAlert(
            onConfirm = {
                confirmReset = false
                TasteProfile.shared.reset()
                state = TasteProfile.shared.snapshot()
            },
            onDismiss = { confirmReset = false },
        )
    }
}

/** "Découverte": how far the radio strays from the known artists, Familier … Découverte. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DiscoveryRow(discovery: Float) {
    val colors = SliderDefaults.colors(
        thumbColor = MaterialTheme.colorScheme.primary,
        activeTrackColor = MaterialTheme.colorScheme.primary,
        inactiveTrackColor = MaterialTheme.colorScheme.outline,
    )
    Column(Modifier.padding(start = ROW_INSET, end = ROW_INSET, top = 12.dp, bottom = 8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(
                Icons.Rounded.Explore,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onBackground,
                modifier = Modifier.size(ICON_SIZE),
            )
            Spacer(Modifier.width(ICON_GAP))
            Column(Modifier.weight(1f)) {
                Text(
                    text = "Découverte",
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onBackground,
                )
                Text(
                    text = "Combien la radio vous fait découvrir de nouveaux artistes",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Spacer(Modifier.width(12.dp))
            Text(
                text = "${(discovery * 100).roundToInt()} %",
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Row(
            Modifier.padding(start = ICON_SIZE + ICON_GAP),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                "Familier",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Slider(
                value = discovery,
                onValueChange = { AppSettings.setRecsDiscovery((it * 20).roundToInt() / 20f) },
                valueRange = 0f..1f,
                steps = 19,
                colors = colors,
                track = { sliderState ->
                    SliderDefaults.Track(
                        sliderState = sliderState,
                        colors = colors,
                        drawStopIndicator = null,
                        drawTick = { _, _ -> },
                    )
                },
                modifier = Modifier
                    .weight(1f)
                    .padding(horizontal = 10.dp),
            )
            Text(
                "Découverte",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun PlainRow(label: String, value: String) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = ROW_INSET, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = label,
            modifier = Modifier.weight(1f),
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onBackground,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.width(12.dp))
        Text(
            text = value,
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.End,
        )
    }
}

/**
 * "L'algo s'améliore-t-il ?" (BitChord iOS: TasteProgressSection): the share of
 * its picks heard through, week by week.
 */
@Composable
private fun TasteProgressGroup(weeks: List<Pair<String, WeekStat>>, exploration: BetaStat?, discovery: Double) {
    val current = weeks.lastOrNull()?.second?.rate
    // The last week before this one with enough to say.
    val previous = weeks.dropLast(1).lastOrNull { it.second.rate != null }?.second?.rate
    val primary = MaterialTheme.colorScheme.primary
    val secondary = MaterialTheme.colorScheme.onSurfaceVariant

    SettingsGroup(header = "L'algo s'améliore-t-il ?") {
        Column(Modifier.padding(horizontal = ROW_INSET, vertical = 14.dp)) {
            if (current != null) {
                Row(verticalAlignment = Alignment.Bottom) {
                    Text(
                        text = "${(current * 100).roundToInt()} %",
                        style = MaterialTheme.typography.bodyLarge.copy(fontSize = 28.sp, fontWeight = FontWeight.Bold),
                        color = MaterialTheme.colorScheme.onBackground,
                    )
                    Spacer(Modifier.width(8.dp))
                    if (previous != null) {
                        val delta = ((current - previous) * 100).roundToInt()
                        Text(
                            text = when {
                                delta == 0 -> "stable"
                                delta > 0 -> "+$delta pts"
                                else -> "$delta pts"
                            },
                            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                            color = when {
                                delta > 0 -> Color(0xFF34C759)
                                delta < 0 -> Color(0xFFFF9500)
                                else -> secondary
                            },
                            modifier = Modifier.padding(bottom = 5.dp),
                        )
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = "par rapport à la semaine d'avant",
                            style = MaterialTheme.typography.bodySmall,
                            color = secondary,
                            modifier = Modifier.padding(bottom = 6.dp),
                        )
                    } else {
                        Text(
                            text = "cette semaine",
                            style = MaterialTheme.typography.bodySmall,
                            color = secondary,
                            modifier = Modifier.padding(bottom = 6.dp),
                        )
                    }
                }
            } else {
                Text(
                    text = "Pas encore assez d'écoutes cette semaine pour le dire.",
                    style = MaterialTheme.typography.bodyLarge,
                    color = secondary,
                )
            }
            Spacer(Modifier.height(12.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.Bottom) {
                weeks.forEachIndexed { index, (_, stat) ->
                    val last = index == weeks.lastIndex
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .height(70.dp)
                                .clip(RoundedCornerShape(3.dp))
                                .background(secondary.copy(alpha = 0.15f)),
                            contentAlignment = Alignment.BottomCenter,
                        ) {
                            val rate = (stat.rate ?: 0.0).toFloat()
                            if (rate > 0f) {
                                Box(
                                    Modifier
                                        .fillMaxWidth()
                                        .fillMaxHeight(rate)
                                        .clip(RoundedCornerShape(3.dp))
                                        .background(if (last) primary else primary.copy(alpha = 0.55f)),
                                )
                            }
                        }
                        Spacer(Modifier.height(4.dp))
                        Text(
                            text = if (last) "Cette sem." else "S-${weeks.lastIndex - index}",
                            style = MaterialTheme.typography.labelSmall.copy(fontSize = 9.sp),
                            color = secondary,
                            maxLines = 1,
                        )
                    }
                }
            }
            Spacer(Modifier.height(12.dp))
            Text(
                text = "Part des titres choisis par l'algo écoutés jusqu'au bout, plutôt que passés. " +
                    "Une semaine compte à partir de 5 titres.",
                style = MaterialTheme.typography.bodySmall,
                color = secondary,
            )
            if (exploration != null && exploration.a + exploration.b > 3) {
                val luck = (exploration.mean / 0.5).coerceIn(0.3, 1.6)
                val rate = (discovery * 0.5 * luck).coerceIn(0.0, 0.6)
                Spacer(Modifier.height(8.dp))
                Text(
                    text = "Découvertes réussies : ${(exploration.mean * 100).roundToInt()} %. " +
                        "La radio réserve en ce moment environ ${(rate * 100).roundToInt()} % des titres " +
                        "à des artistes que vous ne connaissez pas.",
                    style = MaterialTheme.typography.bodySmall,
                    color = secondary,
                )
            }
        }
    }
}

/** "Réinitialiser le profil ?", with the app's alert look. */
@Composable
private fun ResetProfileAlert(onConfirm: () -> Unit, onDismiss: () -> Unit) {
    val onSurface = MaterialTheme.colorScheme.onSurface
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            Modifier
                .width(ALERT_WIDTH)
                .clip(RoundedCornerShape(ALERT_CORNER))
                .background(MaterialTheme.colorScheme.surface),
        ) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 19.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    text = "Réinitialiser le profil ?",
                    style = MaterialTheme.typography.bodyLarge.copy(fontSize = 17.sp, fontWeight = FontWeight.W600),
                    color = onSurface,
                    textAlign = TextAlign.Center,
                )
                Text(
                    text = "Les recommandations repartiront de zéro.",
                    modifier = Modifier.padding(top = 4.dp),
                    style = MaterialTheme.typography.bodyMedium.copy(fontSize = 13.sp, lineHeight = 17.sp),
                    color = onSurface,
                    textAlign = TextAlign.Center,
                )
            }
            AlertRule()
            AlertAction(label = "Réinitialiser", emphasised = false, destructive = true, onClick = onConfirm)
            AlertRule()
            AlertAction(label = "Annuler", emphasised = true, onClick = onDismiss)
        }
    }
}

/** One artist on "Artistes que vous aimez". */
private data class ArtistChoice(val name: String, val browseId: String?, val thumbnailUrl: String?) {
    val id: String = QueueBuilder.artistSet(name).sorted().joinToString("+")
    val chosen: ChosenArtist get() = ChosenArtist(name = name, browseId = browseId, thumbnailUrl = thumbnailUrl)
}

/**
 * "Artistes que vous aimez" (Spotify's picker; BitChord iOS: FavouriteArtistsPage):
 * a grid of artists to tap; each one picked brings in a few like it, from
 * YouTube Music's "Fans might also like". Picked artists count as loved by the
 * recommendations, for good.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun FavouriteArtistsScreen(contentPadding: PaddingValues, modifier: Modifier = Modifier) {
    val artists = remember { mutableStateListOf<ArtistChoice>() }
    val chosen = remember { mutableStateListOf<String>() }
    val expanding = remember { mutableStateListOf<String>() }
    val expanded = remember { mutableStateListOf<String>() }
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<ArtistChoice>?>(null) }
    var searching by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current

    // The artists picked so far, then the ones most listened to, then the liked tracks' artists.
    LaunchedEffect(Unit) {
        if (artists.isNotEmpty()) return@LaunchedEffect
        val picked = TasteProfile.shared.chosenArtists.map { ArtistChoice(it.name, it.browseId, it.thumbnailUrl) }
        chosen.addAll(picked.map { it.id })
        val start = withContext(Dispatchers.IO) {
            val top = runCatching { ListeningStats.summary(ReplayPeriod.ALL_TIME) }.getOrNull()
                ?.artists.orEmpty().take(40)
                .map { ArtistChoice(it.title, it.browseId, it.artworkUrl) }
            val fromLikes = TasteSession.likedSongs.mapNotNull { song ->
                if (song.artist.isBlank()) return@mapNotNull null
                val credit = song.artists.firstOrNull()
                val name = credit?.name ?: song.artist
                ArtistChoice(name, credit?.browseId ?: song.artistId, ArtistFacts.imageFor(name))
            }
            val seen = HashSet<String>()
            (picked + top + fromLikes).filter { it.id.isNotEmpty() && seen.add(it.id) }.take(60)
        }
        artists.addAll(start)
    }

    // YouTube Music's "Fans might also like" for the artist, set in right after it.
    fun bringRelated(artist: ArtistChoice) {
        val browseId = artist.browseId ?: return
        if (artist.id in expanded || artist.id in expanding) return
        expanding.add(artist.id)
        scope.launch {
            try {
                val page = YtMusicRepository.artistLanding(browseId).getOrNull() ?: return@launch
                val shelf = page.sections.firstOrNull { shelf ->
                    shelf.items.isNotEmpty() && shelf.items.all { it.browseId?.startsWith("UC") == true }
                }
                val related = shelf?.items.orEmpty().map { ArtistChoice(it.title, it.browseId, it.thumbnailUrl) }
                if (related.isEmpty()) return@launch
                expanded.add(artist.id)
                TasteProfile.shared.linkArtists(artist.name, related.map { it.name })
                val shown = artists.map { it.id }.toSet()
                val fresh = related.filter { it.id.isNotEmpty() && it.id !in shown && it.id != artist.id }.take(6)
                if (fresh.isEmpty()) return@launch
                val at = artists.indexOfFirst { it.id == artist.id } + 1
                artists.addAll(at, fresh)
            } finally {
                expanding.remove(artist.id)
            }
        }
    }

    fun toggle(artist: ArtistChoice) {
        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        val picking = artist.id !in chosen
        if (picking) chosen.add(artist.id) else chosen.remove(artist.id)
        TasteProfile.shared.choose(artist.chosen, picking)
        if (!picking) return
        // A search result joins the grid, at the front.
        if (artists.none { it.id == artist.id }) artists.add(0, artist)
        bringRelated(artist)
    }

    fun search() {
        val text = query.trim()
        if (text.isEmpty()) {
            results = null
            return
        }
        searching = true
        scope.launch {
            val rows = YtMusicRepository.search(text, SearchFilter.ARTISTS).getOrNull().orEmpty()
            results = rows.mapNotNull { row ->
                val item = (row as? SearchResult.Browse)?.item ?: return@mapNotNull null
                if (!item.browseId.startsWith("UC")) return@mapNotNull null
                ArtistChoice(item.title, item.browseId, item.thumbnailUrl)
            }.filter { it.id.isNotEmpty() }
            searching = false
        }
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(contentPadding)
            .padding(horizontal = 16.dp)
            .padding(bottom = 32.dp)
            .animateContentSize(),
    ) {
        SearchField(
            query = query,
            onQueryChange = {
                query = it
                if (it.isEmpty()) results = null
            },
            onSubmit = ::search,
            placeholder = "Chercher un artiste",
            modifier = Modifier.padding(top = 8.dp),
        )
        Text(
            text = "Touchez les artistes que vous aimez. Chacun en fait apparaître d'autres du même genre, " +
                "et la radio leur fera plus de place.",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(start = 4.dp, end = 4.dp, top = 14.dp, bottom = 16.dp),
        )
        if (searching) {
            Box(Modifier.fillMaxWidth().padding(vertical = 16.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 2.5.dp)
            }
        }
        val found = results
        if (found != null) {
            GridTitle(if (found.isEmpty()) "Aucun artiste trouvé" else "Résultats")
            ArtistGrid(found, chosen, expanding, ::toggle)
            Spacer(Modifier.height(20.dp))
        }
        if (found == null || artists.isNotEmpty()) {
            if (found != null) GridTitle("Vos artistes")
            ArtistGrid(artists, chosen, expanding, ::toggle)
        }
    }
}

@Composable
private fun GridTitle(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.titleMedium,
        color = MaterialTheme.colorScheme.onBackground,
        modifier = Modifier.padding(start = 4.dp, bottom = 12.dp),
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ArtistGrid(
    list: List<ArtistChoice>,
    chosen: List<String>,
    expanding: List<String>,
    onTap: (ArtistChoice) -> Unit,
) {
    FlowRow(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceEvenly,
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        list.forEach { artist ->
            ArtistBubble(
                artist = artist,
                picked = artist.id in chosen,
                loading = artist.id in expanding,
                onTap = { onTap(artist) },
            )
        }
    }
}

/** A round photo with the name under it; a check once picked. */
@Composable
private fun ArtistBubble(artist: ArtistChoice, picked: Boolean, loading: Boolean, onTap: () -> Unit) {
    val scale by animateFloatAsState(if (picked) 0.94f else 1f, spring(dampingRatio = 0.7f), label = "pick")
    val primary = MaterialTheme.colorScheme.primary
    Column(
        Modifier
            .width(104.dp)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onTap,
            ),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(Modifier.size(96.dp), contentAlignment = Alignment.BottomEnd) {
            Box(
                Modifier
                    .fillMaxSize()
                    .scale(scale)
                    .clip(CircleShape)
                    .background(MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.2f)),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = artist.name.take(1).uppercase(),
                    style = MaterialTheme.typography.bodyLarge.copy(fontSize = 30.sp, fontWeight = FontWeight.SemiBold),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (artist.thumbnailUrl != null) {
                    AsyncImage(
                        model = artist.thumbnailUrl.artworkAt(CARD_ART_PX) ?: artist.thumbnailUrl,
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                if (picked) {
                    Box(Modifier.fillMaxSize().border(3.dp, primary, CircleShape))
                }
            }
            androidx.compose.animation.AnimatedVisibility(visible = picked, enter = scaleIn() + fadeIn(), exit = scaleOut() + fadeOut()) {
                Box(
                    Modifier
                        .size(26.dp)
                        .clip(CircleShape)
                        .background(Color.Black),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Rounded.CheckCircle,
                        contentDescription = null,
                        tint = Color.White,
                        modifier = Modifier.size(26.dp),
                    )
                }
            }
            if (!picked && loading) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            }
        }
        Spacer(Modifier.height(8.dp))
        Text(
            text = artist.name,
            style = MaterialTheme.typography.bodyMedium.copy(
                fontSize = 13.sp,
                fontWeight = if (picked) FontWeight.SemiBold else FontWeight.Normal,
            ),
            color = MaterialTheme.colorScheme.onBackground,
            textAlign = TextAlign.Center,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
