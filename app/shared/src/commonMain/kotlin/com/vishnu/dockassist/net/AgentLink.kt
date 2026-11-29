package com.vishnu.dockassist.net

import com.vishnu.dockassist.PlatformServices
import com.vishnu.dockassist.pinnedHttpClient
import com.vishnu.dockassist.protocol.AckMsg
import com.vishnu.dockassist.protocol.ErrorMsg
import com.vishnu.dockassist.protocol.HelloMsg
import com.vishnu.dockassist.protocol.PROTOCOL_VERSION
import com.vishnu.dockassist.protocol.PairMsg
import com.vishnu.dockassist.protocol.PairedMsg
import com.vishnu.dockassist.protocol.SessionDetailMsg
import com.vishnu.dockassist.protocol.SubscribeMsg
import com.vishnu.dockassist.protocol.ToMac
import com.vishnu.dockassist.protocol.ToPhone
import com.vishnu.dockassist.protocol.Topics
import com.vishnu.dockassist.protocol.WelcomeMsg
import com.vishnu.dockassist.protocol.decodeToPhone
import com.vishnu.dockassist.protocol.encode
import io.ktor.client.HttpClient
import io.ktor.client.plugins.websocket.DefaultClientWebSocketSession
import io.ktor.client.plugins.websocket.webSocketSession
import io.ktor.websocket.Frame
import io.ktor.websocket.close
import io.ktor.websocket.readText
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.selects.onTimeout
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume
import kotlin.time.Clock

sealed interface ConnState {
    data object Connecting : ConnState
    data class Online(val host: String) : ConnState
    data class Offline(val reason: String, val retryAt: Long) : ConnState
    /** The Mac refused this phone (forgotten, identity reset): pairing must be redone. */
    data class Rejected(val message: String) : ConnState
}

private const val WATCHDOG_MS = 8_000L
private const val CONNECT_MS = 5_000L

/** Opens a pinned WebSocket to `wss://host:port/ws`. */
internal suspend fun openSession(client: HttpClient, hostPort: String): DefaultClientWebSocketSession =
    withTimeout(CONNECT_MS) { client.webSocketSession("wss://$hostPort/ws") }

internal suspend fun DefaultClientWebSocketSession.nextMessage(timeoutMs: Long): ToPhone? {
    while (true) {
        val frame = withTimeoutOrNull(timeoutMs) { incoming.receive() } ?: return null
        if (frame is Frame.Text) decodeToPhone(frame.readText())?.let { return it }
    }
}

internal suspend fun DefaultClientWebSocketSession.sendMsg(m: ToMac) = send(Frame.Text(encode(m)))

/** Candidate addresses, best first: Bonjour, then the last one that worked, then the QR code's. */
internal suspend fun candidates(platform: PlatformServices, macId: String, port: Int, hosts: List<String>,
                                lastGood: String?): List<String> {
    val found = suspendCancellableCoroutine { cont ->
        platform.discovery.find(macId, 2_500) { if (cont.isActive) cont.resume(it) }
    }
    return (found + listOfNotNull(lastGood) + hosts.map { "$it:$port" } + platform.device.usbHosts(port)).distinct()
}

sealed interface PairResult {
    data class Ok(val mac: PairedMac) : PairResult
    data class Failed(val message: String) : PairResult
}

/** First contact: proves the Mac by its certificate pin and trades the one-time code for a token. */
suspend fun pair(platform: PlatformServices, link: PairLink): PairResult {
    val client = pinnedHttpClient(link.fingerprint)
    try {
        val addrs = candidates(platform, link.macId, link.port, link.hosts, null)
        if (addrs.isEmpty()) return PairResult.Failed("The QR code has no address this phone can use.")
        var lastError = "Could not reach the Mac. Check that both are on the same Wi-Fi."
        for (addr in addrs) {
            val s = runCatching { openSession(client, addr) }.getOrElse {
                lastError = "Could not reach the Mac at $addr (${it.message ?: it::class.simpleName})."
                null
            } ?: continue
            try {
                s.sendMsg(PairMsg(link.code, platform.info))
                return when (val m = s.nextMessage(10_000)) {
                    is PairedMsg -> PairResult.Ok(PairedMac(m.mac.id, m.mac.name, m.mac.model, link.fingerprint,
                        m.token, link.port, link.hosts, addr))
                    is ErrorMsg -> PairResult.Failed(m.message)
                    else -> PairResult.Failed("The Mac did not answer the pairing request.")
                }
            } finally {
                runCatching { s.close() }
            }
        }
        return PairResult.Failed(lastError)
    } finally {
        client.close()
    }
}

/**
 * Keeps one live connection to the paired Mac: finds it, says hello, forwards frames to [onMessage],
 * watches for silence and reconnects with backoff. Request/response pairs are matched on `req`.
 * [scope] must be single-threaded (the main dispatcher): `pending` and `session` are not locked.
 */
class AgentLink(
    private val scope: CoroutineScope,
    private val platform: PlatformServices,
    private var mac: PairedMac,
    private val onWelcome: (WelcomeMsg) -> Unit,
    private val onMessage: (ToPhone) -> Unit,
    private val onPairingChanged: (PairedMac) -> Unit,
) {
    private val _state = MutableStateFlow<ConnState>(ConnState.Connecting)
    val state: StateFlow<ConnState> = _state

    private val client = pinnedHttpClient(mac.fingerprint)
    private var session: DefaultClientWebSocketSession? = null
    private var job: Job? = null
    private val kick = Channel<Unit>(Channel.CONFLATED)
    private var topics: List<String> = listOf(Topics.STATS)
    private val pending = mutableMapOf<Int, CompletableDeferred<ToPhone>>()
    private var nextReq = 1

    fun start() {
        if (job?.isActive == true) return
        job = scope.launch { loop() }
    }

    fun stop() {
        job?.cancel()
        job = null
        session?.let { s -> scope.launch { runCatching { s.close() } } }
        session = null
        client.close()
    }

    /** Retry now (network came back, user tapped Retry). */
    fun retry() { kick.trySend(Unit) }

    fun setTopics(wanted: Set<String>) {
        // Stats always flow: they double as the heartbeat for the silence watchdog.
        val t = (wanted + Topics.STATS).sorted()
        if (t == topics) return
        topics = t
        send(SubscribeMsg(t))
    }

    fun send(m: ToMac) {
        val s = session ?: return
        scope.launch { runCatching { s.sendMsg(m) } }
    }

    /** Sends a request built with a fresh `req` and waits for its ack / result. */
    suspend fun request(timeoutMs: Long = 15_000, build: (Int) -> ToMac): ToPhone {
        val s = session ?: return AckMsg(0, false, error = "Not connected to the Mac.")
        val req = nextReq++
        val d = CompletableDeferred<ToPhone>()
        pending[req] = d
        return try {
            s.sendMsg(build(req))
            withTimeoutOrNull(timeoutMs) { d.await() } ?: AckMsg(req, false, error = "The Mac did not answer in time.")
        } catch (e: Exception) {
            AckMsg(req, false, error = e.message ?: "Sending failed.")
        } finally {
            pending.remove(req)
        }
    }

    private suspend fun loop() {
        var attempt = 0
        while (scope.isActive) {
            _state.value = ConnState.Connecting
            val outcome = connectOnce()
            if (outcome is Outcome.Rejected) {
                _state.value = ConnState.Rejected(outcome.message)
                return
            }
            if (outcome is Outcome.WasOnline) attempt = 0 else attempt++
            val wait = backoffMillis(attempt)
            val reason = (outcome as? Outcome.Failed)?.reason ?: "Connection lost."
            _state.value = ConnState.Offline(reason, Clock.System.now().toEpochMilliseconds() + wait)
            select {
                kick.onReceive { }
                onTimeout(wait) { }
            }
        }
    }

    private sealed interface Outcome {
        data object WasOnline : Outcome
        data class Failed(val reason: String) : Outcome
        data class Rejected(val message: String) : Outcome
    }

    private suspend fun connectOnce(): Outcome {
        val addrs = candidates(platform, mac.macId, mac.port, mac.hosts, mac.lastGood)
        var reason = "Mac not found. Is DockAssist running on it, on the same network?"
        for (addr in addrs) {
            val s = runCatching { openSession(client, addr) }.getOrNull() ?: continue
            try {
                s.sendMsg(HelloMsg(mac.token, platform.deviceId, PROTOCOL_VERSION, platform.appVersion))
                when (val first = s.nextMessage(CONNECT_MS)) {
                    is WelcomeMsg -> {
                        if (mac.lastGood != addr || mac.name != first.mac.name) {
                            mac = mac.copy(lastGood = addr, name = first.mac.name, model = first.mac.model)
                            onPairingChanged(mac)
                        }
                        session = s
                        onWelcome(first)
                        s.sendMsg(SubscribeMsg(topics))
                        _state.value = ConnState.Online(addr)
                        receiveUntilSilent(s)
                        return Outcome.WasOnline
                    }
                    is ErrorMsg -> {
                        if (first.code == "unauthorized" || first.code == "proto") return Outcome.Rejected(first.message)
                        reason = first.message
                    }
                    else -> reason = "The Mac at $addr did not answer."
                }
            } catch (e: RejectedException) {
                return Outcome.Rejected(e.message ?: "This phone is not paired with the Mac any more.")
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                reason = e.message ?: "Connection failed."
            } finally {
                if (session === s) session = null
                runCatching { s.close() }
                pending.values.forEach { it.complete(AckMsg(0, false, error = "Connection lost.")) }
                pending.clear()
            }
        }
        return Outcome.Failed(reason)
    }

    private suspend fun receiveUntilSilent(s: DefaultClientWebSocketSession) {
        while (true) {
            val m = s.nextMessage(WATCHDOG_MS) ?: return
            when (m) {
                is AckMsg -> pending.remove(m.req)?.complete(m)
                is SessionDetailMsg -> pending.remove(m.req)?.complete(m)
                is ErrorMsg -> {
                    val req = m.req
                    if (req != null) pending.remove(req)?.complete(m)
                    else if (m.code == "unauthorized") { throw RejectedException(m.message) }
                }
                is WelcomeMsg -> onWelcome(m)
                else -> {}
            }
            onMessage(m)
        }
    }

    private class RejectedException(message: String) : Exception(message)
}
