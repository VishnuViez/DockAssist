package com.vishnu.dockassist.ui.widgets

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.ui.Card
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.Palette
import com.vishnu.dockassist.ui.Glyph
import kotlinx.coroutines.delay
import kotlin.time.Clock

@Composable
private fun nowTicker(): Long {
    var now by remember { mutableLongStateOf(Clock.System.now().toEpochMilliseconds()) }
    LaunchedEffect(Unit) { while (true) { delay(500); now = Clock.System.now().toEpochMilliseconds() } }
    return now
}

@Composable
fun MediaWidget(state: AppState) {
    val np by state.nowPlaying.collectAsState()
    val art by state.artwork.collectAsState()
    val vol by state.volume.collectAsState()
    val now = nowTicker()
    Card(padding = 14) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val wide = maxWidth > maxHeight * 1.3f
            val n = np
            val image = n?.artwork?.let { art[it] }
            val artSize = if (wide) maxHeight else minOf(maxWidth, maxHeight * 0.5f)
            val content: @Composable (Modifier) -> Unit = { m ->
                Column(m, verticalArrangement = Arrangement.SpaceBetween) {
                    Column {
                        Text(n?.title ?: "Nothing playing", color = Palette.text, fontSize = 20.sp, fontWeight = FontWeight.SemiBold,
                             maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Label(listOfNotNull(n?.artist, n?.app).joinToString(" · ").ifEmpty { "Play something on the Mac" },
                              Palette.dim, 14.sp)
                    }
                    if (n != null) {
                        val dur = n.duration
                        val el = (n.elapsed ?: 0.0) + if (n.playing) (now - n.at) / 1000.0 else 0.0
                        if (dur != null && dur > 0) {
                            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Bar((el / dur).toFloat(), Palette.text.copy(alpha = 0.8f), height = 4.dp)
                                Row {
                                    Label(Fmt.clock(el.coerceAtMost(dur)), Palette.faint, 11.sp)
                                    Spacer(Modifier.weight(1f))
                                    Label("-" + Fmt.clock(dur - el), Palette.faint, 11.sp)
                                }
                            }
                        }
                    }
                    Controls(state, n?.playing == true, 44.dp)
                    vol?.let { VolumeRow(state, it.level, it.muted) }
                }
            }
            if (wide) {
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    Artwork(image, artSize)
                    content(Modifier.weight(1f).fillMaxHeight())
                }
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Artwork(image, artSize)
                    content(Modifier.fillMaxWidth().weight(1f))
                }
            }
        }
    }
}

@Composable
private fun Artwork(image: androidx.compose.ui.graphics.ImageBitmap?, size: Dp) {
    Box(Modifier.size(size).aspectRatio(1f).clip(RoundedCornerShape(14.dp))
        .background(Brush.linearGradient(listOf(Palette.purple.copy(alpha = 0.5f), Palette.blue.copy(alpha = 0.3f)))),
        contentAlignment = Alignment.Center) {
        if (image != null) Image(image, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Glyph("music", Palette.text.copy(alpha = 0.6f), size * 0.4f)
    }
}

@Composable
fun Controls(state: AppState, playing: Boolean, size: Dp) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically) {
        RoundButton(Glyph.Previous, size * 0.8f) { state.media("prev") }
        RoundButton(if (playing) Glyph.Pause else Glyph.Play, size, filled = true) { state.media("toggle") }
        RoundButton(Glyph.Next, size * 0.8f) { state.media("next") }
    }
}

@Composable
private fun RoundButton(g: Glyph, size: Dp, filled: Boolean = false, onClick: () -> Unit) {
    Box(Modifier.size(size).clip(CircleShape).background(if (filled) Palette.text else Palette.cardHi).clickable(onClick = onClick),
        contentAlignment = Alignment.Center) {
        GlyphIcon(g, if (filled) Palette.bg else Palette.text, Modifier.size(size * 0.42f))
    }
}

@Composable
internal fun VolumeRow(state: AppState, v: com.vishnu.dockassist.protocol.VolumeState?) {
    if (v == null) Unavailable("No volume control") else VolumeRow(state, v.level, v.muted)
}

@Composable
internal fun VolumeRow(state: AppState, level: Double, muted: Boolean) {
    var dragging by remember { mutableStateOf<Float?>(null) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(28.dp).clip(CircleShape).clickable { state.toggleMute() }, contentAlignment = Alignment.Center) {
            GlyphIcon(if (muted) Glyph.Muted else Glyph.Speaker, if (muted) Palette.red else Palette.dim, Modifier.size(18.dp))
        }
        Slider(
            value = dragging ?: level.toFloat(),
            onValueChange = { dragging = it },
            onValueChangeFinished = { dragging?.let { state.setVolume(it.toDouble()) }; dragging = null },
            colors = SliderDefaults.colors(thumbColor = Palette.text, activeTrackColor = Palette.text, inactiveTrackColor = Palette.line),
            modifier = Modifier.weight(1f).height(28.dp),
        )
    }
}

/** Volume on its own: slider (vertical feel through large hit areas), mute and steps. */
@Composable
fun VolumeWidget(state: AppState) {
    val vol by state.volume.collectAsState()
    Card {
        val v = vol
        if (v == null) { Unavailable("No volume control"); return@Card }
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween, horizontalAlignment = Alignment.CenterHorizontally) {
            Label(v.device ?: "Volume", Palette.dim)
            Text(if (v.muted) "Muted" else "${(v.level * 100).toInt()}%", color = if (v.muted) Palette.red else Palette.text,
                 fontSize = 26.sp, fontWeight = FontWeight.SemiBold)
            VolumeRow(state, v.level, v.muted)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                StepButton("−") { state.stepVolume(-1) }
                StepButton("+") { state.stepVolume(1) }
            }
        }
    }
}

@Composable
private fun StepButton(text: String, onClick: () -> Unit) {
    Box(Modifier.width(64.dp).height(40.dp).clip(RoundedCornerShape(12.dp)).background(Palette.cardHi).clickable(onClick = onClick),
        contentAlignment = Alignment.Center) {
        Text(text, color = Palette.text, fontSize = 22.sp)
    }
}
