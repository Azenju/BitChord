package com.music.bitchord.ios

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.music.bitchord.playback.EqualizerPreset

/**
 * First milestone of the iOS port: proves the Kotlin → framework → Xcode → .ipa
 * chain end to end, and that code from :shared runs on the phone. The real
 * BitChord screens replace this once sharedUi's code moves to commonMain.
 */
@Composable
fun BitChordIosApp() {
    MaterialTheme(colorScheme = darkColorScheme()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(0xFF0B0B0F))
                .safeDrawingPadding()
                .padding(24.dp),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text("BitChord", color = Color.White, fontSize = 40.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(8.dp))
            Text("iOS — build de développement", color = Color(0xFFB0B0B8), fontSize = 16.sp)
            Spacer(Modifier.height(24.dp))
            Text(
                "Code partagé chargé : ${EqualizerPreset.entries.size} préréglages d'égaliseur",
                color = Color(0xFF8A8A95),
                fontSize = 13.sp,
            )
        }
    }
}
