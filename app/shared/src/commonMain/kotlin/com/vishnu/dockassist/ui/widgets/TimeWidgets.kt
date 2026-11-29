package com.vishnu.dockassist.ui.widgets

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.foundation.layout.width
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.state.arr
import com.vishnu.dockassist.state.bool
import com.vishnu.dockassist.state.error
import com.vishnu.dockassist.state.long
import com.vishnu.dockassist.state.str
import com.vishnu.dockassist.ui.Card
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.LocalLook
import com.vishnu.dockassist.ui.Palette
import com.vishnu.dockassist.ui.Glyph
import kotlinx.datetime.DatePeriod
import kotlinx.datetime.DayOfWeek
import kotlinx.datetime.LocalDate
import kotlinx.datetime.LocalDateTime
import kotlinx.datetime.TimeZone
import kotlinx.datetime.atStartOfDayIn
import kotlinx.datetime.daysUntil
import kotlinx.datetime.isoDayNumber
import kotlinx.datetime.minus
import kotlinx.datetime.number
import kotlinx.datetime.plus
import kotlinx.datetime.toInstant
import kotlinx.datetime.toLocalDateTime
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.time.Clock
import kotlin.time.Instant

private fun localNow(tz: TimeZone = TimeZone.currentSystemDefault()) = Clock.System.now().toLocalDateTime(tz)
private fun nowMs() = Clock.System.now().toEpochMilliseconds()

@Composable
internal fun Big(text: String, size: Float, color: Color = Palette.text, weight: FontWeight = FontWeight.Light) =
    Text(text, color = color, fontSize = size.sp, fontWeight = weight, maxLines = 1)

@Composable
internal fun Title(text: String, right: String? = null, color: Color = Palette.text) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(text, color = color, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.weight(1f))
        right?.let { Label(it, Palette.dim) }
    }
}

@Composable
internal fun Pill(text: String, color: Color = Palette.cardHi, textColor: Color = Palette.text, icon: String? = null,
                  onClick: () -> Unit) {
    Row(Modifier.clip(RoundedCornerShape(12.dp)).background(color).clickable(onClick = onClick)
            .padding(horizontal = if (text.isEmpty()) 10.dp else 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        icon?.let { Glyph(it, textColor, 18.dp) }
        if (icon != null && text.isNotEmpty()) Spacer(Modifier.width(6.dp))
        if (text.isNotEmpty()) Text(text, color = textColor, fontSize = 14.sp, fontWeight = FontWeight.Medium, maxLines = 1)
    }
}

@Composable
fun AnalogClock(cell: Cell) {
    val now = ticker()
    val t = Instant.fromEpochMilliseconds(now).toLocalDateTime(zoneOf(cell.opt("tz")))
    val accent = LocalLook.current.accent ?: Palette.blue
    Card {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
            Canvas(Modifier.weight(1f).aspectRatio(1f)) {
                val r = size.minDimension / 2
                val c = Offset(size.width / 2, size.height / 2)
                drawCircle(Palette.cardHi, r, c)
                for (i in 0 until 60) {
                    val a = i / 60.0 * 2 * PI
                    val long = i % 5 == 0
                    val inner = r * if (long) 0.84f else 0.9f
                    drawLine(if (long) Palette.dim else Palette.line, c + Offset((sin(a) * inner).toFloat(), (-cos(a) * inner).toFloat()),
                             c + Offset((sin(a) * r * 0.95f).toFloat(), (-cos(a) * r * 0.95f).toFloat()), if (long) 3f else 1.5f)
                }
                fun hand(frac: Double, len: Float, w: Float, col: Color) {
                    val a = frac * 2 * PI
                    drawLine(col, c, c + Offset((sin(a) * r * len).toFloat(), (-cos(a) * r * len).toFloat()), w, StrokeCap.Round)
                }
                hand((t.hour % 12 + t.minute / 60.0) / 12, 0.5f, r * 0.06f, Palette.text)
                hand((t.minute + t.second / 60.0) / 60, 0.75f, r * 0.04f, Palette.text)
                if (cell.flag("seconds", true)) hand(t.second / 60.0, 0.82f, r * 0.015f, accent)
                drawCircle(accent, r * 0.04f, c)
            }
            cell.opt("label").takeIf { it.isNotEmpty() }?.let { Label(it, Palette.dim, 13.sp) }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun WordClock() {
    val now = ticker(10_000)
    val t = Instant.fromEpochMilliseconds(now).toLocalDateTime(TimeZone.currentSystemDefault())
    val m5 = ((t.minute + 2) / 5) * 5 % 60
    val hour = (if (t.minute + 2 >= 35) t.hour + 1 else t.hour) % 12
    val hourWords = listOf("TWELVE", "ONE", "TWO", "THREE", "FOUR", "FIVE*", "SIX", "SEVEN", "EIGHT", "NINE", "TEN*", "ELEVEN")
    val lit = mutableSetOf("IT", "IS", hourWords[hour])
    when (m5) {
        0 -> lit += "O'CLOCK"
        5, 55 -> lit += "FIVE"
        10, 50 -> lit += "TEN"
        15, 45 -> { lit += "A"; lit += "QUARTER" }
        20, 40 -> lit += "TWENTY"
        25, 35 -> { lit += "TWENTY"; lit += "FIVE" }
        30 -> lit += "HALF"
    }
    if (m5 in 5..30) lit += "PAST" else if (m5 > 30) lit += "TO"
    val words = listOf("IT", "IS", "A", "QUARTER", "HALF", "TWENTY", "FIVE", "TEN", "TO", "PAST", "ONE", "TWO",
                       "THREE", "FOUR", "FIVE*", "SIX", "SEVEN", "EIGHT", "NINE", "TEN*", "ELEVEN", "TWELVE", "O'CLOCK")
    Card(padding = 16) {
        BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            // 23 words of about 5 letters: size the text by the area so every word fits.
            val size = minOf(maxWidth.value / 8f, maxHeight.value / 7f,
                             kotlin.math.sqrt(maxWidth.value * maxHeight.value / 190f)).coerceIn(8f, 60f)
            FlowRow(horizontalArrangement = Arrangement.spacedBy((size * 0.45f).dp, Alignment.CenterHorizontally),
                    verticalArrangement = Arrangement.spacedBy((size * 0.1f).dp)) {
                words.forEach { w ->
                    val on = w in lit
                    Text(w.removeSuffix("*"), fontSize = size.sp, fontWeight = if (on) FontWeight.SemiBold else FontWeight.Light,
                         color = if (on) Palette.text else Palette.line, fontFamily = FontFamily.Monospace)
                }
            }
        }
    }
}

@Composable
fun WorldClocks(cell: Cell, state: AppState) {
    val now = ticker()
    val zones = cell.opt("zones", "Tokyo=Asia/Tokyo, London=Europe/London, New York=America/New_York, Los Angeles=America/Los_Angeles")
        .split(',').mapNotNull { e -> e.split('=').takeIf { it.size == 2 }?.let { it[0].trim() to it[1].trim() } }
    val h24 = uses24h(cell, state)
    val here = Instant.fromEpochMilliseconds(now).toLocalDateTime(TimeZone.currentSystemDefault())
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceEvenly) {
            zones.forEach { (name, id) ->
                val tz = zoneOf(id)
                val t = Instant.fromEpochMilliseconds(now).toLocalDateTime(tz)
                val dayDiff = t.date.toEpochDays() - here.date.toEpochDays()
                val night = t.hour < 6 || t.hour >= 21
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Glyph(if (night) "moon" else "sun", if (night) Palette.purple else Palette.amber, 16.dp)
                    Spacer(Modifier.width(8.dp))
                    Text(name, color = Palette.text, fontSize = 15.sp, modifier = Modifier.weight(1f), maxLines = 1)
                    if (dayDiff != 0L) Label(if (dayDiff > 0) t("tomorrow") else t("yesterday"), Palette.faint)
                    Spacer(Modifier.width(8.dp))
                    Text(hhmm(t.hour, t.minute, h24), color = Palette.text, fontSize = 20.sp, fontWeight = FontWeight.Light)
                }
            }
        }
    }
}

@Composable
fun CalendarMonth(cell: Cell) {
    ticker(60_000)
    val today = localNow().date
    val first = LocalDate(today.year, today.month, 1)
    val sundayFirst = cell.opt("first") == "sun"
    val offset = if (sundayFirst) first.dayOfWeek.isoDayNumber % 7 else first.dayOfWeek.isoDayNumber - 1
    val days = first.daysUntil(first.plus(DatePeriod(months = 1)))
    val heads = (if (sundayFirst) listOf(6, 0, 1, 2, 3, 4, 5) else (0..6).toList()).map { t(weekdays[it]).take(2) }
    Card(padding = 10) {
        Column(Modifier.fillMaxSize()) {
            Title("${t(months[today.month.ordinal])} ${today.year}")
            Row(Modifier.fillMaxWidth()) { heads.forEach { Text(it, color = Palette.faint, fontSize = 11.sp, textAlign = TextAlign.Center, modifier = Modifier.weight(1f)) } }
            val cells = List(offset) { 0 } + (1..days).toList()
            cells.chunked(7).forEach { week ->
                Row(Modifier.fillMaxWidth().weight(1f), verticalAlignment = Alignment.CenterVertically) {
                    week.forEach { d ->
                        val isToday = d == today.day
                        Box(Modifier.weight(1f).fillMaxHeight().padding(1.dp).clip(RoundedCornerShape(6.dp))
                            .background(if (isToday) (LocalLook.current.accent ?: Palette.blue) else Color.Transparent),
                            contentAlignment = Alignment.Center) {
                            if (d > 0) Text(d.toString(), color = if (isToday) Palette.bg else Palette.text, fontSize = 12.sp)
                        }
                    }
                    repeat(7 - week.size) { Box(Modifier.weight(1f)) }
                }
            }
        }
    }
}

internal data class Event(val title: String, val start: Long, val end: Long, val allDay: Boolean, val calendar: String,
                          val color: String?, val location: String?)

internal fun events(state: AppState): List<Event> =
    state.data.value["agenda"].arr("events").mapNotNull { e ->
        Event(e.str("title") ?: return@mapNotNull null, e.long("start") ?: 0, e.long("end") ?: 0, e.bool("allDay"),
              e.str("calendar").orEmpty(), e.str("color"), e.str("location"))
    }

@Composable
fun NextUp(state: AppState) {
    val data by state.data.collectAsState()
    val now = ticker(30_000)
    val err = data["agenda"].error
    val next = events(state).filter { !it.allDay && it.end > now }.minByOrNull { it.start }
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center) {
            Label(t("Next up"), Palette.dim)
            when {
                err != null -> Label(err, Palette.faint)
                next == null -> Text(t("Nothing else today"), color = Palette.text, fontSize = 18.sp)
                else -> {
                    Text(next.title, color = Palette.text, fontSize = 20.sp, fontWeight = FontWeight.Medium, maxLines = 2)
                    val mins = (next.start - now) / 60_000
                    Label(if (next.start <= now) t("now · ends in %s", Fmt.ago(now, next.end))
                          else t("in %s", Fmt.ago(now, next.start)) + (next.location?.let { " · $it" } ?: ""),
                          if (mins in 0..10) Palette.amber else Palette.dim, 13.sp)
                }
            }
        }
    }
}

@Composable
fun TimeProgress(cell: Cell) {
    val now = ticker(60_000)
    val tz = TimeZone.currentSystemDefault()
    val t = Instant.fromEpochMilliseconds(now).toLocalDateTime(tz)
    fun frac(start: LocalDate, end: LocalDate): Float {
        val s = start.atStartOfDayIn(tz).toEpochMilliseconds()
        val e = end.atStartOfDayIn(tz).toEpochMilliseconds()
        return ((now - s).toFloat() / (e - s)).coerceIn(0f, 1f)
    }
    val d = t.date
    val weekStart = d.minus(DatePeriod(days = d.dayOfWeek.isoDayNumber - 1))
    val items = listOf(
        "day" to (t("Day") to frac(d, d.plus(DatePeriod(days = 1)))),
        "week" to (t("Week") to frac(weekStart, weekStart.plus(DatePeriod(days = 7)))),
        "month" to (t("Month") to frac(LocalDate(d.year, d.month, 1), LocalDate(d.year, d.month, 1).plus(DatePeriod(months = 1)))),
        "year" to (t("Year") to frac(LocalDate(d.year, 1, 1), LocalDate(d.year + 1, 1, 1))),
    )
    val span = cell.opt("span", "all")
    val shown = if (span == "all") items else items.filter { it.first == span }
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceEvenly) {
            shown.forEach { (_, p) ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Label(p.first, Palette.dim, modifier = Modifier.width(54.dp))
                    Bar(p.second, LocalLook.current.accent ?: Palette.blue, Modifier.weight(1f), 6.dp)
                    Label(" ${(p.second * 100).toInt()}%", Palette.text, modifier = Modifier.width(44.dp))
                }
            }
        }
    }
}

private fun parseDate(s: String): LocalDateTime? {
    val p = s.trim().split(' ', 'T')
    val d = runCatching { LocalDate.parse(p[0]) }.getOrNull() ?: return null
    val hm = p.getOrNull(1)?.split(':')?.mapNotNull { it.toIntOrNull() }
    return LocalDateTime(d.year, d.month.number, d.day, hm?.getOrNull(0) ?: 0, hm?.getOrNull(1) ?: 0)
}

@Composable
fun Countdown(cell: Cell) {
    val now = ticker()
    val target = parseDate(cell.opt("date"))?.toInstant(TimeZone.currentSystemDefault())?.toEpochMilliseconds()
    Card {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Label(cell.opt("title", t("Countdown")), Palette.dim, 13.sp)
            if (target == null) { Label(t("Set a date in this widget's options"), Palette.faint); return@Column }
            val left = (target - now) / 1000
            val d = left / 86400
            val h = (left % 86400) / 3600
            val m = (left % 3600) / 60
            if (left <= 0) Big(t("Now!"), 30f, Palette.green, FontWeight.Medium)
            else Big(if (d > 0) "${d}d ${h}h" else "${h}h ${m}m ${left % 60}s", 30f)
        }
    }
}

// Pomodoro, timers and the stopwatch keep their state in the phone's preferences, so they survive restarts.

private const val FOCUS_KEY = "focus.history"

private fun addFocus(state: AppState) {
    val day = localNow().date.toString()
    val map = runCatching { Json.parseToJsonElement(state.platform.prefs.get(FOCUS_KEY) ?: "{}").jsonObject }.getOrNull() ?: JsonObject(emptyMap())
    val count = (map[day] as? JsonPrimitive)?.content?.toIntOrNull() ?: 0
    state.platform.prefs.set(FOCUS_KEY, JsonObject(map + (day to JsonPrimitive(count + 1))).toString())
}

@Composable
fun Pomodoro(cell: Cell, state: AppState) {
    val now = ticker()
    val work = cell.int("work", 25) * 60_000L
    val rest = cell.int("break", 5) * 60_000L
    var phase by remember { mutableStateOf(state.pref(cell.id, "phase") ?: "work") }
    var endsAt by remember { mutableStateOf(state.pref(cell.id, "ends")?.toLongOrNull() ?: 0L) }
    var pausedLeft by remember { mutableStateOf(state.pref(cell.id, "left")?.toLongOrNull()) }
    fun save() {
        state.setPref(cell.id, "phase", phase); state.setPref(cell.id, "ends", endsAt.toString())
        state.setPref(cell.id, "left", pausedLeft?.toString())
    }
    val running = endsAt > 0 && pausedLeft == null
    LaunchedEffect(now) {
        if (running && now >= endsAt) {
            state.platform.device.haptic("long")
            if (phase == "work") { addFocus(state); phase = "break"; endsAt = now + rest } else { phase = "work"; endsAt = 0 }
            save()
        }
    }
    val total = if (phase == "work") work else rest
    val left = pausedLeft ?: if (endsAt > 0) (endsAt - now).coerceAtLeast(0) else total
    val color = if (phase == "work") Palette.red else Palette.green
    Card {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceEvenly) {
            Label(if (phase == "work") t("Focus") else t("Break"), color, 14.sp)
            Box(Modifier.weight(1f).aspectRatio(1f), contentAlignment = Alignment.Center) {
                Ring(1f - left.toFloat() / total, color, Modifier.fillMaxSize().padding(4.dp))
                Big(Fmt.clock(left / 1000.0), 26f)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                when {
                    running -> Pill(t("Pause")) { pausedLeft = (endsAt - nowMs()).coerceAtLeast(0); save() }
                    pausedLeft != null -> Pill(t("Resume"), color.copy(alpha = 0.3f)) { endsAt = nowMs() + pausedLeft!!; pausedLeft = null; save() }
                    else -> Pill(t("Start"), color.copy(alpha = 0.3f)) { endsAt = nowMs() + total; save() }
                }
                Pill(t("Reset")) { phase = "work"; endsAt = 0; pausedLeft = null; save() }
            }
        }
    }
}

@Composable
fun FocusHistory(state: AppState) {
    ticker(60_000)
    val map = runCatching { Json.parseToJsonElement(state.platform.prefs.get(FOCUS_KEY) ?: "{}").jsonObject }.getOrNull()
    val today = localNow().date
    val days = (6 downTo 0).map { today.minus(DatePeriod(days = it)) }
    val counts = days.map { (map?.get(it.toString()) as? JsonPrimitive)?.content?.toIntOrNull() ?: 0 }
    val max = (counts.maxOrNull() ?: 0).coerceAtLeast(4)
    Card {
        Column(Modifier.fillMaxSize()) {
            Title(t("Focus history"), t("%d this week", counts.sum()))
            Row(Modifier.fillMaxWidth().weight(1f).padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.Bottom) {
                days.forEachIndexed { i, d ->
                    Column(Modifier.weight(1f).fillMaxHeight(), horizontalAlignment = Alignment.CenterHorizontally,
                           verticalArrangement = Arrangement.Bottom) {
                        if (counts[i] > 0) Label(counts[i].toString(), Palette.dim, 10.sp)
                        Box(Modifier.fillMaxWidth().fillMaxHeight((counts[i].toFloat() / max).coerceAtLeast(0.03f)).weight(1f, fill = false)
                            .clip(RoundedCornerShape(4.dp)).background(if (d == today) Palette.red else Palette.red.copy(alpha = 0.5f)))
                        Label(t(weekdays[d.dayOfWeek.ordinal]).take(2), Palette.faint, 10.sp)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun QuickTimer(cell: Cell, state: AppState) {
    val now = ticker()
    var endsAt by remember { mutableStateOf(state.pref(cell.id, "ends")?.toLongOrNull() ?: 0L) }
    var rang by remember { mutableStateOf(false) }
    LaunchedEffect(now) {
        if (endsAt in 1..now && !rang) { rang = true; state.platform.device.haptic("long"); state.toast(t("Timer done")) }
    }
    val presets = cell.opt("presets", "1, 3, 5, 10, 25").split(',').mapNotNull { it.trim().toIntOrNull() }
    Card {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceEvenly) {
            if (endsAt > 0) {
                val left = (endsAt - now).coerceAtLeast(0)
                Big(if (left == 0L) t("Done") else Fmt.clock(left / 1000.0), 30f, if (left == 0L) Palette.green else Palette.text)
                Pill(t("Clear")) { endsAt = 0; rang = false; state.setPref(cell.id, "ends", null) }
            } else {
                Label(t("Quick timer"), Palette.dim)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    presets.forEach { m ->
                        Pill("${m}m") { endsAt = nowMs() + m * 60_000L; rang = false; state.setPref(cell.id, "ends", endsAt.toString()) }
                    }
                }
            }
        }
    }
}

@Composable
fun Stopwatch(cell: Cell, state: AppState) {
    val now = ticker(100)
    var start by remember { mutableStateOf(state.pref(cell.id, "start")?.toLongOrNull()) }
    var acc by remember { mutableStateOf(state.pref(cell.id, "acc")?.toLongOrNull() ?: 0L) }
    var laps by remember { mutableStateOf(state.pref(cell.id, "laps")?.split(',')?.mapNotNull { it.toLongOrNull() } ?: emptyList()) }
    fun save() { state.setPref(cell.id, "start", start?.toString()); state.setPref(cell.id, "acc", acc.toString())
                 state.setPref(cell.id, "laps", laps.joinToString(",")) }
    val elapsed = acc + (start?.let { now - it } ?: 0)
    fun fmt(ms: Long) = Fmt.clock(ms / 1000.0) + "." + ((ms % 1000) / 100)
    Card {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceEvenly) {
            Big(fmt(elapsed), 30f)
            laps.takeLast(2).reversed().forEachIndexed { i, l -> Label(t("Lap %d", laps.size - i) + "  " + fmt(l), Palette.dim) }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (start == null) Pill(if (elapsed == 0L) t("Start") else t("Resume"), Palette.green.copy(alpha = 0.3f)) { start = nowMs(); save() }
                else {
                    Pill(t("Stop"), Palette.red.copy(alpha = 0.3f)) { acc += nowMs() - start!!; start = null; save() }
                    Pill(t("Lap")) { laps = laps + elapsed; save() }
                }
                if (start == null && elapsed > 0) Pill(t("Reset")) { acc = 0; laps = emptyList(); save() }
            }
        }
    }
}

@Composable
fun MeetingTimer(cell: Cell, state: AppState) {
    val now = ticker()
    val length = cell.int("minutes", 30) * 60_000L
    var start by remember { mutableStateOf(state.pref(cell.id, "start")?.toLongOrNull()) }
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceEvenly) {
            val s = start
            if (s == null) {
                Label(t("Meeting timer · %d min", cell.int("minutes", 30)), Palette.dim)
                Pill(t("Start meeting"), Palette.blue.copy(alpha = 0.3f)) { start = nowMs(); state.setPref(cell.id, "start", start.toString()) }
            } else {
                val el = now - s
                val f = el.toFloat() / length
                val c = when { f >= 1f -> Palette.red; f >= 0.85f -> Palette.amber; else -> Palette.green }
                Row(verticalAlignment = Alignment.Bottom) {
                    Big(Fmt.clock(el / 1000.0), 28f, c)
                    Label("  / ${length / 60_000} min", Palette.dim)
                }
                Bar(f, c, Modifier.fillMaxWidth(), 8.dp)
                Pill(t("End")) { start = null; state.setPref(cell.id, "start", null) }
            }
        }
    }
}
