package com.vishnu.dockassist.net

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.vishnu.dockassist.publicHttpClient
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.client.statement.bodyAsBytes
import io.ktor.client.statement.bodyAsText
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlin.time.Clock

/** Public HTTPS APIs the phone calls itself (no keys): Open-Meteo, Frankfurter, CoinGecko, HN, LRCLIB, Stooq. */
object PublicHttp {
    private val client by lazy { publicHttpClient() }
    private val defaultHeaders = mapOf("User-Agent" to "DockAssist (desk panel)")

    suspend fun text(url: String): String? = runCatching {
        val r = client.get(url) { defaultHeaders.forEach { (k, v) -> header(k, v) } }
        if (r.status.value in 200..299) r.bodyAsText() else null
    }.getOrNull()

    suspend fun json(url: String): JsonElement? = text(url)?.let { runCatching { Json.parseToJsonElement(it) }.getOrNull() }

    suspend fun bytes(url: String): ByteArray? = runCatching {
        val r = client.get(url) { defaultHeaders.forEach { (k, v) -> header(k, v) } }
        if (r.status.value in 200..299) r.bodyAsBytes() else null
    }.getOrNull()
}

/** Results shared by every widget that asks for the same key, kept when offline. */
object FetchCache {
    private class Entry(val at: Long, val value: Any?)
    private val map = mutableMapOf<String, Entry>()
    private val locks = mutableMapOf<String, Mutex>()

    @Suppress("UNCHECKED_CAST")
    fun <T> peek(key: String): T? = map[key]?.value as T?

    @Suppress("UNCHECKED_CAST")
    suspend fun <T> get(key: String, maxAgeMs: Long, fetch: suspend () -> T?): T? {
        val lock = locks.getOrPut(key) { Mutex() }
        return lock.withLock {
            val now = Clock.System.now().toEpochMilliseconds()
            val e = map[key]
            if (e != null && now - e.at < maxAgeMs) return@withLock e.value as T?
            val fresh = fetch()
            // Keep the last good value when a refresh fails.
            if (fresh != null || e == null) map[key] = Entry(now, fresh ?: e?.value)
            (fresh ?: e?.value) as T?
        }
    }
}

/** A value fetched now and every [everyMs], shared through [FetchCache]. */
@Composable
fun <T> rememberFetched(key: String, everyMs: Long, fetch: suspend () -> T?): T? {
    var value by remember(key) { mutableStateOf(FetchCache.peek<T>(key)) }
    LaunchedEffect(key) {
        while (true) {
            value = FetchCache.get(key, everyMs, fetch) ?: value
            delay(everyMs.coerceAtLeast(5_000))
        }
    }
    return value
}
