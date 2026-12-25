package com.garethsprice.browntown

import android.Manifest
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color.TRANSPARENT
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle

private val Night = Color(0xFF160E09)
private val Bark = Color(0xFF3A2818)
private val Ember = Color(0xFFC7804A)
private val Cream = Color(0xFFF2E3CC)
private val FaintCream = Cream.copy(alpha = 0.75f)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(SystemBarStyle.dark(TRANSPARENT), SystemBarStyle.dark(TRANSPARENT))
        super.onCreate(savedInstanceState)
        Player.load(this)
        setContent {
            MaterialTheme(
                darkColorScheme(
                    primary = Ember, onPrimary = Night, background = Night, onBackground = Cream,
                    // The unfilled part of the slider and level bar, and the switch when off.
                    secondaryContainer = Bark, surfaceContainerHighest = Bark,
                ),
            ) {
                Screen()
            }
        }
    }
}

@Composable
private fun Screen() {
    val state by Player.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val button = @Composable { PlayButton(state.isPlaying || state.isWaiting) { Player.toggle(context) } }
    val controls = @Composable {
        Column(
            Modifier.widthIn(max = 420.dp).padding(horizontal = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                "Brown Town",
                Modifier.semantics { heading() },
                color = Cream, fontSize = 34.sp, fontFamily = FontFamily.Serif, fontWeight = FontWeight.SemiBold,
            )
            Text(
                state.phrase,
                Modifier.padding(top = 12.dp).heightIn(min = 72.dp),
                color = FaintCream, fontSize = 17.sp, fontFamily = FontFamily.Serif, textAlign = TextAlign.Center,
            )
            ToneSlider(state.tone) { Player.setTone(context, it) }
            RoomSwitch(state)
        }
    }

    Box(Modifier.fillMaxSize().background(Night).safeDrawingPadding(), Alignment.Center) {
        // A phone on its side is too short to stack everything.
        val config = LocalConfiguration.current
        if (config.orientation == Configuration.ORIENTATION_LANDSCAPE && config.screenHeightDp < 600) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(32.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                button()
                Box(Modifier.verticalScroll(rememberScrollState())) { controls() }
            }
        } else {
            Column(
                Modifier.verticalScroll(rememberScrollState()).padding(vertical = 24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(36.dp),
            ) {
                button()
                controls()
            }
        }
    }
}

@Composable
private fun PlayButton(isPlaying: Boolean, onClick: () -> Unit) {
    Box(
        Modifier
            .size(200.dp)
            .clip(CircleShape)
            .background(if (isPlaying) Ember.copy(alpha = 0.7f) else Ember)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = if (isPlaying) "Stop brown noise" else "Play brown noise" },
        Alignment.Center,
    ) {
        Icon(
            painterResource(if (isPlaying) R.drawable.ic_pause else R.drawable.ic_play),
            contentDescription = null,
            Modifier.size(96.dp),
            tint = Night,
        )
    }
}

@Composable
private fun ToneSlider(tone: Float, onChange: (Float) -> Unit) {
    Column(Modifier.padding(top = 16.dp)) {
        Slider(tone, onChange, Modifier.semantics { contentDescription = "Tone, from deeper to brighter" })
        Row(Modifier.fillMaxWidth()) {
            Text("Deeper", color = FaintCream, fontSize = 13.sp)
            Spacer(Modifier.weight(1f))
            Text("Brighter", color = FaintCream, fontSize = 13.sp)
        }
    }
}

@Composable
private fun RoomSwitch(state: PlayerState) {
    val context = LocalContext.current
    val askForMicrophone = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) {
            Player.setMatchesRoom(context, true)
        } else {
            Player.update { it.copy(notice = "To use this, allow the microphone in Settings > Apps > Brown Town.") }
        }
    }
    fun set(on: Boolean) {
        val allowed = context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        if (on && !allowed) askForMicrophone.launch(Manifest.permission.RECORD_AUDIO) else Player.setMatchesRoom(context, on)
    }

    Column(Modifier.fillMaxWidth().padding(top = 20.dp), Arrangement.spacedBy(8.dp)) {
        Row(
            Modifier.fillMaxWidth().toggleable(state.matchesRoom, role = Role.Switch, onValueChange = ::set),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Match the room", Modifier.weight(1f), color = Cream, fontSize = 17.sp)
            Switch(state.matchesRoom, onCheckedChange = null)
        }
        if (state.isListening) {
            val level by animateFloatAsState(state.roomLevel, tween(1_000), label = "level")
            LinearProgressIndicator(progress = { level }, Modifier.fillMaxWidth())
        }
        Text(state.roomStatus, Modifier.heightIn(min = 36.dp), color = FaintCream, fontSize = 13.sp)
    }
}
