package com.vishnu.dockassist.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.net.ConnState
import com.vishnu.dockassist.net.checkCode
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.protocol.GotoMsg
import com.vishnu.dockassist.protocol.Layout
import com.vishnu.dockassist.protocol.NotifyMsg
import com.vishnu.dockassist.protocol.Page
import com.vishnu.dockassist.protocol.Topics
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.ui.edit.Editor
import com.vishnu.dockassist.ui.edit.Grid
import com.vishnu.dockassist.ui.widgets.NightClock
import com.vishnu.dockassist.ui.widgets.Widget
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.datetime.TimeZone
import kotlinx.datetime.toLocalDateTime
import kotlin.time.Clock

private fun now() = Clock.System.now().toEpochMilliseconds()

/** Panel settings with their defaults. */
class PanelSettings(val m: Map<String, String>) {
    val home get() = m["home"].orEmpty()
    val idleSeconds get() = m["idle"]?.toIntOrNull() ?: 300
    val night get() = m["night"] == "1"
    val nightFrom get() = m["nightFrom"] ?: "23:00"
    val nightTo get() = m["nightTo"] ?: "07:00"
    val shift get() = m["shift"] == "1"
    val dimSeconds get() = m["dim"]?.toIntOrNull() ?: 0
    val pageBar get() = m["pagebar"] == "1"
    val dots get() = m["dots"] != "0"
    val volumeKeys get() = m["volkeys"] != "0"
    val theme get() = m["theme"]
}

fun inTimeRange(range: Pair<String, String>, minutesNow: Int): Boolean {
    fun mins(s: String) = s.split(":").let { (it.getOrNull(0)?.toIntOrNull() ?: 0) * 60 + (it.getOrNull(1)?.toIntOrNull() ?: 0) }
    val a = mins(range.first)
    val b = mins(range.second)
    return if (a <= b) minutesNow in a until b else minutesNow >= a || minutesNow < b
}

@Composable
fun PanelScreen(state: AppState) {
    val layout by state.layout.collectAsState()
    val conn by state.conn.collectAsState()
    val pairing by state.pairing.collectAsState()

    DisposableEffect(Unit) {
        state.platform.screen.keepAwake(true)
        onDispose { state.platform.screen.keepAwake(false) }
    }

    val l = layout
    val pages = l?.pages.orEmpty().filter { it.opts?.get("hidden") != "1" }.ifEmpty { l?.pages.orEmpty() }
    if (l == null || pages.isEmpty()) {
        Column(Modifier.fillMaxSize().safeDrawingPadding().padding(24.dp),
               horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            CircularProgressIndicator()
            Spacer(Modifier.height(16.dp))
            Text(t("Connecting to %s…", pairing?.name ?: t("your Mac")), color = Palette.text, fontSize = 18.sp)
            Spacer(Modifier.height(6.dp))
            Text(connText(conn), color = Palette.dim, textAlign = TextAlign.Center)
            Spacer(Modifier.height(20.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(onClick = { state.retry() }) { Text(t("Retry now")) }
                TextButton(onClick = { state.forget() }) { Text(t("Pair again"), color = Palette.dim) }
            }
        }
        return
    }

    val settings = PanelSettings(l.settings.orEmpty())
    var editing by remember { mutableStateOf(false) }
    if (editing) {
        Editor(state, l) { editing = false }
        return
    }

    val pager = rememberPagerState { pages.size }
    var controls by remember { mutableStateOf(false) }
    var showSettings by remember { mutableStateOf(false) }
    var overview by remember { mutableStateOf(false) }
    var lastTouch by remember { mutableLongStateOf(now()) }
    var nightForced by remember { mutableStateOf(false) }
    var nightWokenUntil by remember { mutableLongStateOf(0L) }
    var holdBackTo by remember { mutableStateOf<Int?>(null) }
    var pendingGoto by remember { mutableStateOf<Pair<GotoMsg, Int>?>(null) }
    var countdown by remember { mutableStateOf(0) }
    var banner by remember { mutableStateOf<NotifyMsg?>(null) }
    var tick by remember { mutableLongStateOf(now()) }
    val scope = rememberCoroutineScope()
    val homeIndex = pages.indexOfFirst { it.id == settings.home }.coerceAtLeast(0)

    LaunchedEffect(Unit) { while (true) { delay(1000); tick = now() } }

    // Subscribe to what the visible page needs.
    LaunchedEffect(pager.currentPage, layout) {
        val page = pages.getOrNull(pager.currentPage) ?: return@LaunchedEffect
        state.setTopics((page.land + page.port).flatMap { it.flattened }.flatMap { Topics.forCell(it) }.toSet())
    }
    LaunchedEffect(controls) { if (controls) { delay(6000); controls = false } }

    // Volume keys flip pages (Android).
    LaunchedEffect(pages.size) {
        state.pageSteps.collect { step ->
            if (settings.volumeKeys) {
                lastTouch = now()
                pager.animateScrollToPage((pager.currentPage + step).mod(pages.size))
            }
        }
    }

    // Notifications: banner (and wake the night screen if asked).
    LaunchedEffect(Unit) {
        state.notifications.collect { n ->
            banner = n
            if (n.wake) nightWokenUntil = now() + 30_000
            launch { delay((n.seconds ?: 6) * 1000L); if (banner == n) banner = null }
        }
    }

    // Page switches from rules / webhooks: count down, wait while the panel is in use, Stay or Go now.
    val goto by state.gotoRequest.collectAsState()
    LaunchedEffect(goto) {
        val g = goto ?: return@LaunchedEffect
        state.gotoRequest.value = null
        when (g.page) {
            "@night" -> { nightForced = true; return@LaunchedEffect }
            "@wake" -> { nightForced = false; return@LaunchedEffect }
            "@back" -> {
                holdBackTo?.let { back -> if (pager.currentPage != back) pager.animateScrollToPage(back.coerceIn(0, pages.lastIndex)) }
                holdBackTo = null
                return@LaunchedEffect
            }
        }
        val target = when (g.page) {
            "next" -> (pager.currentPage + 1).mod(pages.size)
            "prev" -> (pager.currentPage - 1).mod(pages.size)
            else -> pages.indexOfFirst { it.id == g.page || it.name.equals(g.page, true) }
                .takeIf { it >= 0 } ?: g.page.toIntOrNull()?.minus(1)?.takeIf { it in pages.indices } ?: return@LaunchedEffect
        }
        if (target == pager.currentPage) return@LaunchedEffect
        // Don't pull the page away while someone is using the panel.
        while (now() - lastTouch < 8_000) delay(500)
        pendingGoto = g to target
        countdown = g.countdown
        while (countdown > 0 && pendingGoto != null) { delay(1000); countdown-- }
        val p = pendingGoto ?: return@LaunchedEffect
        pendingGoto = null
        if (p.first.hold != null) holdBackTo = pager.currentPage
        pager.animateScrollToPage(p.second)
    }

    // Back to the home page when idle (a page can stay longer, or for good).
    LaunchedEffect(tick) {
        val page = pages.getOrNull(pager.currentPage) ?: return@LaunchedEffect
        val stay = page.opts?.get("stay")?.toIntOrNull() ?: settings.idleSeconds
        if (stay > 0 && holdBackTo == null && pager.currentPage != homeIndex && now() - lastTouch > stay * 1000L) {
            pager.animateScrollToPage(homeIndex)
        }
    }

    val local = Clock.System.now().toLocalDateTime(TimeZone.currentSystemDefault())
    val scheduledNight = settings.night && inTimeRange(settings.nightFrom to settings.nightTo, local.hour * 60 + local.minute)
    val night = (nightForced || scheduledNight) && tick > nightWokenUntil
    val dimmed = !night && settings.dimSeconds > 0 && tick - lastTouch > settings.dimSeconds * 1000L
    val shift = if (settings.shift) ((tick / 120_000) % 5).toInt() - 2 else 0

    val online = conn is ConnState.Online
    val globalLook = Looks.resolve(l.style)
    Box(
        Modifier.fillMaxSize().background(globalLook.pageBg ?: Palette.bg)
            .pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) { awaitPointerEvent(PointerEventPass.Initial); lastTouch = now() }
                }
            }
            .pointerInput(Unit) {
                detectTapGestures(onTap = { controls = !controls }, onLongPress = { overview = true })
            },
    ) {
        HorizontalPager(pager, Modifier.fillMaxSize().safeDrawingPadding().offset(shift.dp, shift.dp)
            .alpha(if (online) 1f else 0.45f)) { i ->
            PageGrid(l, pages[i], state)
        }

        if (!online) {
            Box(Modifier.fillMaxSize().safeDrawingPadding().padding(12.dp), contentAlignment = Alignment.TopCenter) {
                Pill {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(Palette.amber))
                    Text(connText(conn), color = Palette.text, fontSize = 13.sp)
                    Text(t("Retry"), color = Palette.blue, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                         modifier = Modifier.clickable { state.retry() })
                }
            }
        }

        pendingGoto?.let { (g, target) ->
            Box(Modifier.fillMaxSize().safeDrawingPadding().padding(12.dp), contentAlignment = Alignment.TopCenter) {
                Pill {
                    Text((g.reason?.let { "$it — " } ?: "") + t("switching to %s in %d…", pages[target].name, countdown),
                         color = Palette.text, fontSize = 14.sp)
                    Text(t("Stay"), color = Palette.dim, fontWeight = FontWeight.SemiBold, modifier = Modifier.clickable { pendingGoto = null })
                    Text(t("Go now"), color = Palette.blue, fontWeight = FontWeight.SemiBold, modifier = Modifier.clickable { countdown = 0 })
                }
            }
        }

        banner?.let { n ->
            Box(Modifier.fillMaxSize().safeDrawingPadding().padding(12.dp), contentAlignment = Alignment.TopCenter) {
                Column(
                    Modifier.widthIn(max = 520.dp).clip(RoundedCornerShape(18.dp)).background(Palette.cardHi)
                        .clickable { banner = null }.padding(horizontal = 18.dp, vertical = 12.dp),
                ) {
                    val c = when (n.level) { "error" -> Palette.red; "warn" -> Palette.amber; "ok" -> Palette.green; else -> Palette.blue }
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box(Modifier.size(8.dp).clip(CircleShape).background(c))
                        Text(n.title, color = Palette.text, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                    }
                    n.text?.let { Text(it, color = Palette.dim, fontSize = 13.sp, maxLines = 3) }
                }
            }
        }

        AnimatedVisibility(controls || settings.pageBar, Modifier.align(Alignment.BottomCenter), enter = fadeIn(), exit = fadeOut()) {
            Row(
                Modifier.safeDrawingPadding().padding(10.dp).clip(RoundedCornerShape(22.dp)).background(Palette.cardHi)
                    .padding(horizontal = 16.dp, vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                pages.forEachIndexed { i, p ->
                    val sel = i == pager.currentPage
                    Text(p.name, color = if (sel) Palette.text else Palette.dim, fontSize = 13.sp, maxLines = 1,
                         fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal,
                         modifier = Modifier.clickable { scope.launch { pager.animateScrollToPage(i) } })
                }
                if (controls) {
                    Box(Modifier.width(1.dp).height(16.dp).background(Palette.line))
                    GlyphButton("edit", Palette.text, 18.dp) { editing = true; controls = false }
                    GlyphButton("settings", Palette.text, 18.dp) { showSettings = true }
                }
            }
        }

        if (!controls && !settings.pageBar && settings.dots && pages.size > 1) {
            Row(Modifier.align(Alignment.BottomCenter).safeDrawingPadding().padding(bottom = 4.dp)
                    .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { overview = true },
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                pages.indices.forEach { i ->
                    Box(Modifier.size(5.dp).clip(CircleShape)
                        .background(if (i == pager.currentPage) Palette.dim else Palette.line))
                }
            }
        }

        if (overview) {
            PageOverview(state, pages, pager.currentPage, onPick = { i -> overview = false; scope.launch { pager.scrollToPage(i) } },
                         onEdit = { overview = false; editing = true }, onClose = { overview = false })
        }

        if (showSettings) SettingsOverlay(state, conn) { showSettings = false }

        if (dimmed) {
            // The touch that brightens the panel again presses nothing.
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.75f))
                .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { lastTouch = now() })
        }
        if (night) {
            Box(Modifier.fillMaxSize().background(Color.Black)
                .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {
                    nightWokenUntil = now() + 30_000
                }) {
                NightClock(tick)
            }
        }
    }
}

@Composable
private fun Pill(content: @Composable () -> Unit) {
    Row(
        Modifier.clip(RoundedCornerShape(20.dp)).background(Palette.cardHi).padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) { content() }
}

fun connText(c: ConnState): String = when (c) {
    is ConnState.Online -> t("Connected")
    is ConnState.Connecting -> t("Looking for the Mac…")
    is ConnState.Offline -> {
        val s = ((c.retryAt - Clock.System.now().toEpochMilliseconds()) / 1000).coerceAtLeast(0)
        "${c.reason} " + if (s > 0) t("Retrying in %ds.", s.toInt()) else t("Retrying.")
    }
    is ConnState.Rejected -> c.message
}

/** Lays [cells] out on the page grid with the page's appearance. */
@Composable
fun GridBox(
    cells: List<Cell>, cols: Int, rows: Int, gap: Dp, modifier: Modifier = Modifier,
    content: @Composable (Cell, Dp, Dp) -> Unit,
) {
    BoxWithConstraints(modifier) {
        val cw = (maxWidth - gap * (cols - 1)) / cols
        val ch = (maxHeight - gap * (rows - 1)) / rows
        for (c in cells) {
            Box(Modifier.offset(x = (cw + gap) * c.x, y = (ch + gap) * c.y).size(span(cw, gap, c.w), span(ch, gap, c.h))) {
                content(c, cw + gap, ch + gap)
            }
        }
    }
}

fun span(unit: Dp, gap: Dp, n: Int): Dp = unit * n + gap * (n - 1)

@Composable
fun PageGrid(layout: Layout, page: Page, state: AppState) {
    val pageLook = Looks.resolve(layout.style, page.style)
    Box(Modifier.fillMaxSize().then(if (page.style?.get("bg") != null) Modifier.background(pageLook.pageBg ?: Palette.bg) else Modifier)
        .padding(pageLook.pagePad)) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val land = maxWidth > maxHeight
            val cells = if (land) page.land else page.port
            GridBox(cells, if (land) Grid.LAND_COLS else Grid.PORT_COLS, if (land) Grid.LAND_ROWS else Grid.PORT_ROWS,
                    pageLook.gap, Modifier.fillMaxSize()) { c, _, _ ->
                StyledCell(layout, page, c) { Widget(c, state) }
            }
        }
    }
}

/** Applies the layered appearance (global → page → widget) and the font scale to one widget. */
@Composable
fun StyledCell(layout: Layout, page: Page?, cell: Cell, content: @Composable () -> Unit) {
    val look = Looks.resolve(layout.style, page?.style, cell.style)
    val d = LocalDensity.current
    CompositionLocalProvider(LocalLook provides look, LocalDensity provides Density(d.density, d.fontScale * look.fontScale)) {
        content()
    }
}

@Composable
private fun PageOverview(state: AppState, pages: List<Page>, current: Int, onPick: (Int) -> Unit, onEdit: () -> Unit,
                         onClose: () -> Unit) {
    Box(Modifier.fillMaxSize().background(Palette.bg.copy(alpha = 0.94f))
        .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { onClose() }) {
        Column(Modifier.fillMaxSize().safeDrawingPadding().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(t("Pages"), color = Palette.text, fontSize = 22.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                TextButton(onClick = { state.actLater("rules", "pause", mapOf("minutes" to "60"), quiet = false) }) {
                    Text(t("Pause rules for an hour"), color = Palette.dim)
                }
                TextButton(onClick = onEdit) { Text(t("Edit layout"), color = Palette.blue) }
            }
            LazyVerticalGrid(GridCells.Adaptive(150.dp), horizontalArrangement = Arrangement.spacedBy(10.dp),
                             verticalArrangement = Arrangement.spacedBy(10.dp)) {
                itemsIndexed(pages) { i, p ->
                    Column(
                        Modifier.clip(RoundedCornerShape(16.dp)).background(if (i == current) Palette.cardHi else Palette.card)
                            .clickable { onPick(i) }.padding(14.dp).height(64.dp),
                        verticalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(p.name, color = Palette.text, fontWeight = FontWeight.Medium, maxLines = 1)
                        Text(t("%d widgets", p.land.size), color = Palette.faint, fontSize = 12.sp)
                    }
                }
            }
        }
    }
}

@Composable
private fun SettingsOverlay(state: AppState, conn: ConnState, onClose: () -> Unit) {
    val pairing by state.pairing.collectAsState()
    val macs by state.macs.collectAsState()
    val mac by state.mac.collectAsState()
    var confirm by remember { mutableStateOf(false) }
    Box(
        Modifier.fillMaxSize().background(Palette.bg.copy(alpha = 0.85f))
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { onClose() },
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier.safeDrawingPadding().padding(24.dp).widthIn(max = 460.dp).fillMaxWidth()
                .clip(RoundedCornerShape(22.dp)).background(Palette.card)
                .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {}
                .padding(22.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(mac?.name ?: pairing?.name ?: "Mac", fontSize = 22.sp, fontWeight = FontWeight.SemiBold, color = Palette.text)
            Text(mac?.model ?: pairing?.model.orEmpty(), color = Palette.dim)
            Row { Text(t("Status") + "  ", color = Palette.dim); Text(connText(conn), color = Palette.text) }
            (conn as? ConnState.Online)?.let { Row { Text(t("Address") + "  ", color = Palette.dim); Text(it.host, color = Palette.text) } }
            pairing?.let {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(t("Check code") + "  ", color = Palette.dim)
                    Text(checkCode(it.fingerprint), color = Palette.text, fontFamily = FontFamily.Monospace)
                }
            }
            if (macs.size > 1) {
                Text(t("Other Macs"), color = Palette.dim)
                macs.filter { it.macId != pairing?.macId }.forEach { m ->
                    Text(m.name, color = Palette.blue, modifier = Modifier.clickable { state.switchTo(m.macId); onClose() })
                }
            }
            Text(t("Pair another Mac"), color = Palette.blue, modifier = Modifier.clickable { state.addingMac.value = true; onClose() })
            Text(t("This phone") + "  ${state.platform.deviceName} · DockAssist ${state.platform.appVersion}",
                 color = Palette.faint, fontSize = 12.sp)
            Spacer(Modifier.height(6.dp))
            if (!confirm) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedButton(onClick = onClose) { Text(t("Close")) }
                    TextButton(onClick = { confirm = true }) { Text(t("Forget this Mac"), color = Palette.red) }
                }
            } else {
                Text(t("Forget %s? You will need to scan a new QR code to pair again.", pairing?.name.orEmpty()), color = Palette.text)
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedButton(onClick = { confirm = false }) { Text(t("Cancel")) }
                    Button(onClick = { state.forget(); onClose() },
                           colors = ButtonDefaults.buttonColors(containerColor = Palette.red)) { Text(t("Forget")) }
                }
            }
        }
    }
}
