package com.vishnu.dockassist.protocol

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement

/** Protocol version this app speaks; must match the Mac agent's. */
const val PROTOCOL_VERSION = 1

/** Every frame is a JSON object whose "t" names the message (see /protocol/fixtures). */
val ProtocolJson = Json {
    classDiscriminator = "t"
    ignoreUnknownKeys = true
    explicitNulls = false
    encodeDefaults = true
}

@Serializable data class DeviceInfo(
    val id: String, val name: String, val model: String, val platform: String, val os: String, val app: String,
)

@Serializable data class MacInfo(val id: String, val name: String, val model: String)

@Serializable data class Caps(
    val kill: Boolean = false, val media: Boolean = true, val temps: Boolean = false,
    val gpu: Boolean = false, val battery: Boolean = false,
    /** What the Mac allows or has set up: mouse, typing, power, obs, ha, docker, steam, prompts, discord, … */
    val features: List<String> = emptyList(),
    /** The Mac's hardware address, for Wake-on-LAN. */
    val wake: String? = null,
) {
    fun has(f: String) = f in features
}

@Serializable data class Battery(val pct: Int, val charging: Boolean, val plugged: Boolean)

@Serializable data class Disk(val name: String, val used: Long, val total: Long)

@Serializable data class StatsSample(
    val ts: Long,
    val cpu: Double,
    val cores: List<Double> = emptyList(),
    val gpu: Double? = null,
    val gpuName: String? = null,
    val memUsed: Long,
    val memTotal: Long,
    val swapUsed: Long = 0,
    val netDown: Double = 0.0,
    val netUp: Double = 0.0,
    val ping: Double? = null,
    val cpuTemp: Double? = null,
    val battery: Battery? = null,
    val uptime: Long = 0,
    val disks: List<Disk> = emptyList(),
)

@Serializable data class Proc(val pid: Int, val name: String, val cpu: Double, val mem: Long, val count: Int)

@Serializable data class NowPlaying(
    val title: String,
    val artist: String? = null,
    val album: String? = null,
    val app: String? = null,
    val bundleId: String? = null,
    val playing: Boolean = false,
    val duration: Double? = null,
    /** Elapsed seconds at [at] (epoch ms); extrapolated while [playing]. */
    val elapsed: Double? = null,
    val at: Long = 0,
    val artwork: String? = null,
)

@Serializable data class VolumeState(val level: Double, val muted: Boolean, val device: String? = null)

@Serializable data class Session(
    val id: String,
    val tool: String,
    val name: String,
    val project: String,
    val cwd: String,
    /** busy, idle or waiting */
    val status: String,
    val waitingFor: String? = null,
    val since: Long = 0,
    val startedAt: Long = 0,
    val pid: Int? = null,
    val model: String? = null,
    val tokensIn: Long? = null,
    val tokensOut: Long? = null,
    val cacheRead: Long? = null,
    val cacheWrite: Long? = null,
    val context: Long? = null,
    val contextWindow: Long? = null,
    val lastTool: String? = null,
)

@Serializable data class ToolCount(val name: String, val count: Int)
@Serializable data class ChatLine(val role: String, val text: String, val ts: Long)

@Serializable data class DeckButton(
    val id: String, val label: String, val emoji: String? = null, val color: String? = null, val kind: String,
    /** Icon name from design/glyphs/glyphs.json; [emoji] is only left on keys made before icons existed. */
    val icon: String? = null,
)

/** A widget on a page grid: landscape 12 × 6, portrait 6 × 12. */
@Serializable data class Cell(
    val id: String, val type: String, val x: Int, val y: Int, val w: Int, val h: Int,
    val opts: Map<String, String> = emptyMap(),
    /** Appearance overrides for this widget. */
    val style: Map<String, String>? = null,
    /** Smart Stack cards. */
    val children: List<Cell>? = null,
) {
    fun opt(k: String, default: String = ""): String = opts[k]?.takeIf { it.isNotEmpty() } ?: default
    fun flag(k: String, default: Boolean = false): Boolean = opts[k]?.let { it == "1" || it == "true" } ?: default
    fun int(k: String, default: Int): Int = opts[k]?.toIntOrNull() ?: default
    val flattened: List<Cell> get() = listOf(this) + children.orEmpty().flatMap { it.flattened }
}

@Serializable data class Page(
    val id: String, val name: String, val land: List<Cell>, val port: List<Cell>,
    val style: Map<String, String>? = null,
    /** hidden, stay (seconds before returning home; 0 = for good), template */
    val opts: Map<String, String>? = null,
)

@Serializable data class Layout(
    val version: Int = 1, val pages: List<Page>,
    /** Global appearance. */
    val style: Map<String, String>? = null,
    /** Panel settings: home, idle, night, nightFrom, nightTo, shift, dimAfter, pagebar, dots, lang, city, … */
    val settings: Map<String, String>? = null,
)

// ---- Phone → Mac ----

@Serializable sealed interface ToMac

@Serializable @SerialName("pair") data class PairMsg(val code: String, val device: DeviceInfo) : ToMac
@Serializable @SerialName("hello") data class HelloMsg(
    val token: String, val deviceId: String, val proto: Int, val app: String,
) : ToMac
@Serializable @SerialName("subscribe") data class SubscribeMsg(val topics: List<String>) : ToMac
@Serializable @SerialName("run") data class RunMsg(val req: Int, val id: String, val value: Double? = null) : ToMac
@Serializable @SerialName("mediaCmd") data class MediaCmdMsg(val req: Int, val cmd: String) : ToMac
@Serializable @SerialName("volumeCmd") data class VolumeCmdMsg(
    val req: Int, val level: Double? = null, val mute: Boolean? = null, val step: Int? = null,
) : ToMac
@Serializable @SerialName("kill") data class KillMsg(val req: Int, val pid: Int) : ToMac
@Serializable @SerialName("sessionDetailReq") data class SessionDetailReqMsg(val req: Int, val id: String) : ToMac
@Serializable @SerialName("layoutSet") data class LayoutSetMsg(val req: Int, val layout: Layout) : ToMac
/** A widget action: the Mac service [target] does [op]; [args] are names and IDs, never commands. */
@Serializable @SerialName("act") data class ActMsg(
    val req: Int, val target: String, val op: String, val args: Map<String, String> = emptyMap(),
) : ToMac
/** Trackpad input: move / click / double / right / down / up / scroll / gesture. */
@Serializable @SerialName("pointer") data class PointerMsg(
    val op: String, val dx: Double? = null, val dy: Double? = null, val name: String? = null,
) : ToMac

// ---- Mac → Phone ----

@Serializable sealed interface ToPhone

@Serializable @SerialName("paired") data class PairedMsg(val token: String, val mac: MacInfo) : ToPhone
@Serializable @SerialName("welcome") data class WelcomeMsg(
    val proto: Int, val mac: MacInfo, val caps: Caps, val layout: Layout, val deck: List<DeckButton>,
) : ToPhone
@Serializable @SerialName("error") data class ErrorMsg(val req: Int? = null, val code: String, val message: String) : ToPhone
@Serializable @SerialName("stats") data class StatsMsg(val s: StatsSample) : ToPhone
@Serializable @SerialName("history") data class HistoryMsg(val samples: List<StatsSample>) : ToPhone
@Serializable @SerialName("procs") data class ProcsMsg(val list: List<Proc>) : ToPhone
@Serializable @SerialName("media") data class MediaMsg(val now: NowPlaying? = null, val volume: VolumeState? = null) : ToPhone
@Serializable @SerialName("artwork") data class ArtworkMsg(val id: String, val mime: String, val data: String) : ToPhone
@Serializable @SerialName("sessions") data class SessionsMsg(val list: List<Session>) : ToPhone
@Serializable @SerialName("sessionDetail") data class SessionDetailMsg(
    val req: Int, val session: Session, val tools: List<ToolCount>, val messages: List<ChatLine>,
) : ToPhone
@Serializable @SerialName("deck") data class DeckMsg(val buttons: List<DeckButton>) : ToPhone
@Serializable @SerialName("layout") data class LayoutMsg(val layout: Layout) : ToPhone
@Serializable @SerialName("ack") data class AckMsg(
    val req: Int, val ok: Boolean, val output: String? = null, val error: String? = null,
) : ToPhone
@Serializable @SerialName("toast") data class ToastMsg(val text: String, val level: String) : ToPhone
/** The value of one data topic. */
@Serializable @SerialName("data") data class DataMsg(val topic: String, val value: JsonElement) : ToPhone
/** Show a page (`next`, `prev`, `@back`, `@night`, `@wake`, an id or a 1-based number) after a countdown. */
@Serializable @SerialName("goto") data class GotoMsg(
    val page: String, val countdown: Int = 3, val reason: String? = null, val hold: Int? = null,
) : ToPhone
@Serializable @SerialName("notify") data class NotifyMsg(
    val id: String, val title: String, val text: String? = null, val level: String = "info",
    val vibrate: Boolean = true, val seconds: Int? = null, val wake: Boolean = false, val ts: Long = 0,
) : ToPhone

fun encode(msg: ToMac): String = ProtocolJson.encodeToString(ToMac.serializer(), msg)

/** Null for frames this version does not understand (newer agents may send more). */
fun decodeToPhone(text: String): ToPhone? =
    runCatching { ProtocolJson.decodeFromString(ToPhone.serializer(), text) }.getOrNull()

/** Data topics; the Mac samples only what visible pages subscribe to. */
object Topics {
    const val STATS = "stats"
    const val PROCS = "procs"
    const val MEDIA = "media"
    const val SESSIONS = "sessions"

    /** The topics a widget needs (a Smart Stack needs its cards'). */
    fun forCell(c: Cell): List<String> = when (c.type) {
        "stat", "gauge", "chart", "meters", "gpu" -> listOf(STATS)
        "clock" -> if (c.flag("status")) listOf(STATS, "quotas") else emptyList()
        "topprocs", "processes", "apps" -> listOf(PROCS)
        "media", "volume", "lyrics" -> listOf(MEDIA)
        "sessions" -> listOf(SESSIONS, "prompts")
        "quotas", "quotaring", "codexbar" -> listOf("quotas")
        "github" -> listOf("github")
        "llama-swap" -> listOf("llama")
        "prompts" -> listOf("prompts")
        "docker" -> listOf("docker")
        "steam-library", "steam" -> listOf("steam")
        "obs" -> listOf("obs")
        "onair" -> listOf("onair")
        "meeting-status" -> listOf("onair", "agenda")
        "ha" -> listOf("ha")
        "hadash" -> listOf("ha")
        "discord", "discord-bar" -> listOf("discord")
        "push" -> listOf("push")
        "inbox" -> listOf("inbox")
        "rules" -> listOf("rules")
        "feeds" -> listOf("feeds")
        "photos" -> listOf("photos")
        "camera" -> listOf("camera:" + c.opt("camera"))
        "command" -> listOf("command:" + c.opt("key") + "@" + c.opt("every", "30"))
        "app-console" -> listOf("frontapp")
        "batteries" -> listOf("batteries")
        "chargecare" -> listOf("chargecare")
        "agenda", "nextup" -> listOf("agenda")
        "spectrum" -> listOf("spectrum")
        "radio" -> listOf("radio")
        "mixer", "mic", "audio-devices", "ptt", "audio-profiles", "emergency" -> listOf("audio", MEDIA)
        "soundboard" -> listOf("sounds")
        "mqtt" -> listOf("mqtt")
        "usb" -> listOf("usb")
        "stack" -> c.children.orEmpty().flatMap { forCell(it) }
        else -> emptyList()
    }
}
