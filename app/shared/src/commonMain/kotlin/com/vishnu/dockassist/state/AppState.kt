package com.vishnu.dockassist.state

import androidx.compose.ui.graphics.ImageBitmap
import com.vishnu.dockassist.PlatformServices
import com.vishnu.dockassist.decodeImage
import com.vishnu.dockassist.net.AgentLink
import com.vishnu.dockassist.net.ConnState
import com.vishnu.dockassist.net.PairLink
import com.vishnu.dockassist.net.PairResult
import com.vishnu.dockassist.net.PairedMac
import com.vishnu.dockassist.net.pair
import com.vishnu.dockassist.protocol.AckMsg
import com.vishnu.dockassist.protocol.ActMsg
import com.vishnu.dockassist.protocol.ArtworkMsg
import com.vishnu.dockassist.protocol.Caps
import com.vishnu.dockassist.protocol.DataMsg
import com.vishnu.dockassist.protocol.DeckButton
import com.vishnu.dockassist.protocol.DeckMsg
import com.vishnu.dockassist.protocol.ErrorMsg
import com.vishnu.dockassist.protocol.GotoMsg
import com.vishnu.dockassist.protocol.HistoryMsg
import com.vishnu.dockassist.protocol.KillMsg
import com.vishnu.dockassist.protocol.Layout
import com.vishnu.dockassist.protocol.LayoutMsg
import com.vishnu.dockassist.protocol.LayoutSetMsg
import com.vishnu.dockassist.protocol.MacInfo
import com.vishnu.dockassist.protocol.MediaCmdMsg
import com.vishnu.dockassist.protocol.MediaMsg
import com.vishnu.dockassist.protocol.NotifyMsg
import com.vishnu.dockassist.protocol.NowPlaying
import com.vishnu.dockassist.protocol.PointerMsg
import com.vishnu.dockassist.protocol.Proc
import com.vishnu.dockassist.protocol.ProcsMsg
import com.vishnu.dockassist.protocol.ProtocolJson
import com.vishnu.dockassist.protocol.RunMsg
import com.vishnu.dockassist.protocol.Session
import com.vishnu.dockassist.protocol.SessionDetailMsg
import com.vishnu.dockassist.protocol.SessionDetailReqMsg
import com.vishnu.dockassist.protocol.SessionsMsg
import com.vishnu.dockassist.protocol.StatsMsg
import com.vishnu.dockassist.protocol.StatsSample
import com.vishnu.dockassist.protocol.ToPhone
import com.vishnu.dockassist.protocol.ToastMsg
import com.vishnu.dockassist.protocol.VolumeCmdMsg
import com.vishnu.dockassist.protocol.VolumeState
import com.vishnu.dockassist.protocol.WelcomeMsg
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.decodeFromJsonElement
import kotlin.io.encoding.Base64
import kotlin.io.encoding.ExperimentalEncodingApi

data class Toast(val text: String, val error: Boolean)

/** Everything the UI shows. Lives on the main dispatcher. */
class AppState(val platform: PlatformServices, private val scope: CoroutineScope) {
    private val _macs = MutableStateFlow(loadMacs())
    /** Every paired Mac (the Computers widget switches between them). */
    val macs: StateFlow<List<PairedMac>> = _macs
    private val _pairing = MutableStateFlow(_macs.value.firstOrNull { it.macId == platform.prefs.get(KEY_ACTIVE) }
                                                ?: _macs.value.firstOrNull())
    val pairing: StateFlow<PairedMac?> = _pairing

    private val _conn = MutableStateFlow<ConnState>(ConnState.Connecting)
    val conn: StateFlow<ConnState> = _conn

    val mac = MutableStateFlow<MacInfo?>(null)
    val caps = MutableStateFlow(Caps())
    val layout = MutableStateFlow<Layout?>(null)
    val deck = MutableStateFlow<List<DeckButton>>(emptyList())
    val stats = MutableStateFlow<StatsSample?>(null)
    val history = MutableStateFlow<List<StatsSample>>(emptyList())
    val procs = MutableStateFlow<List<Proc>>(emptyList())
    val nowPlaying = MutableStateFlow<NowPlaying?>(null)
    val volume = MutableStateFlow<VolumeState?>(null)
    /** Images by ID: album art, Steam covers, photos (the most recent 40). */
    val artwork = MutableStateFlow<Map<String, ImageBitmap>>(emptyMap())
    val sessions = MutableStateFlow<List<Session>>(emptyList())
    /** Data topics' latest values (quotas, github, obs, push, command:<id>, …). */
    val data = MutableStateFlow<Map<String, JsonElement>>(emptyMap())
    /** Why the last pairing (or connection) was refused, shown on the pairing screen. */
    val pairingMessage = MutableStateFlow<String?>(null)
    /** A `dockassist://pair?…` link opened from outside the app, waiting for the user to confirm. */
    val incomingLink = MutableStateFlow<String?>(null)
    /** The pairing screen is open to add another Mac. */
    val addingMac = MutableStateFlow(false)
    /** A page switch asked for by a rule, webhook or MQTT, waiting for the panel's countdown. */
    val gotoRequest = MutableStateFlow<GotoMsg?>(null)
    /** Page changes from the volume keys (Android). */
    val pageSteps = MutableSharedFlow<Int>(extraBufferCapacity = 4)
    val notifications = MutableSharedFlow<NotifyMsg>(extraBufferCapacity = 8)

    private val _toasts = MutableSharedFlow<Toast>(extraBufferCapacity = 8)
    val toasts: SharedFlow<Toast> = _toasts

    private var link: AgentLink? = null
    private var mirror: Job? = null
    private val requestedBlobs = mutableSetOf<String>()

    init {
        pairing.value?.let { connect(it) }
        // Battery reports for battery care and the phone-temperature rule.
        scope.launch {
            while (isActive) {
                delay(60_000)
                val b = platform.device.battery() ?: continue
                if (conn.value is ConnState.Online) {
                    link?.request { ActMsg(it, "care", "report", mapOf("pct" to b.pct.toString(),
                        "charging" to if (b.charging) "1" else "0", "temp" to (b.tempC?.toString() ?: ""))) }
                }
            }
        }
    }

    // MARK: Pairing

    private fun loadMacs(): List<PairedMac> {
        platform.store.get(KEY_MACS)?.let { s ->
            runCatching { Json.decodeFromString(ListSerializer(PairedMac.serializer()), s) }.getOrNull()?.let { return it }
        }
        // Single pairing from the first version.
        return listOfNotNull(PairedMac.decode(platform.store.get(PlatformServices.KEY_PAIRING)))
    }

    private fun saveMacs(list: List<PairedMac>) {
        platform.store.set(KEY_MACS, Json.encodeToString(ListSerializer(PairedMac.serializer()), list))
        platform.store.set(PlatformServices.KEY_PAIRING, null)
        _macs.value = list
    }

    suspend fun pairWith(l: PairLink): String? = when (val r = pair(platform, l)) {
        is PairResult.Ok -> {
            saveMacs(_macs.value.filter { it.macId != r.mac.macId } + r.mac)
            activate(r.mac)
            pairingMessage.value = null
            null
        }
        is PairResult.Failed -> r.message
    }

    /** Switches the panel to another paired Mac. */
    fun switchTo(macId: String) {
        val m = _macs.value.firstOrNull { it.macId == macId } ?: return
        if (m.macId == pairing.value?.macId) return
        activate(m)
    }

    private fun activate(m: PairedMac) {
        platform.prefs.set(KEY_ACTIVE, m.macId)
        _pairing.value = m
        clear()
        connect(m)
    }

    /** Forgets the active Mac and moves to the next paired one, if any. */
    fun forget(message: String? = null) {
        link?.stop()
        link = null
        mirror?.cancel()
        val gone = pairing.value?.macId
        val rest = _macs.value.filter { it.macId != gone }
        saveMacs(rest)
        clear()
        pairingMessage.value = message
        _pairing.value = rest.firstOrNull()
        rest.firstOrNull()?.let { activate(it) }
    }

    fun retry() = link?.retry()

    private fun updateMac(m: PairedMac) {
        saveMacs(_macs.value.map { if (it.macId == m.macId) m else it })
        if (pairing.value?.macId == m.macId) _pairing.value = m
    }

    private fun clear() {
        mac.value = null; layout.value = null; deck.value = emptyList(); stats.value = null
        history.value = emptyList(); procs.value = emptyList(); nowPlaying.value = null; volume.value = null
        artwork.value = emptyMap(); sessions.value = emptyList(); data.value = emptyMap()
        requestedBlobs.clear()
    }

    private fun connect(m: PairedMac) {
        link?.stop()
        val l = AgentLink(scope, platform, m, onWelcome = ::welcome, onMessage = ::handle, onPairingChanged = ::updateMac)
        link = l
        mirror?.cancel()
        mirror = scope.launch {
            l.state.collect { s ->
                _conn.value = s
                if (s is ConnState.Rejected) forget(s.message)
            }
        }
        l.start()
    }

    fun setTopics(topics: Set<String>) = link?.setTopics(topics)

    // MARK: Incoming

    private fun welcome(w: WelcomeMsg) {
        mac.value = w.mac
        caps.value = w.caps
        if (!editing) layout.value = w.layout
        deck.value = w.deck
    }

    /** True while the layout editor has unsaved changes, so a re-sent layout doesn't overwrite them. */
    var editing = false

    @OptIn(ExperimentalEncodingApi::class)
    private fun handle(m: ToPhone) {
        when (m) {
            is StatsMsg -> {
                stats.value = m.s
                history.value = (history.value + m.s).takeLast(90)
            }
            is HistoryMsg -> { history.value = m.samples.takeLast(90); stats.value = m.samples.lastOrNull() ?: stats.value }
            is ProcsMsg -> procs.value = m.list
            is MediaMsg -> { nowPlaying.value = m.now; volume.value = m.volume }
            is ArtworkMsg -> {
                val img = runCatching { decodeImage(Base64.decode(m.data)) }.getOrNull()
                if (img != null) {
                    val next = LinkedHashMap(artwork.value)
                    next.remove(m.id)
                    next[m.id] = img
                    while (next.size > 40) next.remove(next.keys.first())
                    artwork.value = next
                }
            }
            is SessionsMsg -> sessions.value = m.list
            is DeckMsg -> deck.value = m.buttons
            is LayoutMsg -> if (!editing) layout.value = m.layout
            is ToastMsg -> _toasts.tryEmit(Toast(m.text, m.level == "error"))
            is DataMsg -> data.value = data.value + (m.topic to m.value)
            is GotoMsg -> gotoRequest.value = m
            is NotifyMsg -> {
                notifications.tryEmit(m)
                if (m.vibrate) platform.device.haptic(if (m.level == "error" || m.level == "warn") "warning" else "success")
            }
            else -> {}
        }
    }

    // MARK: Requests

    fun toast(text: String, error: Boolean = false) { _toasts.tryEmit(Toast(text, error)) }

    fun runKey(id: String, value: Double? = null) = scope.launch {
        val r = link?.request(timeoutMs = 45_000) { RunMsg(it, id, value) } as? AckMsg ?: return@launch
        if (!r.ok) _toasts.tryEmit(Toast(r.error ?: "That key failed on the Mac.", true))
        else if (value == null) r.output?.takeIf { it.isNotBlank() }?.let { _toasts.tryEmit(Toast(it.take(300), false)) }
    }

    /** A widget action on the Mac; failures are shown as a toast. Returns the ack. */
    suspend fun act(target: String, op: String, args: Map<String, String> = emptyMap(), quiet: Boolean = false): AckMsg {
        val r = link?.request(timeoutMs = 30_000) { ActMsg(it, target, op, args) } as? AckMsg
            ?: AckMsg(0, false, error = "Not connected to the Mac.")
        if (!r.ok) _toasts.tryEmit(Toast(r.error ?: "The Mac could not do that.", true))
        else if (!quiet) r.output?.takeIf { it.isNotBlank() }?.let { _toasts.tryEmit(Toast(it.take(200), false)) }
        return r
    }

    fun actLater(target: String, op: String, args: Map<String, String> = emptyMap(), quiet: Boolean = true) =
        scope.launch { act(target, op, args, quiet) }

    fun pointer(op: String, dx: Double? = null, dy: Double? = null, name: String? = null) =
        link?.send(PointerMsg(op, dx, dy, name))

    /** Asks the Mac for an image (Steam cover, photo) once; it arrives in [artwork]. */
    fun requestBlob(id: String) {
        if (id in artwork.value || !requestedBlobs.add(id)) return
        scope.launch {
            val r = link?.request { ActMsg(it, "blob", "get", mapOf("id" to id)) } as? AckMsg
            if (r?.ok != true) requestedBlobs.remove(id)
        }
    }

    /** Saves an edited layout on the Mac (shown at once, kept per phone). */
    suspend fun saveLayout(l: Layout): String? {
        layout.value = l
        val r = link?.request { LayoutSetMsg(it, l) } as? AckMsg ?: return "Not connected to the Mac."
        return if (r.ok) null else r.error ?: "The Mac didn't save the layout."
    }

    fun media(cmd: String) = scope.launch {
        val r = link?.request { MediaCmdMsg(it, cmd) } as? AckMsg ?: return@launch
        if (!r.ok) _toasts.tryEmit(Toast(r.error ?: "The Mac could not do that.", true))
    }

    fun setVolume(level: Double) {
        volume.value = volume.value?.copy(level = level, muted = false)
        scope.launch { link?.request { VolumeCmdMsg(it, level = level) } }
    }

    fun toggleMute() {
        val muted = volume.value?.muted ?: false
        volume.value = volume.value?.copy(muted = !muted)
        scope.launch { link?.request { VolumeCmdMsg(it, mute = !muted) } }
    }

    fun stepVolume(step: Int) = scope.launch { link?.request { VolumeCmdMsg(it, step = step) } }

    fun kill(p: Proc) = scope.launch {
        val r = link?.request { KillMsg(it, p.pid) } as? AckMsg ?: return@launch
        _toasts.tryEmit(Toast(if (r.ok) (r.output ?: "Asked ${p.name} to quit") else (r.error ?: "Failed"), !r.ok))
    }

    suspend fun sessionDetail(id: String): SessionDetailMsg? =
        when (val r = link?.request { SessionDetailReqMsg(it, id) }) {
            is SessionDetailMsg -> r
            is ErrorMsg -> { _toasts.tryEmit(Toast(r.message, true)); null }
            else -> null
        }

    // MARK: Widget state on the phone (notes, checklists, timers)

    fun pref(cellId: String, key: String): String? = platform.prefs.get("w.$cellId.$key")
    fun setPref(cellId: String, key: String, value: String?) = platform.prefs.set("w.$cellId.$key", value)

    companion object {
        const val KEY_MACS = "macs"
        const val KEY_ACTIVE = "activeMac"
    }
}

/** Decodes a topic's value into [T], or null while it hasn't arrived or doesn't fit. */
inline fun <reified T> JsonElement?.decodeAs(): T? =
    this?.let { runCatching { ProtocolJson.decodeFromJsonElement<T>(it) }.getOrNull() }
