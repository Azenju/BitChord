package com.music.bitchord.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.music.bitchord.data.model.QueueTier
import com.music.bitchord.data.model.Song
import com.music.bitchord.data.settings.AppSettings
import com.music.bitchord.data.taste.TasteDecay
import com.music.bitchord.data.taste.TasteProfile
import com.music.bitchord.data.taste.TasteRanker
import com.music.bitchord.data.taste.TasteSettings

/** How a learned score reads (BitChord iOS: tasteWords). */
internal fun tasteWords(value: Double): String = when {
    value >= 3 -> "Vous l'adorez"
    value >= 1 -> "Vous l'aimez bien"
    value >= 0.2 -> "Plutôt apprécié"
    value < -2 -> "Écarté"
    value < -0.2 -> "Plutôt évité"
    else -> "Pas encore d'avis"
}

/**
 * "Pourquoi ce titre ?" (BitChord iOS: WhyThisSongSheet): why the station
 * offered it, and what the profile holds about it, with the two ways to say
 * no from there.
 *
 * @param queue the player's queue, to tell a track the listener picked from
 *   one the algorithm did.
 */
@Composable
internal fun WhyThisSongDialog(
    song: Song,
    queue: List<Song>,
    onNotInterested: () -> Unit,
    onBlockArtist: () -> Unit,
    onDismiss: () -> Unit,
) {
    val enabled by AppSettings.recsEnabled.collectAsState()
    val state = remember(song.videoId) { TasteProfile.shared.snapshot() }
    val now = remember(song.videoId) { TasteProfile.nowSeconds() }
    val reason = remember(song.videoId) {
        TasteProfile.shared.reason(song.videoId)
            ?: if (queue.any { it.videoId == song.videoId && it.queueTier != QueueTier.AUTOPLAY }) {
                "Vous avez choisi ce titre vous-même : il ne vient pas d'une recommandation"
            } else {
                TasteRanker(state, now, null, TasteSettings.discovery, genres = { TasteSettings.genres(it) })
                    .score(song, 0, 1).reason
            }
    }
    val songValue = state.songs[song.videoId]?.value(now, TasteDecay.SONG) ?: 0.0
    val artistValue = TasteProfile.artistKeys(song)
        .mapNotNull { state.artists[it]?.value(now, TasteDecay.ARTIST) }
        .maxOrNull() ?: 0.0
    val genres = remember(song.artist) { TasteSettings.genres(song.artist) }
    val blocked = TasteProfile.artistKeys(song).any { state.blockedArtists[it] != null }
    val onSurface = MaterialTheme.colorScheme.onSurface

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            Modifier
                .width(ALERT_WIDTH + 30.dp)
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
                    text = "Pourquoi ce titre ?",
                    style = MaterialTheme.typography.bodyLarge.copy(fontSize = 17.sp, fontWeight = FontWeight.W600),
                    color = onSurface,
                    textAlign = TextAlign.Center,
                )
                Text(
                    text = song.title,
                    modifier = Modifier.padding(top = 4.dp),
                    style = MaterialTheme.typography.bodyMedium.copy(fontSize = 13.sp, lineHeight = 17.sp),
                    color = onSurface,
                    textAlign = TextAlign.Center,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (song.artist.isNotBlank()) {
                    Text(
                        text = song.artist,
                        style = MaterialTheme.typography.bodyMedium.copy(fontSize = 13.sp, lineHeight = 17.sp),
                        color = onSurface.copy(alpha = 0.6f),
                        textAlign = TextAlign.Center,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            AlertRule()
            Column(Modifier.heightIn(max = 360.dp).verticalScroll(rememberScrollState())) {
                if (!enabled) {
                    Text(
                        text = "Les recommandations personnalisées sont désactivées. " +
                            "Activez-les dans Réglages › Préférences de contenu.",
                        modifier = Modifier.padding(16.dp),
                        style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.sp),
                        color = onSurface.copy(alpha = 0.6f),
                    )
                } else {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            Icons.Rounded.AutoAwesome,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.size(20.dp),
                        )
                        Spacer(Modifier.width(12.dp))
                        Text(
                            text = reason,
                            style = MaterialTheme.typography.bodyLarge.copy(fontSize = 15.sp),
                            color = onSurface,
                        )
                    }
                    AlertRule()
                    Text(
                        text = "CE QUE BITCHORD A RETENU",
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp),
                        style = MaterialTheme.typography.labelSmall,
                        color = onSurface.copy(alpha = 0.6f),
                    )
                    WhyRow("Ce titre", tasteWords(songValue))
                    AlertRule(Modifier.padding(start = 16.dp))
                    WhyRow(song.artist.ifBlank { "L'artiste" }, if (blocked) "Bloqué" else tasteWords(artistValue))
                    if (genres.isNotEmpty()) {
                        AlertRule(Modifier.padding(start = 16.dp))
                        WhyRow("Genres", genres.take(2).joinToString(", "))
                    }
                }
            }
            AlertRule()
            if (enabled) {
                AlertAction(label = "Pas intéressé", emphasised = false, onClick = onNotInterested)
                AlertRule()
                if (!blocked && song.artist.isNotBlank()) {
                    AlertAction(
                        label = "Ne plus recommander cet artiste",
                        emphasised = false,
                        destructive = true,
                        onClick = onBlockArtist,
                    )
                    AlertRule()
                }
            }
            AlertAction(label = "Terminé", emphasised = true, onClick = onDismiss)
        }
    }
}

@Composable
private fun WhyRow(label: String, value: String) {
    val onSurface = MaterialTheme.colorScheme.onSurface
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = label,
            modifier = Modifier.weight(1f),
            style = MaterialTheme.typography.bodyLarge.copy(fontSize = 15.sp),
            color = onSurface.copy(alpha = 0.6f),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.width(12.dp))
        Text(
            text = value,
            style = MaterialTheme.typography.bodyLarge.copy(fontSize = 15.sp),
            color = onSurface,
            textAlign = TextAlign.End,
        )
    }
}
