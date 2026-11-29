package com.vishnu.dockassist.ui.widgets

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.protocol.StatsSample
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.Palette
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import com.vishnu.dockassist.ui.Glyphs

/** A metric's value: percentages for loads, bytes/s for network, ms for ping, °C for temperature. */
fun metricValue(s: StatsSample?, metric: String): Double? {
    s ?: return null
    return when (metric) {
        "cpu" -> s.cpu
        "gpu" -> s.gpu
        "ram" -> if (s.memTotal > 0) s.memUsed * 100.0 / s.memTotal else null
        "net" -> s.netDown + s.netUp
        "down" -> s.netDown
        "up" -> s.netUp
        "ping" -> s.ping
        "cputemp" -> s.cpuTemp
        "swap" -> s.swapUsed.toDouble()
        "battery" -> s.battery?.pct?.toDouble()
        "disk" -> s.disks.firstOrNull()?.let { if (it.total > 0) it.used * 100.0 / it.total else null }
        "uptime" -> s.uptime.toDouble()
        else -> null  // vram, gputemp, power, clocks: not reported by Macs
    }
}

fun metricLabel(metric: String): String = when (metric) {
    "cpu" -> "CPU"; "gpu" -> "GPU"; "ram" -> "Memory"; "net" -> "Network"; "down" -> "Download"; "up" -> "Upload"
    "ping" -> "Ping"; "cputemp" -> "CPU temp"; "vram" -> "VRAM"; "gputemp" -> "GPU temp"; "swap" -> "Swap"
    "battery" -> "Battery"; "disk" -> "Disk"; "uptime" -> "Uptime"; else -> metric.uppercase()
}

fun metricText(metric: String, v: Double?): String {
    v ?: return "–"
    return when (metric) {
        "net", "down", "up" -> Fmt.rate(v)
        "ping" -> "${Fmt.fixed(v, if (v < 10) 1 else 0)} ms"
        "cputemp", "gputemp" -> "${Fmt.fixed(v, 0)}°"
        "swap" -> Fmt.bytes(v.toLong())
        "uptime" -> Fmt.uptime(v.toLong())
        else -> Fmt.pct(v)
    }
}

fun isPercent(metric: String) = metric in setOf("cpu", "gpu", "ram", "vram", "battery", "disk")

@Composable
fun Label(text: String, color: Color = Palette.dim, size: TextUnit = 12.sp, modifier: Modifier = Modifier) {
    Text(text, color = color, fontSize = size, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = modifier)
}

/** Line chart of [values] (oldest first). [max] fixes the top of the scale; null auto-scales. */
@Composable
fun Sparkline(values: List<Double?>, color: Color, modifier: Modifier = Modifier, max: Double? = 100.0,
              fill: Boolean = true, points: Int = 90) {
    Canvas(modifier) { drawSeries(values, color, max, fill, points) }
}

fun DrawScope.drawSeries(values: List<Double?>, color: Color, max: Double?, fill: Boolean, points: Int,
                         strokeWidth: Float = 2.dp.toPx()) {
    val vals = values.takeLast(points)
    if (vals.size < 2) return
    val top = max ?: (vals.filterNotNull().maxOrNull()?.takeIf { it > 0 } ?: 1.0) * 1.15
    val step = size.width / (points - 1).coerceAtLeast(1)
    val x0 = size.width - step * (vals.size - 1)
    val line = Path()
    var started = false
    var firstX = 0f
    var lastX = 0f
    vals.forEachIndexed { i, v ->
        v ?: return@forEachIndexed
        val x = x0 + i * step
        val y = size.height - (v / top).toFloat().coerceIn(0f, 1f) * size.height
        if (!started) { line.moveTo(x, y); firstX = x; started = true } else line.lineTo(x, y)
        lastX = x
    }
    if (!started) return
    if (fill) {
        val area = Path().apply { addPath(line); lineTo(lastX, size.height); lineTo(firstX, size.height); close() }
        drawPath(area, Brush.verticalGradient(listOf(color.copy(alpha = 0.35f), color.copy(alpha = 0f))))
    }
    drawPath(line, color, style = Stroke(width = strokeWidth, cap = StrokeCap.Round, join = StrokeJoin.Round))
}

/** A 270° ring gauge. */
@Composable
fun Ring(fraction: Float, color: Color, modifier: Modifier = Modifier, thickness: Dp = 10.dp) {
    Canvas(modifier) {
        val t = thickness.toPx()
        val d = minOf(size.width, size.height) - t
        val tl = Offset((size.width - d) / 2, (size.height - d) / 2)
        drawArc(Palette.line, 135f, 270f, false, tl, Size(d, d), style = Stroke(t, cap = StrokeCap.Round))
        if (fraction > 0f) {
            drawArc(color, 135f, 270f * fraction.coerceIn(0f, 1f), false, tl, Size(d, d), style = Stroke(t, cap = StrokeCap.Round))
        }
    }
}

@Composable
fun Bar(fraction: Float, color: Color, modifier: Modifier = Modifier, height: Dp = 8.dp) {
    Box(modifier.fillMaxWidth().height(height).clip(RoundedCornerShape(height / 2)).background(Palette.line)) {
        Box(Modifier.fillMaxHeight().fillMaxWidth(fraction.coerceIn(0f, 1f)).clip(RoundedCornerShape(height / 2))
            .background(color))
    }
}

/** Media controls, drawn with the app's icon set (see [Glyphs]). */
enum class Glyph(val icon: String) { Play("play"), Pause("pause"), Next("next"), Previous("previous"), Speaker("volume"), Muted("mute") }

@Composable
fun GlyphIcon(g: Glyph, color: Color, modifier: Modifier) {
    val v = remember(g) { Glyphs.vector(g.icon) } ?: return
    androidx.compose.foundation.Image(rememberVectorPainter(v), null, modifier, colorFilter = ColorFilter.tint(color))
}

/** Placeholder for widgets whose data the Mac doesn't provide. */
@Composable
fun Unavailable(text: String) {
    Box(Modifier.fillMaxWidth().fillMaxHeight(), contentAlignment = Alignment.Center) {
        Text(text, color = Palette.faint, fontSize = 13.sp)
    }
}
