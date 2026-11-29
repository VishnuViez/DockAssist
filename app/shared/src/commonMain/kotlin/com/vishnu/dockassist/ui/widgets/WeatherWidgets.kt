package com.vishnu.dockassist.ui.widgets

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.Canvas
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.net.FetchCache
import com.vishnu.dockassist.net.PublicHttp
import com.vishnu.dockassist.net.rememberFetched
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.state.arr
import com.vishnu.dockassist.state.get
import com.vishnu.dockassist.state.list
import com.vishnu.dockassist.state.num
import com.vishnu.dockassist.state.str
import com.vishnu.dockassist.ui.Card
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.Palette
import com.vishnu.dockassist.ui.GlyphLabel
import com.vishnu.dockassist.ui.Glyph
import kotlinx.serialization.json.JsonElement
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.time.Clock

/** Open-Meteo weather for a city name (geocoded once), shared by every weather widget. */
object Weather {
    data class Place(val name: String, val lat: Double, val lon: Double)

    private var lastSummary: String? = null
    fun cached(): String? = lastSummary

    fun cityFor(cell: Cell?, state: AppState): String =
        cell?.opt("city")?.takeIf { it.isNotBlank() } ?: state.layout.value?.settings?.get("city")?.takeIf { it.isNotBlank() }
            ?: state.platform.device.timeZone.substringAfterLast('/').replace('_', ' ')

    fun unitsFor(cell: Cell?, state: AppState): String =
        cell?.opt("units")?.takeIf { it.isNotBlank() } ?: state.layout.value?.settings?.get("units") ?: "c"

    suspend fun place(city: String): Place? = FetchCache.get("geo:$city", 30L * 86_400_000) {
        val q = city.trim().replace(" ", "+")
        val r = PublicHttp.json("https://geocoding-api.open-meteo.com/v1/search?name=$q&count=1&format=json")?.get("results")?.get(0)
        r?.let { Place(it.str("name") ?: city, it.num("latitude") ?: return@let null, it.num("longitude") ?: return@let null) }
    }

    suspend fun forecast(city: String, units: String): JsonElement? {
        val p = place(city) ?: return null
        val u = if (units == "f") "&temperature_unit=fahrenheit&wind_speed_unit=mph" else ""
        val url = "https://api.open-meteo.com/v1/forecast?latitude=${p.lat}&longitude=${p.lon}" +
            "&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,is_day" +
            "&hourly=temperature_2m,weather_code,precipitation_probability" +
            "&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,uv_index_max,daylight_duration,precipitation_probability_max" +
            "&timezone=auto&forecast_days=7$u"
        return PublicHttp.json(url)?.also { w ->
            w["current"]?.let { c -> lastSummary = "${c.num("temperature_2m")?.roundToInt()}° ${t(describe(c.num("weather_code")?.toInt() ?: 0))}" }
        }
    }

    suspend fun air(city: String): JsonElement? {
        val p = place(city) ?: return null
        return PublicHttp.json("https://air-quality-api.open-meteo.com/v1/air-quality?latitude=${p.lat}&longitude=${p.lon}" +
                               "&current=european_aqi,pm2_5,pm10,ozone,nitrogen_dioxide&timezone=auto")
    }

    /** Glyph name for a WMO weather code. */
    fun icon(code: Int, day: Boolean = true): String = when (code) {
        0 -> if (day) "sun" else "night"
        1, 2 -> if (day) "partly_day" else "partly_night"
        3 -> "cloud"
        45, 48 -> "fog"
        in 51..57 -> "drizzle"
        in 61..67, in 80..82 -> "rain"
        in 71..77, 85, 86 -> "snow"
        in 95..99 -> "storm"
        else -> "thermometer"
    }

    /** The colour each weather glyph is drawn in. */
    fun tint(icon: String): Color = when (icon) {
        "sun" -> Palette.amber
        "night", "partly_night" -> Palette.purple
        "partly_day" -> Palette.amber
        "rain", "drizzle", "storm" -> Palette.blue
        "snow" -> Palette.cyan
        else -> Palette.dim
    }

    fun describe(code: Int): String = when (code) {
        0 -> "Clear"; 1 -> "Mostly clear"; 2 -> "Partly cloudy"; 3 -> "Overcast"; 45, 48 -> "Fog"
        in 51..57 -> "Drizzle"; in 61..67 -> "Rain"; in 71..77 -> "Snow"; in 80..82 -> "Showers"; 85, 86 -> "Snow showers"
        in 95..99 -> "Thunderstorm"; else -> "—"
    }
}

@Composable
private fun rememberWeather(cell: Cell, state: AppState): Pair<String, JsonElement?> {
    val city = Weather.cityFor(cell, state)
    val units = Weather.unitsFor(cell, state)
    return city to rememberFetched("wx:$city:$units", 15 * 60_000L) { Weather.forecast(city, units) }
}

@Composable
fun WeatherNow(cell: Cell, state: AppState) {
    val (city, w) = rememberWeather(cell, state)
    val c = w["current"]
    val d = w["daily"]
    Card {
        if (c == null) { Unavailable(t("Weather for %s…", city)); return@Card }
        val code = c.num("weather_code")?.toInt() ?: 0
        Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
            Weather.icon(code, c.num("is_day") != 0.0).let { Glyph(it, Weather.tint(it), 44.dp) }
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text("${c.num("temperature_2m")?.roundToInt()}°", color = Palette.text, fontSize = 34.sp, fontWeight = FontWeight.Light)
                Label("${t(Weather.describe(code))} · $city", Palette.dim)
                Label(t("Feels %d° · %d%% · ↑%d° ↓%d°", c.num("apparent_temperature")?.roundToInt() ?: 0,
                        c.num("relative_humidity_2m")?.roundToInt() ?: 0, d["temperature_2m_max"][0].num()?.roundToInt() ?: 0,
                        d["temperature_2m_min"][0].num()?.roundToInt() ?: 0), Palette.faint, 11.sp)
            }
        }
    }
}

@Composable
fun Forecast(cell: Cell, state: AppState) {
    val (city, w) = rememberWeather(cell, state)
    val daily = cell.opt("mode") == "daily"
    Card {
        if (w == null) { Unavailable(t("Forecast for %s…", city)); return@Card }
        Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically) {
            if (daily) {
                val d = w["daily"]
                d.arr("time").take(7).forEachIndexed { i, day ->
                    val date = day.str()?.let { runCatching { kotlinx.datetime.LocalDate.parse(it) }.getOrNull() }
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Label(if (i == 0) t("Today") else t(weekdays[date?.dayOfWeek?.ordinal ?: 0]).take(3), Palette.dim)
                        Weather.icon(d["weather_code"][i].num()?.toInt() ?: 0).let { Glyph(it, Weather.tint(it), 24.dp) }
                        Label("${d["temperature_2m_max"][i].num()?.roundToInt()}°", Palette.text, 14.sp)
                        Label("${d["temperature_2m_min"][i].num()?.roundToInt()}°", Palette.faint)
                    }
                }
            } else {
                val h = w["hourly"]
                val times = h.arr("time").map { it.str().orEmpty() }
                val nowIso = w["current"].str("time").orEmpty().take(13)
                val start = times.indexOfFirst { it.take(13) >= nowIso }.coerceAtLeast(0)
                (start until (start + 8).coerceAtMost(times.size)).forEach { i ->
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Label(if (i == start) t("Now") else times[i].substringAfter('T').take(5), Palette.dim)
                        Weather.icon(h["weather_code"][i].num()?.toInt() ?: 0).let { Glyph(it, Weather.tint(it), 24.dp) }
                        Label("${h["temperature_2m"][i].num()?.roundToInt()}°", Palette.text, 14.sp)
                        h["precipitation_probability"][i].num()?.takeIf { it >= 20 }?.let { GlyphLabel("drop", "${it.roundToInt()}%", Palette.cyan, 10.sp) }
                    }
                }
            }
        }
    }
}

/** Moon phase 0–1 (0 new, 0.5 full) from the mean synodic month. */
fun moonPhase(epochMs: Long): Double {
    val days = (epochMs - 947_182_440_000L) / 86_400_000.0  // new moon 2000-01-06 18:14 UTC
    return ((days / 29.530588853) % 1 + 1) % 1
}

fun moonName(p: Double): String = when {
    p < 0.03 || p > 0.97 -> "New moon"; p < 0.22 -> "Waxing crescent"; p < 0.28 -> "First quarter"
    p < 0.47 -> "Waxing gibbous"; p < 0.53 -> "Full moon"; p < 0.72 -> "Waning gibbous"; p < 0.78 -> "Last quarter"
    else -> "Waning crescent"
}

@Composable
fun MoonDisc(phase: Double, modifier: Modifier) {
    Canvas(modifier) {
        val r = size.minDimension / 2
        val c = Offset(size.width / 2, size.height / 2)
        drawCircle(Color(0xFF2B2F38), r, c)
        // Lit part: a half disc plus an ellipse whose width follows the phase.
        val k = cos(phase * 2 * PI).toFloat()
        val waxing = phase < 0.5
        val path = Path().apply {
            addArc(androidx.compose.ui.geometry.Rect(c.x - r, c.y - r, c.x + r, c.y + r), if (waxing) -90f else 90f, 180f)
        }
        drawPath(path, Color(0xFFE8E4D8))
        val ew = r * kotlin.math.abs(k)
        val lit = (k < 0)  // gibbous: ellipse adds light
        drawOval(if (lit) Color(0xFFE8E4D8) else Color(0xFF2B2F38), Offset(c.x - ew, c.y - r), Size(ew * 2, r * 2))
    }
}

@Composable
fun MoonPhase() {
    val now = ticker(3_600_000)
    val p = moonPhase(now)
    Card {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            MoonDisc(p, Modifier.weight(1f).padding(4.dp).size(120.dp))
            Label(t(moonName(p)), Palette.dim)
            Label("${(50 - 50 * cos(p * 2 * PI)).roundToInt()}% " + t("lit"), Palette.faint, 11.sp)
        }
    }
}

@Composable
fun SunMoon(cell: Cell, state: AppState) {
    val (city, w) = rememberWeather(cell, state)
    val now = ticker(60_000)
    Card {
        val d = w["daily"]
        if (d == null) { Unavailable(t("Sun times for %s…", city)); return@Card }
        val rise = d["sunrise"][0].str()?.substringAfter('T').orEmpty()
        val set = d["sunset"][0].str()?.substringAfter('T').orEmpty()
        val curr = w["current"].str("time")?.substringAfter('T').orEmpty()
        fun mins(s: String) = s.split(':').let { (it.getOrNull(0)?.toIntOrNull() ?: 0) * 60 + (it.getOrNull(1)?.toIntOrNull() ?: 0) }
        val left = (mins(set) - mins(curr)).coerceAtLeast(0)
        Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                GlyphLabel("sunrise", t("Rise %s · set %s", rise, set), Palette.text, 13.sp)
                Label(if (left > 0) t("%s of daylight left", "${left / 60}h ${left % 60}m") else t("After sunset"), Palette.amber)
                Label(t("UV %s", d["uv_index_max"][0].num()?.let { Fmt.fixed(it, 0) } ?: "–"), Palette.dim)
                Label(t(moonName(moonPhase(now))), Palette.faint)
            }
            MoonDisc(moonPhase(now), Modifier.size(48.dp))
        }
    }
}

@Composable
fun AirQuality(cell: Cell, state: AppState) {
    val city = Weather.cityFor(cell, state)
    val a = rememberFetched("air:$city", 30 * 60_000L) { Weather.air(city) }["current"]
    Card {
        if (a == null) { Unavailable(t("Air quality for %s…", city)); return@Card }
        val aqi = a.num("european_aqi") ?: 0.0
        val (word, color) = when {
            aqi <= 20 -> "Good" to Palette.green; aqi <= 40 -> "Fair" to Palette.green; aqi <= 60 -> "Moderate" to Palette.amber
            aqi <= 80 -> "Poor" to Palette.orange; aqi <= 100 -> "Very poor" to Palette.red; else -> "Extremely poor" to Palette.purple
        }
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween) {
            Row(verticalAlignment = Alignment.Bottom) {
                Text(aqi.roundToInt().toString(), color = color, fontSize = 32.sp, fontWeight = FontWeight.Light)
                Label("  AQI · " + t(word), color)
            }
            Label("PM2.5 ${a.num("pm2_5")?.roundToInt()} · PM10 ${a.num("pm10")?.roundToInt()} · O₃ ${a.num("ozone")?.roundToInt()} · NO₂ ${a.num("nitrogen_dioxide")?.roundToInt()}",
                  Palette.dim, 11.sp)
            Label(city, Palette.faint, 11.sp)
        }
    }
}
