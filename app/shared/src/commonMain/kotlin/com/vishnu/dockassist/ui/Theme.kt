package com.vishnu.dockassist.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.ui.draw.shadow
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import kotlin.math.abs
import kotlin.math.roundToLong

object Palette {
    // Surfaces change with the theme (dark, AMOLED black, dim); the root recomposes when it changes.
    var bg = Color(0xFF0D1015)
    var card = Color(0xFF161A21)
    var cardHi = Color(0xFF1E232C)
    var line = Color(0xFF2A303B)

    fun applyTheme(theme: String?) {
        when (theme) {
            "amoled" -> { bg = Color.Black; card = Color(0xFF0B0C0E); cardHi = Color(0xFF15171B); line = Color(0xFF22262D) }
            "slate" -> { bg = Color(0xFF151A22); card = Color(0xFF1F2631); cardHi = Color(0xFF283140); line = Color(0xFF364152) }
            "warm" -> { bg = Color(0xFF14110F); card = Color(0xFF1E1A17); cardHi = Color(0xFF2A2420); line = Color(0xFF3A322C) }
            else -> { bg = Color(0xFF0D1015); card = Color(0xFF161A21); cardHi = Color(0xFF1E232C); line = Color(0xFF2A303B) }
        }
    }
    val text = Color(0xFFE8EAED)
    val dim = Color(0xFF8A93A3)
    val faint = Color(0xFF5A6270)
    val blue = Color(0xFF7AA2F7)
    val green = Color(0xFF7BD88F)
    val amber = Color(0xFFE5C07B)
    val red = Color(0xFFF07178)
    val purple = Color(0xFFC3A6FF)
    val cyan = Color(0xFF6CD4E0)
    val orange = Color(0xFFF2A65A)

    fun forMetric(m: String): Color = when (m) {
        "cpu" -> blue
        "gpu" -> purple
        "ram", "mem" -> green
        "net", "down" -> cyan
        "up" -> orange
        "ping" -> amber
        "cputemp" -> red
        else -> blue
    }

    /** Load colour: calm under 60 %, amber to 85 %, red above. */
    fun forLoad(pct: Double): Color = when {
        pct >= 85 -> red
        pct >= 60 -> amber
        else -> green
    }

    fun parse(hex: String?, fallback: Color = cardHi): Color {
        val s = hex?.removePrefix("#") ?: return fallback
        val v = s.toLongOrNull(16) ?: return fallback
        return if (s.length == 6) Color(0xFF000000 or v) else fallback
    }
}

@Composable
fun DockTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = Palette.blue, background = Palette.bg, surface = Palette.card, onSurface = Palette.text,
            onBackground = Palette.text, surfaceVariant = Palette.cardHi, secondary = Palette.purple,
            error = Palette.red,
        ),
        content = content,
    )
}

/** The panel every widget sits on, drawn as the current appearance says (radius, surface, border, padding). */
@Composable
fun Card(modifier: Modifier = Modifier, padding: Int = 12, content: @Composable BoxScope.() -> Unit) {
    val look = LocalLook.current
    val shape = RoundedCornerShape(look.radius)
    var m = modifier.fillMaxSize()
    if (look.shadow) m = m.shadow(6.dp, shape, clip = false)
    m = m.clip(shape)
    if (look.showSurface) m = m.background(look.surface ?: Palette.card)
    if (look.border) m = m.border(1.dp, Palette.line, shape)
    Box(m.padding((padding * look.padScale).dp), content = content)
}

object Fmt {
    fun fixed(v: Double, decimals: Int): String {
        if (decimals <= 0) return v.roundToLong().toString()
        var f = 1L
        repeat(decimals) { f *= 10 }
        val r = (abs(v) * f).roundToLong()
        val sign = if (v < 0 && r != 0L) "-" else ""
        return "$sign${r / f}.${(r % f).toString().padStart(decimals, '0')}"
    }

    fun pct(v: Double?): String = v?.let { "${it.roundToLong()}%" } ?: "–"

    fun bytes(b: Long): String {
        val units = listOf("B", "KB", "MB", "GB", "TB")
        var v = b.toDouble()
        var i = 0
        while (v >= 1024 && i < units.lastIndex) { v /= 1024; i++ }
        return "${fixed(v, if (v < 10 && i > 0) 1 else 0)} ${units[i]}"
    }

    fun rate(bytesPerSec: Double): String {
        val units = listOf("B/s", "KB/s", "MB/s", "GB/s")
        var v = bytesPerSec
        var i = 0
        while (v >= 1000 && i < units.lastIndex) { v /= 1024; i++ }
        return "${fixed(v, if (v < 10 && i > 0) 1 else 0)} ${units[i]}"
    }

    fun clock(seconds: Double): String {
        val s = seconds.coerceAtLeast(0.0).toLong()
        val h = s / 3600
        val m = (s % 3600) / 60
        val sec = (s % 60).toString().padStart(2, '0')
        return if (h > 0) "$h:${m.toString().padStart(2, '0')}:$sec" else "$m:$sec"
    }

    fun uptime(seconds: Long): String {
        val d = seconds / 86400
        val h = (seconds % 86400) / 3600
        val m = (seconds % 3600) / 60
        return when {
            d > 0 -> "${d}d ${h}h"
            h > 0 -> "${h}h ${m}m"
            else -> "${m}m"
        }
    }

    fun ago(ms: Long, now: Long): String {
        val s = ((now - ms) / 1000).coerceAtLeast(0)
        return when {
            s < 60 -> "${s}s"
            s < 3600 -> "${s / 60}m"
            s < 86400 -> "${s / 3600}h ${(s % 3600) / 60}m"
            else -> "${s / 86400}d"
        }
    }

    fun tokens(n: Long?): String {
        val v = n ?: return "–"
        return when {
            v >= 1_000_000 -> "${fixed(v / 1_000_000.0, 1)}M"
            v >= 1_000 -> "${fixed(v / 1_000.0, if (v >= 100_000) 0 else 1)}k"
            else -> v.toString()
        }
    }
}
