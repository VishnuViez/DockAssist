package com.vishnu.dockassist.ui.widgets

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
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.protocol.Proc
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.ui.Card
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.Palette

@Composable
fun StatTile(cell: Cell, state: AppState) {
    val metric = cell.opts["metric"] ?: "cpu"
    val s by state.stats.collectAsState()
    val hist by state.history.collectAsState()
    val v = metricValue(s, metric)
    val color = Palette.forMetric(metric)
    Card {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val big = (maxHeight.value * 0.34f).coerceIn(18f, 54f).sp
            Sparkline(hist.map { metricValue(it, metric) }, color, Modifier.fillMaxSize().padding(top = maxHeight * 0.45f),
                      max = if (isPercent(metric)) 100.0 else null)
            Column {
                Label(metricLabel(metric))
                Text(if (v == null && metric == "gpu") "–" else metricText(metric, v), color = Palette.text, fontSize = big,
                     fontWeight = FontWeight.SemiBold, maxLines = 1)
                val sub = when (metric) {
                    "ram" -> s?.let { "${Fmt.bytes(it.memUsed)} of ${Fmt.bytes(it.memTotal)}" }
                    "net" -> s?.let { "↓ ${Fmt.rate(it.netDown)}  ↑ ${Fmt.rate(it.netUp)}" }
                    "cpu" -> s?.let { st -> st.cpuTemp?.let { "${st.cores.size} cores · ${Fmt.fixed(it, 0)}°" } ?: "${st.cores.size} cores" }
                    "gpu" -> s?.gpuName
                    else -> null
                }
                sub?.let { Label(it, Palette.dim, 11.sp) }
            }
        }
    }
}

@Composable
fun Gauge(cell: Cell, state: AppState) {
    val metric = cell.opts["metric"] ?: "cpu"
    val s by state.stats.collectAsState()
    val v = metricValue(s, metric)
    val frac = when {
        v == null -> 0f
        isPercent(metric) -> (v / 100).toFloat()
        metric == "cputemp" -> (v / 105).toFloat()
        else -> 0f
    }
    Card {
        BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            val d = minOf(maxWidth, maxHeight - 18.dp)
            Box(Modifier.size(d), contentAlignment = Alignment.Center) {
                Ring(frac, if (isPercent(metric)) Palette.forLoad(v ?: 0.0) else Palette.forMetric(metric), Modifier.fillMaxSize(),
                     thickness = (d.value * 0.09f).dp)
                Text(metricText(metric, v), color = Palette.text, fontSize = (d.value * 0.2f).sp, fontWeight = FontWeight.SemiBold)
            }
            Label(metricLabel(metric), modifier = Modifier.align(Alignment.BottomCenter))
        }
    }
}

@Composable
fun Chart(cell: Cell, state: AppState) {
    val metrics = (cell.opts["metrics"] ?: "cpu,gpu,ram").split(',').map { it.trim() }.filter { it.isNotEmpty() }
    val hist by state.history.collectAsState()
    val s by state.stats.collectAsState()
    val pctScale = metrics.all { isPercent(it) }
    Card {
        Column(Modifier.fillMaxSize()) {
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                metrics.forEach { m ->
                    Box(Modifier.size(8.dp).clip(CircleShape).background(Palette.forMetric(m)))
                    Spacer(Modifier.width(4.dp))
                    Label("${metricLabel(m)} ${metricText(m, metricValue(s, m))}", Palette.text)
                }
                Spacer(Modifier.weight(1f))
                Label("90 s", Palette.faint, 11.sp)
            }
            Spacer(Modifier.height(6.dp))
            Box(Modifier.fillMaxSize()) {
                // For mixed units each series gets its own scale.
                metrics.forEach { m ->
                    Sparkline(hist.map { metricValue(it, m) }, Palette.forMetric(m), Modifier.fillMaxSize(),
                              max = if (pctScale || isPercent(m)) 100.0 else null, fill = metrics.size == 1)
                }
            }
        }
    }
}

@Composable
fun Meters(state: AppState) {
    val s by state.stats.collectAsState()
    Card {
        val st = s
        if (st == null) { Unavailable("Waiting for the Mac…"); return@Card }
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            MeterRow("Memory", st.memUsed, st.memTotal, Palette.green)
            if (st.swapUsed > 0) Row {
                Label("Swap", Palette.dim); Spacer(Modifier.weight(1f)); Label(Fmt.bytes(st.swapUsed), Palette.text)
            }
            st.disks.take(3).forEach { MeterRow(it.name, it.used, it.total, Palette.blue) }
            Row {
                Label("Up ${Fmt.uptime(st.uptime)}", Palette.dim)
                Spacer(Modifier.weight(1f))
                st.battery?.let { b -> Label("Battery ${b.pct}%${if (b.charging) " · charging" else if (b.plugged) " · plugged in" else ""}", Palette.text) }
            }
        }
    }
}

@Composable
private fun MeterRow(name: String, used: Long, total: Long, color: androidx.compose.ui.graphics.Color) {
    val f = if (total > 0) used.toFloat() / total else 0f
    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Row {
            Label(name, Palette.text, modifier = Modifier.weight(1f))
            Label("${Fmt.bytes(used)} / ${Fmt.bytes(total)}", Palette.dim, 11.sp)
        }
        Bar(f, if (f > 0.9f) Palette.red else color)
    }
}

@Composable
fun GpuDetails(state: AppState) {
    val s by state.stats.collectAsState()
    val hist by state.history.collectAsState()
    val caps by state.caps.collectAsState()
    Card {
        val st = s
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Label(st?.gpuName ?: "GPU", Palette.text, 14.sp)
            if (!caps.gpu || st?.gpu == null) {
                Unavailable("This Mac doesn't report GPU load")
                return@Column
            }
            BoxWithConstraints(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                val d = minOf(maxWidth, maxHeight)
                Box(Modifier.size(d), contentAlignment = Alignment.Center) {
                    Ring((st.gpu / 100).toFloat(), Palette.purple, Modifier.fillMaxSize(), (d.value * 0.08f).dp)
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(Fmt.pct(st.gpu), color = Palette.text, fontSize = (d.value * 0.18f).sp, fontWeight = FontWeight.SemiBold)
                        Label("load")
                    }
                }
            }
            Sparkline(hist.map { it.gpu }, Palette.purple, Modifier.fillMaxWidth().height(44.dp))
            Row {
                Label("Unified memory", Palette.dim, modifier = Modifier.weight(1f))
                Label(Fmt.bytes(st.memTotal), Palette.text)
            }
            st.cpuTemp?.let { t -> Row { Label("CPU temp", Palette.dim, modifier = Modifier.weight(1f)); Label("${Fmt.fixed(t, 0)}°C", Palette.text) } }
        }
    }
}

@Composable
fun TopProcs(cell: Cell, state: AppState) {
    val list by state.procs.collectAsState()
    val byMem = cell.opts["sort"] == "mem"
    val top = (if (byMem) list.sortedByDescending { it.mem } else list).take(5)
    Card {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row { Label("Top apps", Palette.text); Spacer(Modifier.weight(1f)); Label(if (byMem) "memory" else "CPU", Palette.faint, 11.sp) }
            if (top.isEmpty()) Unavailable("Waiting for the Mac…")
            val maxCpu = top.maxOfOrNull { it.cpu }?.coerceAtLeast(1.0) ?: 1.0
            val maxMem = top.maxOfOrNull { it.mem }?.coerceAtLeast(1) ?: 1
            top.forEach { p ->
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Row {
                        Label(p.name + if (p.count > 1) " (${p.count})" else "", Palette.text, modifier = Modifier.weight(1f))
                        Label(if (byMem) Fmt.bytes(p.mem) else "${Fmt.fixed(p.cpu, 1)}%", Palette.dim, 11.sp)
                    }
                    Bar(if (byMem) p.mem.toFloat() / maxMem else (p.cpu / maxCpu).toFloat(),
                        if (byMem) Palette.green else Palette.blue, height = 4.dp)
                }
            }
        }
    }
}

@Composable
fun Processes(state: AppState) {
    val list by state.procs.collectAsState()
    val caps by state.caps.collectAsState()
    var confirm by remember { mutableStateOf<Proc?>(null) }
    Card(padding = 10) {
        Column(Modifier.fillMaxSize()) {
            Row(Modifier.padding(horizontal = 4.dp, vertical = 2.dp)) {
                Label("App", Palette.faint, 11.sp, Modifier.weight(1f))
                Label("CPU", Palette.faint, 11.sp, Modifier.width(56.dp))
                Label("Memory", Palette.faint, 11.sp, Modifier.width(70.dp))
            }
            LazyColumn(Modifier.fillMaxSize()) {
                items(list, key = { it.name }) { p ->
                    Row(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp))
                            .background(if (confirm == p) Palette.red.copy(alpha = 0.2f) else Palette.card)
                            .clickable(enabled = caps.kill) { confirm = if (confirm == p) null else p }
                            .padding(horizontal = 4.dp, vertical = 5.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(p.name + if (p.count > 1) "  ×${p.count}" else "", color = Palette.text, fontSize = 13.sp,
                             maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                        if (confirm == p) {
                            Text("End", color = Palette.red, fontWeight = FontWeight.Bold, fontSize = 13.sp,
                                 modifier = Modifier.clip(RoundedCornerShape(6.dp)).clickable { state.kill(p); confirm = null }
                                     .padding(horizontal = 10.dp, vertical = 2.dp))
                        } else {
                            Text("${Fmt.fixed(p.cpu, 1)}%", color = Palette.forLoad(p.cpu / 2), fontSize = 13.sp, modifier = Modifier.width(56.dp))
                            Text(Fmt.bytes(p.mem), color = Palette.dim, fontSize = 13.sp, modifier = Modifier.width(70.dp))
                        }
                    }
                }
            }
        }
    }
}
