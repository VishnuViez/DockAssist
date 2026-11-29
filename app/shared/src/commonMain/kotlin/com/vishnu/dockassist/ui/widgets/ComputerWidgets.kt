package com.vishnu.dockassist.ui.widgets

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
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
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.net.PublicHttp
import com.vishnu.dockassist.net.rememberFetched
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.state.arr
import com.vishnu.dockassist.state.bool
import com.vishnu.dockassist.state.error
import com.vishnu.dockassist.state.get
import com.vishnu.dockassist.state.long
import com.vishnu.dockassist.state.num
import com.vishnu.dockassist.state.str
import com.vishnu.dockassist.ui.Card
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.LocalLook
import com.vishnu.dockassist.ui.Palette
import com.vishnu.dockassist.ui.GlyphLabel
import com.vishnu.dockassist.ui.Glyph
import kotlinx.coroutines.delay
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.pow
import kotlin.time.Clock

private fun nowMs() = Clock.System.now().toEpochMilliseconds()

fun urlEncode(s: String): String = buildString {
    for (b in s.encodeToByteArray()) {
        val c = b.toInt() and 0xFF
        if (c in 'a'.code..'z'.code || c in 'A'.code..'Z'.code || c in '0'.code..'9'.code || c == '-'.code || c == '_'.code ||
            c == '.'.code || c == '~'.code) append(c.toChar()) else append('%' + c.toString(16).uppercase().padStart(2, '0'))
    }
}

@Composable
internal fun Needs(feature: String, state: AppState, what: String, content: @Composable () -> Unit) {
    val caps by state.caps.collectAsState()
    if (caps.has(feature)) content() else Card { Unavailable(what) }
}

// MARK: Media extras

@Composable
fun Lyrics(state: AppState) {
    val np by state.nowPlaying.collectAsState()
    val now = ticker(250)
    val n = np
    val lines = rememberFetched("lrc:${n?.title}:${n?.artist}", 24 * 3_600_000L) {
        if (n == null) return@rememberFetched null
        val url = "https://lrclib.net/api/get?track_name=${urlEncode(n.title)}&artist_name=${urlEncode(n.artist.orEmpty())}" +
            (n.album?.let { "&album_name=${urlEncode(it)}" } ?: "") + (n.duration?.let { "&duration=${it.toInt()}" } ?: "")
        val lrc = PublicHttp.json(url).str("syncedLyrics") ?: return@rememberFetched emptyList()
        lrc.lines().mapNotNull { l ->
            val m = Regex("""\[(\d+):(\d+(?:\.\d+)?)]\s?(.*)""").find(l) ?: return@mapNotNull null
            (m.groupValues[1].toDouble() * 60 + m.groupValues[2].toDouble()) to m.groupValues[3]
        }
    }
    Card(padding = 14) {
        when {
            n == null -> Unavailable(t("Nothing playing"))
            lines == null -> Unavailable(t("Looking for lyrics…"))
            lines.isEmpty() -> Unavailable(t("No synced lyrics for this track"))
            else -> {
                val pos = (n.elapsed ?: 0.0) + if (n.playing) (now - n.at) / 1000.0 else 0.0
                val i = lines.indexOfLast { it.first <= pos }.coerceAtLeast(0)
                Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                    lines.getOrNull(i - 1)?.let { Text(it.second, color = Palette.faint, fontSize = 14.sp, textAlign = TextAlign.Center, maxLines = 2) }
                    Text(lines[i].second.ifEmpty { "• • •" }, color = Palette.text, fontSize = 20.sp, fontWeight = FontWeight.Medium,
                         textAlign = TextAlign.Center, modifier = Modifier.padding(vertical = 8.dp))
                    lines.getOrNull(i + 1)?.let { Text(it.second, color = Palette.dim, fontSize = 14.sp, textAlign = TextAlign.Center, maxLines = 2) }
                }
            }
        }
    }
}

@Composable
fun Radio(state: AppState) {
    val data by state.data.collectAsState()
    val r = data["radio"]
    val current = r.str("current")
    Card {
        Column(Modifier.fillMaxSize()) {
            Title(t("Radio"), r.str("state")?.let { t(it) })
            r.str("title")?.let { GlyphLabel("music", it, Palette.green, 12.sp) }
            LazyColumn(Modifier.weight(1f).padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                items(r.arr("stations")) { s ->
                    val id = s.str("id").orEmpty()
                    val on = id == current
                    Text(s.str("name").orEmpty(), color = if (on) Palette.green else Palette.text, fontSize = 14.sp,
                         modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).background(if (on) Palette.cardHi else Palette.card)
                             .clickable { state.actLater("radio", if (on) "stop" else "play", mapOf("id" to id)) }.padding(8.dp))
                }
            }
            if (current != null) Slider((r.num("volume") ?: 0.8).toFloat(), { state.actLater("radio", "volume", mapOf("level" to it.toString())) })
        }
    }
}

@Composable
fun Spectrum(cell: Cell, state: AppState) {
    val data by state.data.collectAsState()
    val s = data["spectrum"]
    val bands = s.arr("bands").map { it.num()?.toFloat() ?: 0f }
    val accent = LocalLook.current.accent ?: Palette.green
    Card(padding = 8) {
        if (s.error != null) { Unavailable(s.error!!); return@Card }
        val led = cell.opt("look", "led") == "led"
        Canvas(Modifier.fillMaxSize()) {
            val n = bands.size.coerceAtLeast(32)
            val bw = size.width / n
            bands.forEachIndexed { i, v ->
                val h = size.height * v
                if (led) {
                    val seg = size.height / 16
                    val lit = (v * 16).toInt()
                    for (k in 0 until lit) {
                        val c = when { k >= 13 -> Palette.red; k >= 10 -> Palette.amber; else -> accent }
                        drawRect(c, Offset(i * bw + 1, size.height - (k + 1) * seg + 1), Size(bw - 2, seg - 2))
                    }
                } else {
                    drawRoundRect(accent, Offset(i * bw + 1, size.height - h), Size(bw - 2, h), CornerRadius(3f))
                }
            }
        }
    }
}

@Composable
fun CommandOutput(cell: Cell, state: AppState) {
    val data by state.data.collectAsState()
    val v = data["command:" + cell.opt("key") + "@" + cell.opt("every", "30")]
    Card {
        Column(Modifier.fillMaxSize()) {
            Title(v.str("label") ?: t("Command"), v.num("ms")?.let { "${it.toInt()} ms" })
            when {
                cell.opt("key").isEmpty() -> Unavailable(t("Pick a shell key in this widget's options"))
                v == null -> Unavailable(t("Running…"))
                v.error != null -> Unavailable(v.error!!)
                else -> Text(v.str("output").orEmpty(), color = if (v.bool("ok")) Palette.text else Palette.red, fontSize = 12.sp,
                             fontFamily = FontFamily.Monospace,
                             modifier = Modifier.fillMaxSize().padding(top = 4.dp).verticalScroll(rememberScrollState())
                                 .horizontalScroll(rememberScrollState()))
            }
        }
    }
}

// MARK: Trackpad

@Composable
fun Trackpad(cell: Cell, state: AppState) = Needs("mouse", state, t("Allow mouse control from the phone in DockAssist's settings on the Mac")) {
    val haptics = cell.opt("haptics", "normal")
    val tick = cell.flag("tick")
    val speed = cell.int("speed", 5) / 5.0
    fun buzz(kind: String) { if (haptics != "off") state.platform.device.haptic(if (haptics == "light") "tick" else kind) }
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(LocalLook.current.radius)).background(Palette.cardHi)
        .pointerInput(speed) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                val start = nowMs()
                var maxFingers = 1
                var moved = 0f
                var dragging = false
                var total = Offset.Zero
                var spreadStart = 0f
                var spreadNow = 0f
                var scrollAcc = 0f
                while (true) {
                    val ev = awaitPointerEvent(PointerEventPass.Main)
                    val pressed = ev.changes.filter { it.pressed }
                    if (pressed.isEmpty()) break
                    maxFingers = maxOf(maxFingers, pressed.size)
                    val d = pressed.fold(Offset.Zero) { a, c -> a + c.positionChange() } / pressed.size.toFloat()
                    pressed.forEach { it.consume() }
                    moved += d.getDistance()
                    total += d
                    if (pressed.size >= 4) {
                        val cx = pressed.map { it.position.x }.average().toFloat()
                        val cy = pressed.map { it.position.y }.average().toFloat()
                        val spread = pressed.map { hypot(it.position.x - cx, it.position.y - cy) }.average().toFloat()
                        if (spreadStart == 0f) spreadStart = spread
                        spreadNow = spread
                    }
                    when (pressed.size) {
                        1 -> if (maxFingers == 1) {
                            if (!dragging && nowMs() - start > 450 && moved < 12f) { dragging = true; buzz("firm"); state.pointer("down") }
                            // Precision acceleration: slow moves stay precise, fast ones cover the screen.
                            val v = d.getDistance()
                            val k = speed * (0.9 + (v / 14.0).pow(1.4)).coerceAtMost(6.0)
                            if (v > 0) state.pointer("move", d.x * k, d.y * k)
                        }
                        2 -> if (maxFingers == 2) {
                            scrollAcc += d.y
                            state.pointer("scroll", (-d.x * 2.0), (-d.y * 2.0))
                            if (tick && abs(scrollAcc) > 40) { scrollAcc = 0f; buzz("tick") }
                        }
                    }
                }
                if (dragging) { state.pointer("up"); return@awaitEachGesture }
                val tap = moved < 14f && nowMs() - start < 300
                when {
                    tap && maxFingers == 1 -> { state.pointer("click"); buzz("tick") }
                    tap && maxFingers == 2 -> { state.pointer("right"); buzz("double") }
                    maxFingers >= 3 && moved > 60f -> {
                        val name = when {
                            maxFingers >= 4 && spreadStart > 0 && spreadNow > spreadStart * 1.3f -> "spread"
                            maxFingers >= 4 && spreadStart > 0 && spreadNow < spreadStart * 0.75f -> "pinch"
                            abs(total.x) > abs(total.y) -> if (total.x < 0) "left" else "right"
                            else -> if (total.y < 0) "up" else "down"
                        }
                        state.pointer("gesture", name = name)
                        buzz("long")
                    }
                }
                down.consume()
            }
        }, contentAlignment = Alignment.Center) {
        Text(t("Trackpad"), color = Palette.faint, fontSize = 13.sp)
    }
}

// MARK: Automation

@Composable
fun Rules(state: AppState) {
    val data by state.data.collectAsState()
    val r = data["rules"]
    val paused = r.long("paused")
    Card {
        Column(Modifier.fillMaxSize()) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { Title(t("Rules")) }
                Label(if (paused != null) t("Resume") else t("Pause 1 h"), Palette.blue, modifier = Modifier.clickable {
                    state.actLater("rules", if (paused != null) "resume" else "pause", mapOf("minutes" to "60"), quiet = false)
                })
            }
            if (paused != null) Label(t("Paused until %s", Fmt.ago(nowMs(), paused)), Palette.amber)
            val list = r.arr("rules")
            if (list.isEmpty()) Unavailable(t("Add rules in DockAssist › Settings › Rules on the Mac"))
            LazyColumn(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                items(list) { rule ->
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()
                        .clickable { state.actLater("rules", "toggle", mapOf("id" to rule.str("id").orEmpty())) }) {
                        Box(Modifier.size(8.dp).clip(CircleShape).background(when {
                            !rule.bool("enabled") -> Palette.line; rule.bool("active") -> Palette.green; else -> Palette.faint }))
                        Spacer(Modifier.width(8.dp))
                        Column(Modifier.weight(1f)) {
                            Text(rule.str("name").orEmpty(), color = if (rule.bool("enabled")) Palette.text else Palette.faint, fontSize = 14.sp, maxLines = 1)
                            rule.str("detail")?.takeIf { rule.bool("active") }?.let { Label(it, Palette.dim, 11.sp) }
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun ChargeCare(state: AppState) {
    val data by state.data.collectAsState()
    val c = data["chargecare"]
    val me = c.arr("phones").firstOrNull { it.str("id") == state.platform.deviceId }
    val b = state.platform.device.battery()
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween) {
            Title(t("Battery care"), if (c.bool("enabled")) "${c.num("low")?.toInt()}–${c.num("high")?.toInt()}%" else t("off"))
            b?.let { Label(t("Phone %d%% · %s", it.pct, if (it.charging) t("charging") else t("on battery")), Palette.text, 13.sp) }
            me?.str("power")?.let { Label(t("Power %s", it), Palette.dim) }
            c["mac"]?.let { m ->
                Label(t("Mac battery %s · health %s · %s cycles", m.num("pct")?.toInt()?.let { "$it%" } ?: "–",
                        m.num("health")?.toInt()?.let { "$it%" } ?: "–", m.num("cycles")?.toInt()?.toString() ?: "–"), Palette.faint, 11.sp)
            }
        }
    }
}

@Composable
fun OnAir(state: AppState) {
    val data by state.data.collectAsState()
    val o = data["onair"]
    val live = o.bool("live")
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(LocalLook.current.radius))
        .background(if (live) Palette.red.copy(alpha = 0.85f) else Palette.card), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(if (live) t("ON AIR") else t("Off air"), color = if (live) Color.White else Palette.dim, fontSize = 24.sp, fontWeight = FontWeight.Bold)
            Label(listOfNotNull(if (o.bool("mic")) t("mic") else null, if (o.bool("camera")) t("camera") else null,
                                if (o.bool("streaming")) t("streaming") else null, if (o.bool("recording")) t("recording") else null,
                                o.str("meeting")).joinToString(" · "), if (live) Color.White else Palette.faint)
        }
    }
}

@Composable
fun MeetingStatus(state: AppState) {
    val data by state.data.collectAsState()
    val o = data["onair"]
    val now = ticker(30_000)
    val inMeeting = o.str("meeting") != null && (o.bool("mic") || o.bool("camera"))
    val ev = events(state).firstOrNull { !it.allDay && it.start <= now && it.end > now }
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center) {
            Text(if (inMeeting) t("In a meeting") else t("Free"), color = if (inMeeting) Palette.red else Palette.green, fontSize = 22.sp,
                 fontWeight = FontWeight.SemiBold)
            Label(listOfNotNull(o.str("meeting"), ev?.title, ev?.let { t("ends in %s", Fmt.ago(now, it.end)) }).joinToString(" · "), Palette.dim)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (o.bool("mic")) Glyph("mic", Palette.text, 18.dp)
                if (o.bool("camera")) Glyph("video", Palette.text, 18.dp)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Obs(state: AppState) = Needs("obs", state, t("Turn on OBS in DockAssist › Settings › Integrations on the Mac")) {
    val data by state.data.collectAsState()
    val o = data["obs"]
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (o.error != null) { Unavailable(o.error!!); return@Column }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Pill(if (o.bool("streaming")) "● " + t("Live") + " " + Fmt.clock((o.num("streamTime") ?: 0.0) / 1000) else t("Go live"),
                     if (o.bool("streaming")) Palette.red.copy(alpha = 0.6f) else Palette.cardHi) { state.actLater("obs", "stream") }
                Pill(if (o.bool("recording")) "● " + t("Rec") + " " + Fmt.clock((o.num("recordTime") ?: 0.0) / 1000) else t("Record"),
                     if (o.bool("recording")) Palette.red.copy(alpha = 0.6f) else Palette.cardHi) { state.actLater("obs", "record") }
                if (o.bool("recording")) Pill(if (o.bool("paused")) t("Resume") else t("Pause")) { state.actLater("obs", "pause") }
                Pill(t("Virtual cam"), if (o.bool("virtualcam")) Palette.green.copy(alpha = 0.4f) else Palette.cardHi) { state.actLater("obs", "virtualcam") }
            }
            val scene = o.str("scene")
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                o.arr("scenes").forEach { s ->
                    val name = s.str().orEmpty()
                    Pill(name, if (name == scene) Palette.blue else Palette.cardHi, if (name == scene) Palette.bg else Palette.text) {
                        state.actLater("obs", "scene", mapOf("name" to name))
                    }
                }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                o.arr("inputs").forEach { i ->
                    val muted = i.bool("muted")
                    Pill(i.str("name").orEmpty(), if (muted) Palette.red.copy(alpha = 0.3f) else Palette.cardHi, icon = if (muted) "mute" else "volume") {
                        state.actLater("obs", "mute", mapOf("name" to i.str("name").orEmpty()))
                    }
                }
            }
        }
    }
}

@Composable
fun Dictate(state: AppState) = Needs("typing", state, t("Allow typing from the phone in DockAssist's settings on the Mac")) {
    var text by remember { mutableStateOf("") }
    Card(padding = 8) {
        Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            OutlinedTextField(text, { text = it }, Modifier.weight(1f).fillMaxHeight(),
                              placeholder = { Text(t("Type or use the keyboard's mic; Send types it on the Mac"), fontSize = 12.sp) })
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Pill(t("Send"), Palette.blue, Palette.bg) {
                    if (text.isNotEmpty()) { val s = text; text = ""; state.actLater("type", "text", mapOf("text" to s)) }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Pill("", icon = "return") { state.actLater("type", "key", mapOf("key" to "return")) }
                    Pill("", icon = "backspace") { state.actLater("type", "key", mapOf("key" to "delete")) }
                }
            }
        }
    }
}

@Composable
fun AppConsole(state: AppState) {
    val data by state.data.collectAsState()
    val deck by state.deck.collectAsState()
    val f = data["frontapp"]
    val keys = f.arr("keys").mapNotNull { id -> deck.firstOrNull { it.id == id.str() } }
    Card(padding = 8) {
        Column(Modifier.fillMaxSize()) {
            Label(f.str("name") ?: t("App console"), Palette.dim)
            if (keys.isEmpty()) Unavailable(t("Set keys for %s in DockAssist › Settings › App console", f.str("name") ?: t("this app")))
            else Row(Modifier.fillMaxSize().padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(LocalLook.current.gap)) {
                keys.take(8).forEach { k -> Box(Modifier.weight(1f).fillMaxHeight()) { DeckKey(k, state) } }
            }
        }
    }
}

@Composable
fun SteamLibrary(cell: Cell, state: AppState) {
    val data by state.data.collectAsState()
    val art by state.artwork.collectAsState()
    val s = data["steam"]
    var armed by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(armed) { if (armed != null) { delay(4000); armed = null } }
    Card(padding = 8) {
        if (s.error != null) { Unavailable(s.error!!); return@Card }
        val running = s.str("running")
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxSize()) {
            items(s.arr("games").take(cell.int("count", 8))) { g ->
                val id = g.str("id").orEmpty()
                LaunchedEffect(id) { state.requestBlob("steam-$id") }
                Column(Modifier.fillMaxHeight().aspectRatio(0.66f).clip(RoundedCornerShape(10.dp)).background(Palette.cardHi)
                    .clickable {
                        when {
                            !s.bool("launch") -> state.toast(t("Starting games is turned off on the Mac"), true)
                            armed == id -> { armed = null; state.actLater("steam", "launch", mapOf("id" to id), quiet = false) }
                            else -> { armed = id; state.toast(t("Tap again to start %s", g.str("name").orEmpty())) }
                        }
                    }) {
                    Box(Modifier.weight(1f).fillMaxWidth()) {
                        art["steam-$id"]?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
                            ?: Text(g.str("name").orEmpty(), color = Palette.dim, fontSize = 11.sp, modifier = Modifier.padding(6.dp))
                        if (id == running) Label("▶ " + t("playing"), Palette.green, 10.sp, Modifier.align(Alignment.TopStart).background(Palette.bg).padding(2.dp))
                        if (g.bool("updating")) Label(t("updating"), Palette.amber, 10.sp, Modifier.align(Alignment.TopEnd).background(Palette.bg).padding(2.dp))
                        if (armed == id) Box(Modifier.fillMaxSize().background(Palette.blue.copy(alpha = 0.4f)))
                    }
                }
            }
        }
    }
}

@Composable
fun Batteries(state: AppState) {
    val data by state.data.collectAsState()
    val list = data["batteries"].arr("devices")
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceEvenly) {
            if (list.isEmpty()) { Unavailable(t("No Bluetooth devices report a battery")); return@Column }
            list.take(5).forEach { d ->
                val pct = d.num("pct") ?: 0.0
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Glyph(when (d.str("kind")) { "mouse" -> "mouse"; "keyboard" -> "keyboard"; "headphones" -> "headphones"
                                                 "trackpad" -> "trackpad"; "gamepad" -> "gamepad"; else -> "battery" }, Palette.dim, 18.dp)
                    Spacer(Modifier.width(6.dp))
                    Text(d.str("name").orEmpty(), color = Palette.text, fontSize = 13.sp, maxLines = 1, modifier = Modifier.weight(1f))
                    Label("${pct.toInt()}%", if (pct < 20) Palette.red else Palette.dim)
                }
            }
        }
    }
}

@Composable
fun Docker(state: AppState) {
    val data by state.data.collectAsState()
    val d = data["docker"]
    Card {
        Column(Modifier.fillMaxSize()) {
            Title(d.str("engine")?.replaceFirstChar { it.uppercase() } ?: "Docker",
                  t("%d running", d.arr("containers").count { it.str("state") == "running" }))
            if (d.error != null) { Unavailable(d.error!!); return@Column }
            LazyColumn(Modifier.padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                items(d.arr("containers")) { c ->
                    val running = c.str("state") == "running"
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(8.dp).clip(CircleShape).background(if (running) Palette.green else Palette.faint))
                        Spacer(Modifier.width(8.dp))
                        Column(Modifier.weight(1f)) {
                            Text(c.str("name").orEmpty(), color = Palette.text, fontSize = 14.sp, maxLines = 1)
                            Label(c.str("status").orEmpty(), Palette.faint, 11.sp)
                        }
                        if (d.bool("control")) Label(if (running) t("Stop") else t("Start"), Palette.blue, modifier = Modifier.clickable {
                            state.actLater("docker", if (running) "stop" else "start", mapOf("id" to (c.str("id") ?: c.str("name")).orEmpty()), quiet = false)
                        })
                    }
                }
            }
        }
    }
}

@Composable
fun Discord(state: AppState) = Needs("discord", state, t("Set up Discord in DockAssist › Settings › Integrations on the Mac")) {
    val data by state.data.collectAsState()
    val d = data["discord"]
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween) {
            if (d.error != null) { Unavailable(d.error!!); return@Column }
            d.str("channel")?.let { GlyphLabel("volume", it, Palette.dim) } ?: Label(t("Not in a voice channel"), Palette.dim)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Pill(if (d.bool("mute")) t("Muted") else t("Mute"), if (d.bool("mute")) Palette.red.copy(alpha = 0.5f) else Palette.cardHi,
                     icon = if (d.bool("mute")) "mic_off" else "mic") {
                    state.actLater("discord", "mute") }
                Pill(if (d.bool("deaf")) t("Deafened") else t("Deafen"), if (d.bool("deaf")) Palette.red.copy(alpha = 0.5f) else Palette.cardHi,
                     icon = if (d.bool("deaf")) "headset_off" else "headphones") {
                    state.actLater("discord", "deaf") }
                if (d.str("channel") != null) Pill(t("Leave")) { state.actLater("discord", "leave") }
            }
            Label(d.arr("people").joinToString { it.str("name").orEmpty() + if (it.bool("muted")) " (" + t("muted") + ")" else "" }, Palette.faint, 11.sp)
        }
    }
}

@Composable
fun AppDock(state: AppState) {
    val deck by state.deck.collectAsState()
    val apps = deck.filter { it.kind == "app" || it.kind == "terminal" || it.kind == "url" }
    Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(LocalLook.current.gap)) {
        if (apps.isEmpty()) Card { Unavailable(t("Add “Open app” keys in the Mac's Control Deck")) }
        apps.take(10).forEach { k -> Box(Modifier.weight(1f).fillMaxHeight()) { DeckKey(k, state, showLabel = false) } }
    }
}
