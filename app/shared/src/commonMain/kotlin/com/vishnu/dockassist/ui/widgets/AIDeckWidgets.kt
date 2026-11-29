package com.vishnu.dockassist.ui.widgets

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.protocol.GotoMsg
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.state.arr
import com.vishnu.dockassist.state.bool
import com.vishnu.dockassist.state.error
import com.vishnu.dockassist.state.list
import com.vishnu.dockassist.state.num
import com.vishnu.dockassist.state.str
import com.vishnu.dockassist.ui.Card
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.LocalLook
import com.vishnu.dockassist.ui.Palette
import com.vishnu.dockassist.ui.Glyph
import kotlinx.coroutines.delay
import kotlinx.serialization.json.JsonElement
import kotlin.math.roundToInt
import kotlin.time.Clock

private fun nowMs() = Clock.System.now().toEpochMilliseconds()

/** "at this pace: full in 1 d 5 h" when the window would run out before it resets. */
internal fun paceText(w: JsonElement, now: Long): Pair<String, Boolean>? {
    val used = w.num("used") ?: return null
    val resets = w.num("resetsAt")?.toLong() ?: return null
    val minutes = w.num("minutes") ?: return null
    val left = resets - now
    val elapsed = minutes * 60_000 - left
    if (elapsed <= 60_000 || used <= 0) return null
    val perMs = used / elapsed
    val fullIn = ((100 - used) / perMs).toLong()
    return if (fullIn < left) t("at this pace: full in %s", Fmt.ago(now, now + fullIn)) to true else t("on pace") to false
}

@Composable
private fun QuotaWindow(w: JsonElement, now: Long) {
    val used = w.num("used") ?: 0.0
    val color = Palette.forLoad(used)
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Label(w.str("label").orEmpty(), Palette.dim, modifier = Modifier.weight(1f))
            Label("${used.roundToInt()}%", Palette.text)
        }
        Bar((used / 100).toFloat(), color, Modifier.fillMaxWidth(), 6.dp)
        Row {
            w.num("resetsAt")?.toLong()?.let { Label(t("resets in %s", Fmt.ago(now, it)), Palette.faint, 11.sp, Modifier.weight(1f)) }
            paceText(w, now)?.let { (s, warn) -> Label(s, if (warn) Palette.amber else Palette.faint, 11.sp) }
        }
    }
}

@Composable
private fun providers(state: AppState, filter: String): List<JsonElement> {
    val data by state.data.collectAsState()
    val want = filter.split(',').map { it.trim().lowercase() }.filter { it.isNotEmpty() }
    return data["quotas"].arr("providers").filter { want.isEmpty() || it.str("id")?.lowercase() in want }
}

@Composable
fun Quotas(cell: Cell, state: AppState) {
    val now = ticker(30_000)
    val list = providers(state, cell.opt("providers"))
    Card {
        Column(Modifier.fillMaxSize()) {
            Title(t("AI quotas"))
            if (list.isEmpty()) { Unavailable(t("Waiting for the Mac…")); return@Column }
            LazyColumn(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                items(list) { p ->
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row {
                            Text(p.str("name").orEmpty(), color = Palette.text, fontWeight = FontWeight.Medium, fontSize = 14.sp, modifier = Modifier.weight(1f))
                            p.str("plan")?.let { Label(it.replaceFirstChar { c -> c.uppercase() }, Palette.purple) }
                        }
                        p.error?.let { Label(it, Palette.faint, 12.sp) }
                        p.arr("windows").forEach { QuotaWindow(it, now) }
                    }
                }
            }
        }
    }
}

@Composable
fun QuotaRing(cell: Cell, state: AppState) {
    val now = ticker(30_000)
    val p = providers(state, cell.opt("provider", "claude")).firstOrNull()
    val w = p.arr("windows").getOrNull(cell.int("window", 0)) ?: p.arr("windows").firstOrNull()
    val used = w.num("used") ?: 0.0
    Card(padding = 8) {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Box(Modifier.weight(1f).aspectRatio(1f), contentAlignment = Alignment.Center) {
                Ring((used / 100).toFloat(), Palette.forLoad(used), Modifier.fillMaxSize().padding(4.dp))
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(if (w == null) "–" else "${used.roundToInt()}%", color = Palette.text, fontSize = 18.sp)
                    Label(w.str("label").orEmpty(), Palette.faint, 10.sp)
                }
            }
            Label(p.str("name") ?: cell.opt("provider", "claude"), Palette.dim, 11.sp)
            w?.num("resetsAt")?.toLong()?.let { Label("↻ " + Fmt.ago(now, it), Palette.faint, 10.sp) }
        }
    }
}

@Composable
fun CodexBar(cell: Cell, state: AppState) {
    val now = ticker(1000)
    val list = providers(state, "")
    val rotate = cell.int("rotate", 0)
    var i by remember { mutableStateOf(0) }
    LaunchedEffect(rotate, list.size) { while (rotate > 0 && list.size > 1) { delay(rotate * 1000L); i = (i + 1) % list.size } }
    Card {
        Column(Modifier.fillMaxSize()) {
            Title("CodexBar", t("%d providers", list.size))
            if (list.isEmpty()) { Unavailable(t("Install CodexBar's CLI on the Mac for more providers")); return@Column }
            val shown = if (rotate > 0) listOf(list[i % list.size]) else list
            LazyColumn(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                items(shown) { p ->
                    Text(p.str("name").orEmpty(), color = Palette.text, fontWeight = FontWeight.Medium)
                    p.arr("windows").forEach { QuotaWindow(it, now) }
                }
            }
        }
    }
}

@Composable
fun GitHub(state: AppState) {
    val data by state.data.collectAsState()
    val g = data["github"]
    Card {
        Column(Modifier.fillMaxSize()) {
            Title("GitHub", g.str("user"))
            if (g.error != null) { Unavailable(g.error!!); return@Column }
            LazyColumn(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                val reviews = g.arr("reviews")
                if (reviews.isNotEmpty()) item { Label(t("Review requested"), Palette.amber) }
                items(reviews) { pr -> PrRow(state, pr, null) }
                item { Label(t("My pull requests"), Palette.dim) }
                items(g.arr("mine")) { pr -> PrRow(state, pr, pr.str("ci")) }
            }
        }
    }
}

@Composable
private fun PrRow(state: AppState, pr: JsonElement, ci: String?) {
    Row(Modifier.fillMaxWidth().clickable { pr.str("url")?.let { state.platform.device.openUrl(it) } }, verticalAlignment = Alignment.CenterVertically) {
        ci?.let {
            Box(Modifier.size(8.dp).clip(CircleShape).background(when (it) { "SUCCESS" -> Palette.green; "FAILURE", "ERROR" -> Palette.red; else -> Palette.amber }))
            Spacer(Modifier.width(8.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(pr.str("title").orEmpty(), color = Palette.text, fontSize = 13.sp, maxLines = 1)
            Label("${pr.str("repo")} #${pr.str("number")}" + (pr.str("author")?.let { " · $it" } ?: "") +
                  (if (pr.str("review") == "APPROVED") " · ✓" else ""), Palette.faint, 11.sp)
        }
    }
}

@Composable
fun LlamaSwap(state: AppState) {
    val data by state.data.collectAsState()
    val l = data["llama"]
    Card {
        Column(Modifier.fillMaxSize()) {
            Title("llama-swap", t("%d models", l.arr("models").size))
            if (l.error != null) { Unavailable(l.error!!); return@Column }
            val run = l.arr("running")
            if (run.isEmpty()) Label(t("No model loaded"), Palette.faint)
            run.forEach { m ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(if (m.str("state") == "ready") Palette.green else Palette.amber))
                    Spacer(Modifier.width(8.dp))
                    Text(m.str("model").orEmpty(), color = Palette.text, fontSize = 14.sp, modifier = Modifier.weight(1f), maxLines = 1)
                    Label(m.str("state").orEmpty(), Palette.dim)
                }
            }
        }
    }
}

@Composable
fun Prompts(state: AppState) {
    val data by state.data.collectAsState()
    val caps by state.caps.collectAsState()
    val list = data["prompts"].list()
    Card {
        Column(Modifier.fillMaxSize()) {
            Title(t("Permission prompts"))
            when {
                !caps.has("prompts") -> Unavailable(t("Turn on Claude Code prompts in DockAssist › Settings › AI on the Mac"))
                list.isEmpty() -> Unavailable(t("No prompt waiting"))
                else -> LazyColumn(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(list) { p ->
                        val id = p.str("id").orEmpty()
                        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Palette.amber.copy(alpha = 0.15f)).padding(10.dp)) {
                            Text(t("%s wants to use %s", p.str("agent") ?: "Claude Code", p.str("tool").orEmpty()), color = Palette.text, fontSize = 14.sp)
                            Label(p.str("project").orEmpty(), Palette.dim, 11.sp)
                            p.str("detail")?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Palette.text, fontSize = 12.sp, maxLines = 4) }
                            Row(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Pill(t("Allow"), Palette.green.copy(alpha = 0.5f)) { state.actLater("prompts", "answer", mapOf("id" to id, "decision" to "allow"), quiet = false) }
                                Pill(t("Deny"), Palette.red.copy(alpha = 0.4f)) { state.actLater("prompts", "answer", mapOf("id" to id, "decision" to "deny"), quiet = false) }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: Control Deck

@Composable
fun PageButtons(cell: Cell, state: AppState) {
    val layout by state.layout.collectAsState()
    val want = cell.opt("pages").split(',').map { it.trim() }.filter { it.isNotEmpty() }
    val pages = layout?.pages.orEmpty().filter { (want.isEmpty() || it.id in want) && it.opts?.get("hidden") != "1" }
    Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(LocalLook.current.gap)) {
        pages.forEach { p ->
            Box(Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(LocalLook.current.radius)).background(Palette.cardHi)
                .clickable { state.gotoRequest.value = GotoMsg(p.id, 0) }, contentAlignment = Alignment.Center) {
                Text(p.name, color = Palette.text, fontSize = 14.sp, maxLines = 1)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Mixer(state: AppState) {
    val data by state.data.collectAsState()
    val vol by state.volume.collectAsState()
    val a = data["audio"]
    Card {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            VolumeRow(state, vol)
            Label(t("Output"), Palette.dim)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                a.arr("outputs").forEach { d ->
                    val on = d.str("uid") == a.str("output")
                    Pill(d.str("name").orEmpty(), if (on) Palette.blue else Palette.cardHi, if (on) Palette.bg else Palette.text) {
                        state.actLater("audio", "output", mapOf("uid" to d.str("uid").orEmpty()))
                    }
                }
            }
            Label(t("Input"), Palette.dim)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                a.arr("inputs").forEach { d ->
                    val on = d.str("uid") == a.str("input")
                    Pill(d.str("name").orEmpty(), if (on) Palette.purple else Palette.cardHi, if (on) Palette.bg else Palette.text) {
                        state.actLater("audio", "input", mapOf("uid" to d.str("uid").orEmpty()))
                    }
                }
            }
        }
    }
}

@Composable
fun Mic(state: AppState) {
    val data by state.data.collectAsState()
    val a = data["audio"]
    val muted = a.bool("micMuted")
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Glyph(if (muted) "mic_off" else "mic", if (muted) Palette.red else Palette.text, 26.dp)
                Spacer(Modifier.width(8.dp))
                Column(Modifier.weight(1f)) {
                    Text(if (muted) t("Microphone off") else t("Microphone on"), color = if (muted) Palette.red else Palette.text, fontSize = 14.sp)
                    if (a.bool("micInUse")) Label(t("in use"), Palette.amber, 11.sp)
                }
                Pill(if (muted) t("Unmute") else t("Mute"), if (muted) Palette.red.copy(alpha = 0.4f) else Palette.cardHi) {
                    state.actLater("audio", "micMute", mapOf("muted" to if (muted) "0" else "1"))
                }
            }
            a.num("micLevel")?.let { lvl -> Slider(lvl.toFloat(), { state.actLater("audio", "micLevel", mapOf("level" to it.toString())) }) }
        }
    }
}

@Composable
fun PushToTalk(state: AppState) {
    var held by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(LocalLook.current.radius))
        .background(if (held) Palette.green.copy(alpha = 0.7f) else Palette.cardHi)
        .pointerInput(Unit) {
            awaitEachGesture {
                awaitFirstDown()
                held = true
                state.platform.device.haptic("firm")
                state.actLater("audio", "ptt", mapOf("down" to "1"))
                waitForUpOrCancellation()
                held = false
                state.actLater("audio", "ptt", mapOf("down" to "0"))
            }
        }, contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Glyph("mic", if (held) Palette.bg else Palette.text, 34.dp)
            Label(if (held) t("Talking") else t("Hold to talk"), if (held) Palette.bg else Palette.dim, 13.sp)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun AudioProfiles(state: AppState) {
    val data by state.data.collectAsState()
    var name by remember { mutableStateOf("") }
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Title(t("Audio profiles"))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                data["audio"].arr("profiles").forEach { p ->
                    Pill(p.str().orEmpty()) { state.actLater("audio", "profile", mapOf("name" to p.str().orEmpty()), quiet = false) }
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                OutlinedTextField(name, { name = it }, Modifier.weight(1f), singleLine = true, placeholder = { Text(t("Save current as…"), fontSize = 12.sp) })
                Pill(t("Save")) { if (name.isNotBlank()) { state.actLater("audio", "saveProfile", mapOf("name" to name), quiet = false); name = "" } }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Soundboard(state: AppState) {
    val data by state.data.collectAsState()
    val s = data["sounds"]
    Card {
        Column(Modifier.fillMaxSize()) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { Title(t("Soundboard")) }
                Label(t("Stop"), Palette.red, modifier = Modifier.clickable { state.actLater("sounds", "stop") })
            }
            val list = s.arr("sounds")
            if (list.isEmpty()) Unavailable(t("Put sound files in %s on the Mac", "Application Support/DockAssist/sounds"))
            FlowRow(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                list.forEach { snd ->
                    Pill(snd.str("name").orEmpty(), icon = "volume") { state.platform.device.haptic("tick"); state.actLater("sounds", "play", mapOf("id" to snd.str("id").orEmpty())) }
                }
            }
        }
    }
}

@Composable
fun EmergencyMute(state: AppState) {
    val data by state.data.collectAsState()
    val on = data["audio"].bool("emergency")
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(LocalLook.current.radius))
        .background(if (on) Palette.red else Palette.red.copy(alpha = 0.35f))
        .clickable {
            state.platform.device.haptic("long")
            state.actLater("audio", if (on) "unmute" else "emergency", quiet = false)
        }, contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Glyph("hand", Color.White, 30.dp)
            Text(if (on) t("Unmute microphones") else t("Mute everything"), color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun PowerButtons(state: AppState) {
    val caps by state.caps.collectAsState()
    val buttons = listOf(Triple("lock", "lock", t("Lock")), Triple("displayOff", "display_off", t("Display off")),
                         Triple("sleep", "sleep", t("Sleep")), Triple("restart", "restart", t("Restart")), Triple("shutdown", "power", t("Shut down")))
    Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(LocalLook.current.gap)) {
        buttons.forEach { (op, icon, label) ->
            val needsHold = op in setOf("sleep", "restart", "shutdown")
            val enabled = !needsHold || caps.has("power")
            Box(Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(LocalLook.current.radius))
                .background(if (enabled) Palette.cardHi else Palette.card)
                .combinedClickable(
                    onClick = {
                        if (!enabled) state.toast(t("Power buttons are off on the Mac"), true)
                        else if (needsHold) state.toast(t("Hold to confirm")) else state.actLater("power", op)
                    },
                    onLongClick = if (needsHold && enabled) ({ state.platform.device.haptic("long"); state.actLater("power", op, quiet = false) }) else null,
                ), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Glyph(icon, if (enabled) Palette.text else Palette.faint, 22.dp)
                    Label(label, if (enabled) Palette.text else Palette.faint, 11.sp)
                }
            }
        }
    }
}

@Composable
fun Dial(cell: Cell, state: AppState) {
    val min = cell.int("min", 0).toFloat()
    val max = cell.int("max", 100).toFloat().coerceAtLeast(min + 1)
    val step = cell.int("step", 1).coerceAtLeast(1)
    var v by remember { mutableStateOf(state.pref(cell.id, "v")?.toFloatOrNull() ?: min) }
    var sent by remember { mutableStateOf(v) }
    LaunchedEffect(v) {
        delay(120)
        if (v != sent && cell.opt("key").isNotEmpty()) { sent = v; state.runKey(cell.opt("key"), v.toDouble()); state.setPref(cell.id, "v", v.toString()) }
    }
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceEvenly) {
            Row(verticalAlignment = Alignment.Bottom) {
                Label(cell.opt("label", t("Dial")), Palette.dim, modifier = Modifier.weight(1f))
                Text(v.roundToInt().toString(), color = Palette.text, fontSize = 24.sp, fontWeight = FontWeight.Light)
            }
            if (cell.opt("key").isEmpty()) Label(t("Pick a key in this widget's options"), Palette.faint, 11.sp)
            Slider(v, { v = ((it / step).roundToInt() * step).toFloat() }, valueRange = min..max)
        }
    }
}
