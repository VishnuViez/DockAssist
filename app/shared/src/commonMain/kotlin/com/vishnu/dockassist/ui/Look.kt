package com.vishnu.dockassist.ui

import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * How widgets are drawn. Set globally (Layout.style), per page (Page.style) and per widget (Cell.style); each
 * level overrides only the keys it sets. Keys: preset, radius, gap, pad, pagepad, border, shadow, surface (hex or
 * "none"), fontscale, font (default/mono/serif), accent (hex), bg (page background hex), theme.
 */
data class Look(
    val radius: Dp = 18.dp,
    val gap: Dp = 8.dp,
    val padScale: Float = 1f,
    val pagePad: Dp = 6.dp,
    val surface: Color? = null,
    val showSurface: Boolean = true,
    val border: Boolean = false,
    val shadow: Boolean = false,
    val fontScale: Float = 1f,
    val font: String = "default",
    val accent: Color? = null,
    val pageBg: Color? = null,
)

val LocalLook = staticCompositionLocalOf { Look() }

object Looks {
    /** The appearance presets, as style maps. */
    val presets: List<Pair<String, Map<String, String>>> = listOf(
        "Original" to mapOf("preset" to "original"),
        "Rounded cards" to mapOf("preset" to "rounded", "radius" to "26", "gap" to "10", "shadow" to "1"),
        "Flat" to mapOf("preset" to "flat", "radius" to "4", "gap" to "4", "border" to "1"),
        "Content only" to mapOf("preset" to "content", "surface" to "none", "gap" to "12"),
        "Seamless panel" to mapOf("preset" to "seamless", "radius" to "0", "gap" to "1", "pagepad" to "0"),
    )

    private val presetMap = presets.associate { it.second["preset"]!! to it.second }

    fun resolve(vararg levels: Map<String, String>?): Look {
        val merged = mutableMapOf<String, String>()
        for (l in levels) {
            if (l == null) continue
            l["preset"]?.let { p -> presetMap[p]?.let { merged.putAll(it) } }
            merged.putAll(l.filterValues { it.isNotEmpty() })
        }
        val d = Look()
        fun dp(k: String, def: Dp) = merged[k]?.toFloatOrNull()?.coerceIn(0f, 64f)?.dp ?: def
        val surface = merged["surface"]
        return Look(
            radius = dp("radius", d.radius), gap = dp("gap", d.gap),
            padScale = merged["pad"]?.toFloatOrNull()?.let { (it / 12f).coerceIn(0f, 3f) } ?: 1f,
            pagePad = dp("pagepad", d.pagePad),
            surface = if (surface == null || surface == "none") null else Palette.parse(surface, Palette.card),
            showSurface = surface != "none",
            border = merged["border"] == "1", shadow = merged["shadow"] == "1",
            fontScale = merged["fontscale"]?.toFloatOrNull()?.coerceIn(0.6f, 2f) ?: 1f,
            font = merged["font"] ?: "default",
            accent = merged["accent"]?.let { Palette.parse(it, Palette.blue) },
            pageBg = merged["bg"]?.let { Palette.parse(it, Palette.bg) },
        )
    }
}
