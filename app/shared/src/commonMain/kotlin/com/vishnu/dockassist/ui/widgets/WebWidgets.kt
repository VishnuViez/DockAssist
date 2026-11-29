package com.vishnu.dockassist.ui.widgets

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.WebBox
import com.vishnu.dockassist.decodeImage
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.net.PublicHttp
import com.vishnu.dockassist.net.rememberFetched
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.protocol.GotoMsg
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.state.arr
import com.vishnu.dockassist.state.bool
import com.vishnu.dockassist.state.error
import com.vishnu.dockassist.state.get
import com.vishnu.dockassist.state.list
import com.vishnu.dockassist.state.long
import com.vishnu.dockassist.state.map
import com.vishnu.dockassist.state.num
import com.vishnu.dockassist.state.str
import com.vishnu.dockassist.ui.Card
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.LocalLook
import com.vishnu.dockassist.ui.Palette
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.io.encoding.Base64
import kotlin.io.encoding.ExperimentalEncodingApi
import kotlin.time.Clock

internal fun levelColor(level: String?, value: String? = null): Color = when (level?.lowercase() ?: value?.lowercase()) {
    "ok", "passed", "success", "on", "open", "green", "online" -> Palette.green
    "warn", "warning", "running", "pending", "amber" -> Palette.amber
    "error", "failed", "failure", "off", "red", "offline" -> Palette.red
    else -> Palette.text
}

@Composable
fun CustomHtml(cell: Cell, state: AppState) {
    val stats by state.stats.collectAsState()
    val media by state.nowPlaying.collectAsState()
    val data by state.data.collectAsState()
    val payload = JsonObject(buildMap {
        stats?.let { put("cpu", JsonPrimitive(it.cpu)); put("mem", JsonPrimitive(it.memUsed.toDouble() / it.memTotal * 100)) }
        media?.let { put("track", JsonPrimitive(it.title)); put("artist", JsonPrimitive(it.artist ?: "")); put("playing", JsonPrimitive(it.playing)) }
        data["push"]?.let { put("push", it) }
        data["quotas"]?.let { put("quotas", it) }
    }).toString()
    val url = cell.opt("url").takeIf { it.startsWith("http") }
    val html = cell.opt("html").takeIf { it.isNotBlank() }
    if (url == null && html == null) { Card { Unavailable(t("Set a web address or HTML in this widget's options")) }; return }
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(LocalLook.current.radius)).background(Palette.card)) {
        WebBox(url, html, Modifier.fillMaxSize(), payload) { msg -> handleBridge(state, msg) }
    }
}

/** Messages from a Custom HTML widget: {"op":"run","id":"key"[,"value":n]} or {"op":"goto","page":"id"}. */
private fun handleBridge(state: AppState, msg: String) {
    val o = runCatching { Json.parseToJsonElement(msg).jsonObject }.getOrNull() ?: return
    when (o["op"]?.jsonPrimitive?.content) {
        "run" -> o["id"]?.jsonPrimitive?.content?.let { state.runKey(it, o["value"]?.jsonPrimitive?.content?.toDoubleOrNull()) }
        "goto" -> o["page"]?.jsonPrimitive?.content?.let { state.gotoRequest.value = GotoMsg(it, 0) }
    }
}

@Composable
fun HaDashboard(cell: Cell, state: AppState) {
    val data by state.data.collectAsState()
    val base = data["ha"].str("url")
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(LocalLook.current.radius)).background(Palette.card)) {
        if (base == null) Card { Unavailable(data["ha"].error ?: t("Connect Home Assistant on the Mac")) }
        else WebBox(base + cell.opt("path", "/lovelace/0"), null, Modifier.fillMaxSize(), "{}") {}
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun HomeAssistant(cell: Cell, state: AppState) {
    val data by state.data.collectAsState()
    val ha = data["ha"]
    val want = cell.opt("entities").split(',', '\n').map { it.trim() }.filter { it.isNotEmpty() }
    val ents = ha.arr("entities").filter { want.isEmpty() || it.str("id") in want }
    Card {
        Column(Modifier.fillMaxSize()) {
            Title("Home Assistant")
            when {
                ha.error != null -> Unavailable(ha.error!!)
                ents.isEmpty() -> Unavailable(ha.str("hint") ?: t("No entities"))
                else -> FlowRow(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp),
                                verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    ents.forEach { e ->
                        val id = e.str("id").orEmpty()
                        val st = e.str("state").orEmpty()
                        val domain = id.substringBefore('.')
                        val on = st in setOf("on", "open", "playing", "home", "unlocked")
                        val switchable = domain in setOf("light", "switch", "fan", "input_boolean", "scene", "script", "button",
                                                         "input_button", "cover", "lock", "media_player", "automation")
                        Column(Modifier.width(120.dp).clip(RoundedCornerShape(12.dp))
                            .background(if (on) Palette.amber.copy(alpha = 0.25f) else Palette.cardHi)
                            .clickable(enabled = switchable) {
                                state.platform.device.haptic("tick")
                                state.actLater("ha", "toggle", mapOf("id" to id, "state" to st))
                            }.padding(10.dp)) {
                            Text(e.str("name") ?: id, color = Palette.text, fontSize = 13.sp, maxLines = 2)
                            Label(st + (e.str("unit")?.let { " $it" } ?: ""), if (on) Palette.amber else Palette.dim)
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun PushedValue(cell: Cell, state: AppState) {
    val data by state.data.collectAsState()
    val key = cell.opt("key")
    val v = data["push"]["values"][key]
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween) {
            Label(cell.opt("label", v.str("title") ?: key.ifEmpty { t("Pushed value") }), Palette.dim)
            if (key.isEmpty()) { Unavailable(t("Set the key in this widget's options")); return@Column }
            if (v == null) { Unavailable(t("Waiting for “%s”", key)); return@Column }
            val value = v.str("value").orEmpty()
            val color = v.str("color")?.let { Palette.parse(it, Palette.text) } ?: levelColor(v.str("level"), value)
            var progress = v.num("progress")?.toFloat()
            if (progress != null && progress > 1f) progress /= 100f
            when (cell.opt("style", "value")) {
                "gauge" -> Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    Ring(progress ?: (value.toFloatOrNull()?.div(100f) ?: 0f), color, Modifier.size(80.dp))
                    Text(value + (v.str("unit") ?: ""), color = Palette.text, fontSize = 18.sp)
                }
                "list" -> LazyColumn(Modifier.weight(1f)) {
                    items(v.arr("items")) { it0 ->
                        val label = it0.str() ?: it0.str("label").orEmpty()
                        Row {
                            Text(label, color = Palette.text, fontSize = 14.sp, modifier = Modifier.weight(1f))
                            it0.str("value")?.let { Label(it, levelColor(it0.str("level"), it)) }
                        }
                    }
                }
                else -> {
                    Row(verticalAlignment = Alignment.Bottom) {
                        v.str("icon")?.let { Text("$it ", fontSize = 26.sp) }
                        Text(value, color = color, fontSize = 30.sp, fontWeight = FontWeight.Light, maxLines = 1)
                        v.str("unit")?.let { Label(" $it", Palette.dim, 14.sp) }
                    }
                    progress?.let { Bar(it, color, Modifier.fillMaxWidth(), 5.dp) }
                }
            }
            Label(v.str("sub") ?: v.long("ts")?.let { t("%s ago", Fmt.ago(it, Clock.System.now().toEpochMilliseconds())) }.orEmpty(),
                  Palette.faint, 11.sp)
        }
    }
}

@Composable
fun Inbox(state: AppState) {
    val data by state.data.collectAsState()
    val items = data["inbox"].list()
    val now = ticker(30_000)
    Card {
        Column(Modifier.fillMaxSize()) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { Title(t("Notifications")) }
                if (items.isNotEmpty()) Label(t("Clear"), Palette.blue, modifier = Modifier.clickable { state.actLater("push", "clearInbox") })
            }
            if (items.isEmpty()) Unavailable(t("Nothing new. Webhooks and rules post here."))
            LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                items(items) { n ->
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()
                        .clickable { state.actLater("push", "dismiss", mapOf("id" to n.str("id").orEmpty())) }) {
                        Box(Modifier.size(8.dp).clip(CircleShape).background(levelColor(n.str("level"))))
                        Spacer(Modifier.width(8.dp))
                        Column(Modifier.weight(1f)) {
                            Text(n.str("title").orEmpty(), color = Palette.text, fontSize = 14.sp, maxLines = 1)
                            n.str("text")?.let { Label(it, Palette.dim, 12.sp) }
                        }
                        n.long("ts")?.let { Label(Fmt.ago(it, now), Palette.faint, 11.sp) }
                    }
                }
            }
        }
    }
}

@Composable
fun Feeds(cell: Cell, state: AppState) {
    val data by state.data.collectAsState()
    val f = data["feeds"]
    val cat = cell.opt("category")
    val only = cell.opt("feed")
    val items = f.arr("items").filter { (cat.isEmpty() || it.str("category") == cat) && (only.isEmpty() || it.str("feed") == only) }
    val now = ticker(60_000)
    Card {
        Column(Modifier.fillMaxSize()) {
            Title(t("News"), cat.ifEmpty { null })
            when {
                f.error != null -> Unavailable(f.error!!)
                items.isEmpty() -> Unavailable(t("Loading headlines…"))
                else -> LazyColumn(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(items.take(60)) { it0 ->
                        Column(Modifier.fillMaxWidth().clickable {
                            val url = it0.str("url") ?: return@clickable
                            if (f.bool("openOnMac")) state.actLater("feeds", "open", mapOf("url" to url), quiet = false)
                            else state.platform.device.openUrl(url)
                        }) {
                            Text(it0.str("title").orEmpty(), color = Palette.text, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Label(it0.str("feed").orEmpty() + (it0.long("ts")?.let { " · " + Fmt.ago(it, now) } ?: ""), Palette.faint, 11.sp)
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun HackerNews(cell: Cell, state: AppState) {
    val n = cell.int("count", 10)
    val stories = rememberFetched("hn:$n", 10 * 60_000L) {
        val ids = PublicHttp.json("https://hacker-news.firebaseio.com/v0/topstories.json").list().take(n).mapNotNull { it.long() }
        if (ids.isEmpty()) null else coroutineScope {
            ids.map { id -> async { PublicHttp.json("https://hacker-news.firebaseio.com/v0/item/$id.json") } }.awaitAll().filterNotNull()
        }
    }
    Card {
        Column(Modifier.fillMaxSize()) {
            Title("Hacker News")
            if (stories == null) { Unavailable(t("Loading…")); return@Column }
            LazyColumn(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(stories) { s ->
                    Column(Modifier.fillMaxWidth().clickable {
                        state.platform.device.openUrl(s.str("url") ?: "https://news.ycombinator.com/item?id=${s.long("id")}")
                    }) {
                        Text(s.str("title").orEmpty(), color = Palette.text, fontSize = 14.sp, maxLines = 2)
                        Label("▲ ${s.long("score") ?: 0} · ${s.long("descendants") ?: 0} " + t("comments"), Palette.faint, 11.sp)
                    }
                }
            }
        }
    }
}

@Composable
private fun PriceList(title: String, rows: List<Triple<String, String, Double?>>?, loading: String) {
    Card {
        Column(Modifier.fillMaxSize()) {
            Title(title)
            if (rows == null) { Unavailable(loading); return@Column }
            Column(Modifier.fillMaxSize().padding(top = 4.dp), verticalArrangement = Arrangement.SpaceEvenly) {
                rows.forEach { (name, value, change) ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(name, color = Palette.text, fontSize = 15.sp, modifier = Modifier.weight(1f), maxLines = 1)
                        Text(value, color = Palette.text, fontSize = 15.sp)
                        change?.let { Label(" ${if (it >= 0) "▲" else "▼"}${Fmt.fixed(kotlin.math.abs(it), 1)}%", if (it >= 0) Palette.green else Palette.red) }
                    }
                }
            }
        }
    }
}

@Composable
fun Exchange(cell: Cell, state: AppState) {
    val base = cell.opt("base", "EUR").uppercase()
    val syms = cell.opt("symbols", "USD, GBP, JPY, CHF").split(',').map { it.trim().uppercase() }.filter { it.isNotEmpty() }
    val rates = rememberFetched("fx:$base:$syms", 60 * 60_000L) {
        PublicHttp.json("https://api.frankfurter.dev/v1/latest?base=$base&symbols=${syms.joinToString(",")}")?.get("rates")
    }
    PriceList(t("1 %s =", base), rates?.let { r -> syms.map { Triple(it, r.num(it)?.let { v -> Fmt.fixed(v, if (v < 10) 4 else 2) } ?: "–", null) } },
              t("Loading rates…"))
}

@Composable
fun Crypto(cell: Cell, state: AppState) {
    val coins = cell.opt("coins", "bitcoin, ethereum, solana").split(',').map { it.trim().lowercase() }.filter { it.isNotEmpty() }
    val cur = cell.opt("currency", "usd").lowercase()
    val p = rememberFetched("cg:$coins:$cur", 5 * 60_000L) {
        PublicHttp.json("https://api.coingecko.com/api/v3/simple/price?ids=${coins.joinToString(",")}&vs_currencies=$cur&include_24hr_change=true")
    }
    PriceList(t("Crypto"), p?.let { j -> coins.map { c ->
        Triple(c.replaceFirstChar { it.uppercase() }, j[c].num(cur)?.let { v -> Fmt.fixed(v, if (v < 10) 3 else 0) + " " + cur.uppercase() } ?: "–",
               j[c].num("${cur}_24h_change"))
    } }, t("Loading prices…"))
}

@Composable
fun Stocks(cell: Cell, state: AppState) {
    val syms = cell.opt("symbols", "AAPL, MSFT, NVDA").split(',').map { it.trim().uppercase() }.filter { it.isNotEmpty() }
    // Yahoo's public chart endpoint (no key): price now against the previous close.
    val rows = rememberFetched("quotes:$syms", 10 * 60_000L) {
        coroutineScope {
            syms.map { sym ->
                async {
                    val m = PublicHttp.json("https://query1.finance.yahoo.com/v8/finance/chart/${urlEncode(sym)}?interval=1d&range=5d")
                        ?.get("chart")?.get("result")?.get(0)?.get("meta")
                    val price = m.num("regularMarketPrice")
                    val prev = m.num("chartPreviousClose") ?: m.num("previousClose")
                    Triple(sym, price?.let { Fmt.fixed(it, 2) + (m.str("currency")?.let { c -> " $c" } ?: "") } ?: "–",
                           if (price != null && prev != null && prev > 0) (price - prev) / prev * 100 else null)
                }
            }.awaitAll().takeIf { list -> list.any { it.second != "–" } }
        }
    }
    PriceList(t("Stocks"), rows, t("Loading quotes…"))
}

@Composable
fun ImageWidget(cell: Cell, state: AppState) {
    val url = cell.opt("url")
    val every = cell.int("every", 60)
    var img by remember(url) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(url, every) {
        if (!url.startsWith("http")) return@LaunchedEffect
        while (true) {
            val sep = if ('?' in url) '&' else '?'
            PublicHttp.bytes(if (every > 0) "$url${sep}_=${Clock.System.now().epochSeconds}" else url)?.let { b -> decodeImage(b)?.let { img = it } }
            if (every <= 0) break
            delay(every * 1000L)
        }
    }
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(LocalLook.current.radius)).background(Palette.card), contentAlignment = Alignment.Center) {
        img?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
            ?: Unavailable(if (url.isEmpty()) t("Set an image address in this widget's options") else t("Loading…"))
    }
}

@OptIn(ExperimentalEncodingApi::class)
@Composable
fun CameraWidget(cell: Cell, state: AppState) {
    val data by state.data.collectAsState()
    val v = data["camera:" + cell.opt("camera")]
    val frame = remember(v.str("ts")) { v.str("data")?.let { runCatching { decodeImage(Base64.decode(it)) }.getOrNull() } }
    var last by remember { mutableStateOf<ImageBitmap?>(null) }
    if (frame != null) last = frame
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(LocalLook.current.radius)).background(Palette.card), contentAlignment = Alignment.Center) {
        last?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
        when {
            cell.opt("camera").isEmpty() -> Unavailable(t("Pick a camera in this widget's options"))
            last == null -> Unavailable(v.error ?: t("Connecting to the camera…"))
        }
        Label(cell.opt("camera"), Palette.text, 11.sp, Modifier.align(Alignment.BottomStart).padding(8.dp))
    }
}

@Composable
fun MqttStatus(state: AppState) {
    val v by state.data.collectAsState()
    val m = v["mqtt"]
    Card {
        Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(10.dp).clip(CircleShape).background(if (m.bool("connected")) Palette.green else Palette.faint))
            Spacer(Modifier.width(8.dp))
            Column {
                Text("MQTT", color = Palette.text, fontSize = 14.sp)
                Label(when {
                    !m.bool("enabled") -> t("Off on the Mac")
                    m.bool("connected") -> m.str("broker").orEmpty()
                    else -> m.str("error") ?: t("Connecting…")
                }, Palette.dim, 11.sp)
            }
        }
    }
}

@Composable
fun UsbStatus(state: AppState) {
    val v by state.data.collectAsState()
    val u = v["usb"]
    Card {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center) {
            Title("USB")
            Label(t("Android: %s", u.arr("android").joinToString { it.str().orEmpty() }.ifEmpty { "–" }), Palette.dim)
            Label(t("iPhone: %s", u.arr("ios").joinToString { it.str().orEmpty() }.ifEmpty { "–" }), Palette.dim)
        }
    }
}
