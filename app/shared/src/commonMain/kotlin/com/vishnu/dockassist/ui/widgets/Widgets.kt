package com.vishnu.dockassist.ui.widgets

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.pager.VerticalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.protocol.DeckButton
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.state.arr
import com.vishnu.dockassist.state.num
import com.vishnu.dockassist.state.str
import com.vishnu.dockassist.ui.Card
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.LocalLook
import com.vishnu.dockassist.ui.Palette
import com.vishnu.dockassist.ui.Glyphs
import com.vishnu.dockassist.ui.Glyph
import kotlinx.coroutines.delay
import kotlinx.datetime.TimeZone
import kotlinx.datetime.toLocalDateTime
import kotlin.time.Clock

@Composable
fun Widget(cell: Cell, state: AppState) {
    when (cell.type) {
        // Stage 1
        "clock" -> ClockWidget(cell, state)
        "stat" -> StatTile(cell, state)
        "gauge" -> Gauge(cell, state)
        "chart" -> Chart(cell, state)
        "meters" -> Meters(state)
        "gpu" -> GpuDetails(state)
        "topprocs" -> TopProcs(cell, state)
        "processes" -> Processes(state)
        "media" -> MediaWidget(state)
        "volume" -> VolumeWidget(state)
        "sessions" -> SessionsWidget(state)
        "shortcuts" -> ShortcutGrid(cell, state)
        "button" -> BigButton(cell, state)
        // Time
        "analog" -> AnalogClock(cell)
        "wordclock" -> WordClock()
        "worldclock" -> WorldClocks(cell, state)
        "calendar" -> CalendarMonth(cell)
        "nextup" -> NextUp(state)
        "progress" -> TimeProgress(cell)
        "countdown" -> Countdown(cell)
        "pomodoro" -> Pomodoro(cell, state)
        "focushistory" -> FocusHistory(state)
        "timer" -> QuickTimer(cell, state)
        "stopwatch" -> Stopwatch(cell, state)
        "meeting-timer" -> MeetingTimer(cell, state)
        // Weather & sky
        "weather" -> WeatherNow(cell, state)
        "forecast" -> Forecast(cell, state)
        "sun" -> SunMoon(cell, state)
        "moon" -> MoonPhase()
        "air" -> AirQuality(cell, state)
        // Computer
        "lyrics" -> Lyrics(state)
        "radio" -> Radio(state)
        "spectrum" -> Spectrum(cell, state)
        "command" -> CommandOutput(cell, state)
        "trackpad" -> Trackpad(cell, state)
        "rules" -> Rules(state)
        "chargecare" -> ChargeCare(state)
        "onair" -> OnAir(state)
        "obs" -> Obs(state)
        "dictate" -> Dictate(state)
        "app-console" -> AppConsole(state)
        "steam-library", "steam" -> SteamLibrary(cell, state)
        "batteries" -> Batteries(state)
        "docker" -> Docker(state)
        "meeting-status" -> MeetingStatus(state)
        "discord", "discord-bar" -> Discord(state)
        "apps" -> AppDock(state)
        // AI & code
        "quotas" -> Quotas(cell, state)
        "quotaring" -> QuotaRing(cell, state)
        "codexbar" -> CodexBar(cell, state)
        "github" -> GitHub(state)
        "llama-swap" -> LlamaSwap(state)
        "prompts" -> Prompts(state)
        // Control Deck
        "pagebuttons" -> PageButtons(cell, state)
        "mixer", "audio-devices" -> Mixer(state)
        "mic" -> Mic(state)
        "ptt" -> PushToTalk(state)
        "audio-profiles" -> AudioProfiles(state)
        "soundboard" -> Soundboard(state)
        "emergency" -> EmergencyMute(state)
        "power" -> PowerButtons(state)
        "dial" -> Dial(cell, state)
        // Personal
        "agenda" -> Agenda(cell, state)
        "note" -> Note(cell, state)
        "checklist" -> Checklist(cell, state)
        "counter" -> Counter(cell, state)
        "water-intake" -> Water(cell, state)
        "breathe" -> Breathe(cell)
        "quote" -> Quote()
        "label" -> Title(cell)
        "battery" -> PhoneBatteryWidget(state)
        "pcswitch" -> Computers(state)
        "photos" -> PhotoFrame(cell, state)
        // Web & data
        "html" -> CustomHtml(cell, state)
        "ha" -> HomeAssistant(cell, state)
        "hadash" -> HaDashboard(cell, state)
        "push" -> PushedValue(cell, state)
        "inbox" -> Inbox(state)
        "feeds" -> Feeds(cell, state)
        "hackernews" -> HackerNews(cell, state)
        "exchange" -> Exchange(cell, state)
        "crypto" -> Crypto(cell, state)
        "stocks" -> Stocks(cell, state)
        "image" -> ImageWidget(cell, state)
        "camera" -> CameraWidget(cell, state)
        "mqtt" -> MqttStatus(state)
        "usb" -> UsbStatus(state)
        // Layout
        "stack" -> SmartStack(cell, state)
        else -> Card { Unavailable(t("This widget needs a newer DockAssist")) }
    }
}

internal val weekdays = listOf("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
internal val months = listOf("January", "February", "March", "April", "May", "June", "July", "August", "September",
                             "October", "November", "December")

/** 12- or 24-hour, from the widget or the panel settings. */
internal fun uses24h(cell: Cell?, state: AppState): Boolean =
    (cell?.opt("hours")?.takeIf { it.isNotEmpty() } ?: state.layout.value?.settings?.get("hours")) == "24"

internal fun zoneOf(id: String?): TimeZone =
    id?.takeIf { it.isNotBlank() }?.let { runCatching { TimeZone.of(it.trim()) }.getOrNull() } ?: TimeZone.currentSystemDefault()

/** Recomposes every second (or [everyMs]). */
@Composable
internal fun ticker(everyMs: Long = 1000): Long {
    var now by remember { mutableStateOf(Clock.System.now().toEpochMilliseconds()) }
    LaunchedEffect(everyMs) {
        while (true) {
            delay(everyMs - Clock.System.now().toEpochMilliseconds() % everyMs)
            now = Clock.System.now().toEpochMilliseconds()
        }
    }
    return now
}

internal fun hhmm(hour: Int, minute: Int, h24: Boolean, second: Int? = null): String {
    val h = if (h24) hour.toString().padStart(2, '0') else ((hour % 12).let { if (it == 0) 12 else it }).toString()
    return "$h:${minute.toString().padStart(2, '0')}" + (second?.let { ":" + it.toString().padStart(2, '0') } ?: "")
}

@Composable
fun ClockWidget(cell: Cell, state: AppState) {
    val now = ticker()
    val tz = zoneOf(cell.opt("tz"))
    val t = kotlin.time.Instant.fromEpochMilliseconds(now).toLocalDateTime(tz)
    val h24 = uses24h(cell, state)
    val secs = cell.flag("seconds")
    Card {
        BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            val size = minOf(maxHeight.value * 0.48f, maxWidth.value * (if (secs) 0.2f else 0.3f)).sp
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Row(verticalAlignment = Alignment.Bottom) {
                    Text(hhmm(t.hour, t.minute, h24, if (secs) t.second else null), color = Palette.text, fontSize = size,
                         fontWeight = FontWeight.Light, maxLines = 1)
                    if (!h24) Text(if (t.hour < 12) " AM" else " PM", color = Palette.dim, fontSize = (size.value * 0.22f).sp,
                                   modifier = Modifier.padding(bottom = (size.value * 0.18f).dp))
                }
                if (cell.flag("date", true)) {
                    Text("${t(weekdays[t.dayOfWeek.ordinal])}, ${t(months[t.month.ordinal])} ${t.day}", color = Palette.dim,
                         fontSize = (size.value * 0.2f).coerceAtLeast(12f).sp)
                }
                if (cell.flag("status")) StatusLine(state, (size.value * 0.16f).coerceAtLeast(11f))
            }
        }
    }
}

/** CPU · highest quota · weather, under the clock. */
@Composable
private fun StatusLine(state: AppState, size: Float) {
    val s by state.stats.collectAsState()
    val data by state.data.collectAsState()
    val parts = mutableListOf<String>()
    s?.let { parts += "CPU ${Fmt.pct(it.cpu)}" }
    data["quotas"].arr("providers").forEach { p ->
        p.arr("windows").firstOrNull()?.num("used")?.let { parts += "${p.str("name")} ${it.toInt()}%" }
    }
    Weather.cached()?.let { parts += it }
    if (parts.isNotEmpty()) Text(parts.joinToString("  ·  "), color = Palette.faint, fontSize = size.sp, maxLines = 1)
}

/** Night screen: a dim clock that wanders slowly (burn-in). */
@Composable
fun NightClock(now: Long) {
    val t = kotlin.time.Instant.fromEpochMilliseconds(now).toLocalDateTime(TimeZone.currentSystemDefault())
    val step = (now / 60_000) % 9
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val x = (maxWidth - 260.dp) * ((step % 3) / 2f)
        val y = (maxHeight - 120.dp) * ((step / 3) / 2f)
        Column(Modifier.offset(x, y).padding(12.dp)) {
            Text(hhmm(t.hour, t.minute, true), color = Palette.red.copy(alpha = 0.55f), fontSize = 72.sp, fontWeight = FontWeight.Light)
            Text("${t(weekdays[t.dayOfWeek.ordinal])} ${t.day}", color = Palette.red.copy(alpha = 0.35f), fontSize = 16.sp)
        }
    }
}

@Composable
fun ShortcutGrid(cell: Cell, state: AppState) {
    val deck by state.deck.collectAsState()
    val ids = (cell.opts["keys"] ?: cell.opts["ids"])?.split(',')?.map { it.trim() }?.filter { it.isNotEmpty() }
    val keys = if (ids.isNullOrEmpty()) deck else ids.mapNotNull { id -> deck.firstOrNull { it.id == id } }
    val cols = cell.int("columns", 4).coerceIn(1, 8)
    if (keys.isEmpty()) { Card { Unavailable(t("Add Control Deck keys in DockAssist on the Mac")) }; return }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val rows = (keys.size + cols - 1) / cols
        val gap = LocalLook.current.gap
        val h: Dp = ((maxHeight - gap * (rows - 1)) / rows).coerceAtMost(maxHeight)
        Column(verticalArrangement = Arrangement.spacedBy(gap)) {
            keys.chunked(cols).forEach { row ->
                Row(Modifier.fillMaxWidth().height(h), horizontalArrangement = Arrangement.spacedBy(gap)) {
                    row.forEach { k -> Box(Modifier.weight(1f).fillMaxSize()) { DeckKey(k, state, cell.flag("labels", true)) } }
                    repeat(cols - row.size) { Box(Modifier.weight(1f)) }
                }
            }
        }
    }
}

@Composable
fun BigButton(cell: Cell, state: AppState) {
    val deck by state.deck.collectAsState()
    val key = deck.firstOrNull { it.id == (cell.opts["key"] ?: cell.opts["id"]) } ?: deck.firstOrNull()
    if (key == null) Card { Unavailable(t("No key")) }
    else DeckKey(key, state, showLabel = cell.opts["showLabel"] != "false", hold = cell.flag("hold"))
}

/** Keys that need a hold, so a stray tap can't restart the Mac. */
private val holdKinds = setOf("restart", "shutdown", "logout", "sleep", "emptyTrash", "quitApp")

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun DeckKey(k: DeckButton, state: AppState, showLabel: Boolean = true, hold: Boolean = false) {
    // A clickable (not raw tap detection) so a page swipe that starts on a key never runs it.
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.94f else 1f)
    val color = Palette.parse(k.color)
    val needsHold = hold || k.kind in holdKinds
    BoxWithConstraints(
        Modifier.fillMaxSize().scale(scale).clip(RoundedCornerShape(LocalLook.current.radius)).background(color.copy(alpha = 0.85f))
            .combinedClickable(
                interactionSource = interaction, indication = null,
                onClick = {
                    if (needsHold) state.toast(t("Hold to confirm")) else { state.platform.device.haptic("tick"); state.runKey(k.id) }
                },
                onLongClick = if (needsHold) ({ state.platform.device.haptic("firm"); state.runKey(k.id) }) else null,
            )
            .padding(10.dp),
        contentAlignment = Alignment.Center,
    ) {
        val e = (minOf(maxWidth.value, maxHeight.value) * if (showLabel) 0.36f else 0.5f).coerceIn(16f, 64f)
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            when {
                Glyphs.has(k.icon) -> Glyph(k.icon!!, Palette.text, (e * 1.3f).dp)
                !k.emoji.isNullOrBlank() -> Text(k.emoji, fontSize = e.sp)
            }
            if (showLabel) Text(k.label, color = Palette.text, fontSize = (e * 0.36f).coerceIn(11f, 18f).sp,
                                fontWeight = FontWeight.Medium, textAlign = TextAlign.Center, maxLines = 2,
                                overflow = TextOverflow.Ellipsis)
        }
    }
}

/** Up to 12 widgets in one slot: swipe vertically or tap the dots; rotates on its own unless paused. */
@Composable
fun SmartStack(cell: Cell, state: AppState) {
    val kids = cell.children.orEmpty().filter { it.opts["off"] != "1" }
    if (kids.isEmpty()) { Card { Unavailable(t("Add cards to this Smart Stack in the editor")) }; return }
    val pager = rememberPagerState { kids.size }
    val every = cell.int("every", 15)
    LaunchedEffect(every, kids.size) {
        if (every <= 0 || kids.size < 2) return@LaunchedEffect
        while (true) {
            delay(every * 1000L)
            if (!pager.isScrollInProgress) pager.animateScrollToPage((pager.currentPage + 1) % kids.size)
        }
    }
    Box(Modifier.fillMaxSize()) {
        VerticalPager(pager, Modifier.fillMaxSize()) { i ->
            val k = kids[i]
            Widget(k.copy(w = cell.w, h = cell.h), state)
        }
        if (kids.size > 1) Column(Modifier.align(Alignment.CenterEnd).padding(end = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            kids.indices.forEach { i ->
                Box(Modifier.size(5.dp).clip(CircleShape).background(if (i == pager.currentPage) Palette.dim else Palette.line))
            }
        }
    }
}
