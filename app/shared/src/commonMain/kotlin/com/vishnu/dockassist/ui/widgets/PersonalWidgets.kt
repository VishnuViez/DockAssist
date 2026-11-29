package com.vishnu.dockassist.ui.widgets

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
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
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.net.ConnState
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.state.arr
import com.vishnu.dockassist.state.error
import com.vishnu.dockassist.state.str
import com.vishnu.dockassist.ui.Card
import com.vishnu.dockassist.ui.LocalLook
import com.vishnu.dockassist.ui.Palette
import com.vishnu.dockassist.ui.Glyph
import kotlinx.coroutines.delay
import kotlinx.datetime.TimeZone
import kotlinx.datetime.toLocalDateTime
import kotlin.time.Clock
import kotlin.time.Instant

private fun today() = Clock.System.now().toLocalDateTime(TimeZone.currentSystemDefault()).date.toString()

@Composable
fun Agenda(cell: Cell, state: AppState) {
    val data by state.data.collectAsState()
    val now = ticker(60_000)
    val days = cell.int("days", 3)
    val err = data["agenda"].error
    val list = events(state).filter { it.end > now && it.start < now + days * 86_400_000L }
    val tz = TimeZone.currentSystemDefault()
    val h24 = uses24h(null, state)
    Card {
        Column(Modifier.fillMaxSize()) {
            Title(t("Agenda"))
            when {
                err != null -> Unavailable(err)
                list.isEmpty() -> Unavailable(t("No events in the next %d days", days))
                else -> LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 6.dp)) {
                    var lastDay = ""
                    items(list) { e ->
                        val s = Instant.fromEpochMilliseconds(e.start).toLocalDateTime(tz)
                        val day = s.date.toString()
                        Column {
                            if (day != lastDay) {
                                lastDay = day
                                Label(if (day == today()) t("Today") else "${t(weekdays[s.dayOfWeek.ordinal])} ${s.day}", Palette.dim, 11.sp)
                            }
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Box(Modifier.size(width = 3.dp, height = 28.dp).clip(RoundedCornerShape(2.dp)).background(Palette.parse(e.color, Palette.blue)))
                                Spacer(Modifier.width(8.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(e.title, color = Palette.text, fontSize = 14.sp, maxLines = 1)
                                    Label(if (e.allDay) t("All day") else hhmm(s.hour, s.minute, h24) +
                                          (e.location?.let { " · $it" } ?: ""), Palette.faint, 11.sp)
                                }
                                if (e.start <= now) Label(t("now"), Palette.green)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun Note(cell: Cell, state: AppState) {
    var text by remember { mutableStateOf(state.pref(cell.id, "text") ?: "") }
    Card {
        BasicTextField(text, { text = it; state.setPref(cell.id, "text", it) }, Modifier.fillMaxSize(),
                       textStyle = TextStyle(color = Palette.text, fontSize = 16.sp), cursorBrush = SolidColor(Palette.blue),
                       decorationBox = { inner ->
                           if (text.isEmpty()) Text(t("Tap to write a note"), color = Palette.faint, fontSize = 16.sp)
                           inner()
                       })
    }
}

@Composable
fun Checklist(cell: Cell, state: AppState) {
    val items = cell.opt("items", t("Water the plants") + "\n" + t("Stretch") + "\n" + t("Inbox zero")).lines().map { it.trim() }.filter { it.isNotEmpty() }
    val daily = cell.flag("daily", true)
    var day by remember { mutableStateOf(state.pref(cell.id, "day") ?: today()) }
    var done by remember { mutableStateOf(state.pref(cell.id, "done")?.split('\n')?.toSet() ?: emptySet()) }
    LaunchedEffect(ticker(60_000)) {
        if (daily && day != today()) { day = today(); done = emptySet(); state.setPref(cell.id, "day", day); state.setPref(cell.id, "done", "") }
    }
    Card {
        Column(Modifier.fillMaxSize()) {
            Title(t("Checklist"), "${done.intersect(items.toSet()).size}/${items.size}")
            LazyColumn(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                items(items) { it0 ->
                    val on = it0 in done
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).clickable {
                        done = if (on) done - it0 else done + it0
                        state.setPref(cell.id, "done", done.joinToString("\n")); state.setPref(cell.id, "day", day)
                        state.platform.device.haptic("tick")
                    }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(20.dp).clip(RoundedCornerShape(6.dp)).background(if (on) Palette.green else Palette.cardHi),
                            contentAlignment = Alignment.Center) { if (on) Glyph("check", Palette.bg, 16.dp) }
                        Spacer(Modifier.width(10.dp))
                        Text(it0, color = if (on) Palette.faint else Palette.text, fontSize = 15.sp,
                             textDecoration = if (on) TextDecoration.LineThrough else null)
                    }
                }
            }
        }
    }
}

@Composable
fun Counter(cell: Cell, state: AppState) {
    var n by remember { mutableStateOf(state.pref(cell.id, "n")?.toIntOrNull() ?: 0) }
    val step = cell.int("step", 1)
    fun set(v: Int) { n = v; state.setPref(cell.id, "n", v.toString()); state.platform.device.haptic("tick") }
    Card {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceEvenly) {
            Label(cell.opt("label", t("Counter")), Palette.dim)
            Text(n.toString(), color = Palette.text, fontSize = 36.sp, fontWeight = FontWeight.Light,
                 modifier = Modifier.clickable { set(n + step) })
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Pill("−") { set(n - step) }
                Pill("+") { set(n + step) }
                Pill("0") { set(0) }
            }
        }
    }
}

@Composable
fun Water(cell: Cell, state: AppState) {
    val goal = cell.int("goal", 8)
    var day by remember { mutableStateOf(state.pref(cell.id, "day")) }
    var n by remember { mutableStateOf(if (day == today()) state.pref(cell.id, "n")?.toIntOrNull() ?: 0 else 0) }
    fun set(v: Int) { n = v.coerceAtLeast(0); day = today(); state.setPref(cell.id, "n", n.toString()); state.setPref(cell.id, "day", day) }
    Card {
        Column(Modifier.fillMaxSize().clickable { set(n + 1); state.platform.device.haptic("tick") },
               horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceEvenly) {
            Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                Ring(n.toFloat() / goal, Palette.cyan, Modifier.size(84.dp))
                Glyph("drop", Palette.cyan, 30.dp)
            }
            Label("$n / $goal " + t("glasses"), if (n >= goal) Palette.green else Palette.dim)
            Text("−", color = Palette.faint, modifier = Modifier.clickable { set(n - 1) }.padding(horizontal = 12.dp))
        }
    }
}

@Composable
fun Breathe(cell: Cell) {
    val steps = when (cell.opt("pattern", "box")) {
        "478" -> listOf("Breathe in" to 4, "Hold" to 7, "Breathe out" to 8)
        "calm" -> listOf("Breathe in" to 4, "Breathe out" to 6)
        else -> listOf("Breathe in" to 4, "Hold" to 4, "Breathe out" to 4, "Hold" to 4)
    }
    var i by remember { mutableStateOf(0) }
    var left by remember { mutableStateOf(steps[0].second) }
    LaunchedEffect(steps) {
        while (true) {
            delay(1000)
            left--
            if (left <= 0) { i = (i + 1) % steps.size; left = steps[i].second }
        }
    }
    val (word, len) = steps[i]
    val target = when (word) { "Breathe in" -> 1f; "Breathe out" -> 0.45f; else -> if (i > 0 && steps[i - 1].first == "Breathe in") 1f else 0.45f }
    val s by animateFloatAsState(target, tween(len * 1000, easing = FastOutSlowInEasing))
    Card {
        BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            val d = minOf(maxWidth, maxHeight) * 0.8f
            Box(Modifier.size(d).scale(s).clip(CircleShape).background((LocalLook.current.accent ?: Palette.cyan).copy(alpha = 0.35f)))
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(t(word), color = Palette.text, fontSize = 20.sp)
                Label(left.toString(), Palette.dim, 16.sp)
            }
        }
    }
}

private val quotes = listOf(
    "The best way out is always through." to "Robert Frost",
    "Well begun is half done." to "Aristotle",
    "Simplicity is the ultimate sophistication." to "Leonardo da Vinci",
    "It always seems impossible until it's done." to "Nelson Mandela",
    "Whatever you do, do it well." to "Walt Disney",
    "Small deeds done are better than great deeds planned." to "Peter Marshall",
    "We are what we repeatedly do." to "Will Durant",
    "Make it work, make it right, make it fast." to "Kent Beck",
    "The secret of getting ahead is getting started." to "Mark Twain",
    "Quality is not an act, it is a habit." to "Will Durant",
    "Nothing will work unless you do." to "Maya Angelou",
    "Stay hungry. Stay foolish." to "Stewart Brand",
    "Done is better than perfect." to "Sheryl Sandberg",
    "Programs must be written for people to read." to "Harold Abelson",
    "The present moment always will have been." to "Seneca",
    "Act as if what you do makes a difference. It does." to "William James",
    "Rest when you're weary. Refresh and renew yourself." to "Ralph Marston",
    "Slow down and everything you are chasing will come around." to "John De Paola",
    "First, solve the problem. Then, write the code." to "John Johnson",
    "Talk is cheap. Show me the code." to "Linus Torvalds",
    "Be curious, not judgmental." to "Walt Whitman",
    "In the middle of difficulty lies opportunity." to "Albert Einstein",
)

@Composable
fun Quote() {
    val now = ticker(3_600_000)
    val (q, who) = quotes[((now / 86_400_000) % quotes.size).toInt()]
    Card(padding = 16) {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center) {
            Text("“$q”", color = Palette.text, fontSize = 18.sp, fontStyle = FontStyle.Italic)
            Label("— $who", Palette.dim, 13.sp)
        }
    }
}

@Composable
fun Title(cell: Cell) {
    Box(Modifier.fillMaxSize().padding(horizontal = 8.dp), contentAlignment = Alignment.CenterStart) {
        Text(cell.opt("text", t("Title")), color = LocalLook.current.accent ?: Palette.text, fontSize = cell.int("size", 28).sp,
             fontWeight = FontWeight.SemiBold, maxLines = 2)
    }
}

@Composable
fun PhoneBatteryWidget(state: AppState) {
    ticker(30_000)
    val b = state.platform.device.battery()
    Card {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            if (b == null) { Unavailable(t("Battery unknown")); return@Column }
            Box(contentAlignment = Alignment.Center, modifier = Modifier.weight(1f)) {
                Ring(b.pct / 100f, if (b.pct <= 20) Palette.red else if (b.charging) Palette.green else Palette.blue, Modifier.size(80.dp))
                Text("${b.pct}%", color = Palette.text, fontSize = 18.sp)
            }
            Label(listOfNotNull(if (b.charging) t("Charging") else t("On battery"), b.tempC?.let { "${it.toInt()} °C" }).joinToString(" · "), Palette.dim)
        }
    }
}

@Composable
fun Computers(state: AppState) {
    val macs by state.macs.collectAsState()
    val active by state.pairing.collectAsState()
    val conn by state.conn.collectAsState()
    val caps by state.caps.collectAsState()
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Title(t("Computers"))
            macs.forEach { m ->
                val on = m.macId == active?.macId
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(if (on) Palette.cardHi else Palette.card)
                    .clickable { state.switchTo(m.macId) }.padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(if (on && conn is ConnState.Online) Palette.green else Palette.faint))
                    Spacer(Modifier.width(8.dp))
                    Text(m.name, color = Palette.text, fontSize = 14.sp, modifier = Modifier.weight(1f), maxLines = 1)
                    if (on && caps.wake != null) {
                        Label(t("Wake"), Palette.blue, modifier = Modifier.clickable {
                            state.platform.device.wake(caps.wake!!); state.toast(t("Wake-on-LAN sent"))
                        })
                    }
                }
            }
            if (macs.size < 2) Label(t("To add a Mac, tap the settings icon in the page bar, then Pair another Mac."), Palette.faint, 11.sp)
        }
    }
}

@Composable
fun PhotoFrame(cell: Cell, state: AppState) {
    val data by state.data.collectAsState()
    val art by state.artwork.collectAsState()
    val ids = data["photos"].arr("ids").mapNotNull { it.str() }
    val err = data["photos"].error
    var i by remember { mutableStateOf(0) }
    val every = cell.int("every", 30)
    LaunchedEffect(ids.size, every) {
        while (ids.isNotEmpty()) {
            i = (0 until ids.size).random()
            state.requestBlob(ids[i])
            ids.getOrNull((i + 1) % ids.size)?.let { state.requestBlob(it) }
            delay(every * 1000L)
        }
    }
    val img = ids.getOrNull(i)?.let { art[it] }
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(LocalLook.current.radius)).background(Palette.card), contentAlignment = Alignment.Center) {
        when {
            img != null -> Image(img, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            err != null -> Unavailable(err)
            else -> Unavailable(t("Loading photos…"))
        }
    }
}
