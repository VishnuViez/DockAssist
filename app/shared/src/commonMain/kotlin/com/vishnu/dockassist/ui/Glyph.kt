package com.vishnu.dockassist.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.ui.widgets.Label

/** The app's icons, by name (see design/glyphs/glyphs.json). */
object Glyphs {
    private val cache = mutableMapOf<String, ImageVector>()

    fun has(name: String?): Boolean = name != null && name in glyphPaths

    fun vector(name: String): ImageVector? {
        cache[name]?.let { return it }
        val d = glyphPaths[name] ?: return null
        // Material Symbols draw in a 960 box whose y runs from -960 to 0, so the path is shifted down by 960.
        return ImageVector.Builder(name, 24.dp, 24.dp, 960f, 960f)
            .addGroup(translationY = 960f)
            .addPath(addPathNodes(d), fill = SolidColor(Color.Black))
            .clearGroup()
            .build()
            .also { cache[name] = it }
    }
}

/** One icon, tinted. Draws nothing for a name the app doesn't know. */
@Composable
fun Glyph(name: String, tint: Color = Palette.text, size: Dp = 20.dp, modifier: Modifier = Modifier) {
    val v = remember(name) { Glyphs.vector(name) } ?: return
    Image(rememberVectorPainter(v), contentDescription = null, colorFilter = ColorFilter.tint(tint),
          modifier = modifier.size(size))
}

/** A tappable icon with a comfortable touch area. */
@Composable
fun GlyphButton(name: String, tint: Color = Palette.text, size: Dp = 20.dp, onClick: () -> Unit) {
    Glyph(name, tint, size, Modifier.clip(CircleShape).clickable(onClick = onClick).padding(6.dp))
}

/** An icon followed by a one-line label. */
@Composable
fun GlyphLabel(name: String, text: String, color: Color = Palette.dim, size: TextUnit = 12.sp, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Glyph(name, color, (size.value * 1.25f).dp)
        if (text.isNotEmpty()) { Spacer(Modifier.width(4.dp)); Label(text, color, size) }
    }
}
