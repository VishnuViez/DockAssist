package com.vishnu.dockassist.ui.widgets

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import com.vishnu.dockassist.protocol.Session
import com.vishnu.dockassist.protocol.SessionDetailMsg
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.ui.Card
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.Palette
import com.vishnu.dockassist.ui.GlyphLabel
import kotlinx.coroutines.delay
import kotlin.time.Clock

private fun statusColor(s: String): Color = when (s) {
    "busy" -> Palette.blue
    "waiting" -> Palette.amber
    else -> Palette.faint
}

private fun statusText(s: Session): String = when (s.status) {
    "busy" -> "Working"
    "waiting" -> s.waitingFor?.let { "Needs you: $it" } ?: "Needs you"
    else -> "Idle"
}

/** "mcp__Claude_Browser__browser_batch" → "browser_batch". */
fun shortTool(name: String): String = if (name.startsWith("mcp__")) name.substringAfterLast("__") else name

/** "claude-opus-5-5" → "Opus 5.5". */
fun shortModel(m: String?): String? {
    m ?: return null
    val parts = m.removePrefix("claude-").split('-')
    val family = parts.firstOrNull()?.replaceFirstChar { it.uppercase() } ?: return m
    val ver = parts.drop(1).takeWhile { p -> p.all { it.isDigit() } && p.length <= 2 }.joinToString(".")
    return if (ver.isEmpty()) family else "$family $ver"
}

@Composable
fun SessionsWidget(state: AppState) {
    val list by state.sessions.collectAsState()
    var now by remember { mutableLongStateOf(Clock.System.now().toEpochMilliseconds()) }
    LaunchedEffect(Unit) { while (true) { delay(1000); now = Clock.System.now().toEpochMilliseconds() } }
    var open by remember { mutableStateOf<Session?>(null) }
    Card(padding = 12) {
        Column(Modifier.fillMaxSize()) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Claude Code", color = Palette.text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.weight(1f))
                val busy = list.count { it.status == "busy" }
                val waiting = list.count { it.status == "waiting" }
                Label(listOfNotNull(
                    "${list.size} session${if (list.size == 1) "" else "s"}",
                    if (busy > 0) "$busy working" else null,
                    if (waiting > 0) "$waiting waiting" else null,
                ).joinToString(" · "), Palette.dim)
            }
            Spacer(Modifier.height(8.dp))
            if (list.isEmpty()) {
                Unavailable("No Claude Code sessions running on the Mac")
            } else {
                LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(list, key = { it.id }) { s -> SessionRow(s, now) { open = s } }
                }
            }
        }
    }
    open?.let { s -> SessionDetailDialog(state, s) { open = null } }
}

@Composable
private fun SessionRow(s: Session, now: Long, onClick: () -> Unit) {
    val pulse = rememberInfiniteTransition()
    val a by pulse.animateFloat(0.35f, 1f, infiniteRepeatable(tween(900), RepeatMode.Reverse))
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Palette.cardHi).clickable(onClick = onClick)
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(10.dp).clip(CircleShape).background(statusColor(s.status))
                .alpha(if (s.status == "busy") a else 1f))
            Spacer(Modifier.size(8.dp))
            Text(s.name, color = Palette.text, fontSize = 15.sp, fontWeight = FontWeight.Medium, maxLines = 1,
                 overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            Label(statusText(s) + if (s.since > 0) " · ${Fmt.ago(s.since, now)}" else "", statusColor(s.status))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Label(s.project, Palette.dim, modifier = Modifier.weight(1f, fill = false))
            shortModel(s.model)?.let { Label(it, Palette.purple) }
            s.lastTool?.let { GlyphLabel("build", shortTool(it), Palette.dim) }
            Label("↑ ${Fmt.tokens(s.tokensOut)} out", Palette.dim)
        }
        val ctx = s.context
        val win = s.contextWindow
        if (ctx != null && win != null && win > 0) {
            val f = ctx.toFloat() / win
            Row(verticalAlignment = Alignment.CenterVertically) {
                Bar(f, if (f > 0.8f) Palette.amber else Palette.blue, Modifier.weight(1f), 4.dp)
                Spacer(Modifier.size(8.dp))
                Label("context ${(f * 100).toInt()}%", Palette.faint, 11.sp)
            }
        }
    }
}

@Composable
private fun SessionDetailDialog(state: AppState, s: Session, onClose: () -> Unit) {
    var detail by remember { mutableStateOf<SessionDetailMsg?>(null) }
    var loading by remember { mutableStateOf(true) }
    LaunchedEffect(s.id) { detail = state.sessionDetail(s.id); loading = false }
    Dialog(onDismissRequest = onClose) {
        Column(
            Modifier.widthIn(max = 520.dp).fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Palette.card)
                .padding(20.dp).verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            val d = detail?.session ?: s
            Text(d.name, color = Palette.text, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
            Label(d.cwd, Palette.dim)
            InfoRow("Status", statusText(d))
            InfoRow("Model", d.model ?: "–")
            InfoRow("Running for", if (d.startedAt > 0) Fmt.ago(d.startedAt, Clock.System.now().toEpochMilliseconds()) else "–")
            InfoRow("Output tokens", Fmt.tokens(d.tokensOut))
            InfoRow("Input tokens", Fmt.tokens(d.tokensIn))
            InfoRow("Cache read / write", "${Fmt.tokens(d.cacheRead)} / ${Fmt.tokens(d.cacheWrite)}")
            InfoRow("Context", d.context?.let { c -> "${Fmt.tokens(c)} of ${Fmt.tokens(d.contextWindow)}" } ?: "–")
            if (loading) CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
            detail?.let { det ->
                if (det.tools.isNotEmpty()) {
                    Text("Tools used", color = Palette.text, fontWeight = FontWeight.Medium)
                    Label(det.tools.take(8).joinToString("  ") { "${shortTool(it.name)} ${it.count}" }, Palette.dim, 13.sp)
                }
                if (det.messages.isNotEmpty()) {
                    Text("Recent", color = Palette.text, fontWeight = FontWeight.Medium)
                    det.messages.forEach { m ->
                        Text((if (m.role == "user") "You: " else "Claude: ") + m.text, fontSize = 13.sp,
                             color = if (m.role == "user") Palette.blue else Palette.text, maxLines = 6, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            Text("Close", color = Palette.blue, fontWeight = FontWeight.SemiBold,
                 modifier = Modifier.align(Alignment.End).clickable(interactionSource = remember { MutableInteractionSource() },
                                                                    indication = null, onClick = onClose).padding(6.dp))
        }
    }
}

@Composable
private fun InfoRow(k: String, v: String) {
    Row { Label(k, Palette.dim, 13.sp, Modifier.weight(1f)); Label(v, Palette.text, 13.sp) }
}
