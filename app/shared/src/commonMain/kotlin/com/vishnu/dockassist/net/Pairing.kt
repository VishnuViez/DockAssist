package com.vishnu.dockassist.net

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** The QR payload: `dockassist://pair?v=1&id=…&name=…&fp=…&code=…&port=…&hosts=a,b`. */
data class PairLink(
    val macId: String,
    val name: String,
    /** Lowercase hex SHA-256 of the Mac certificate's DER bytes. */
    val fingerprint: String,
    val code: String,
    val port: Int,
    val hosts: List<String>,
) {
    val checkCode: String get() = checkCode(fingerprint)

    companion object {
        fun parse(raw: String): PairLink? {
            val s = raw.trim()
            val prefix = "dockassist://pair?"
            if (!s.startsWith(prefix)) return null
            val q = s.removePrefix(prefix).split('&').mapNotNull { part ->
                val i = part.indexOf('=')
                if (i <= 0) null else part.substring(0, i) to percentDecode(part.substring(i + 1))
            }.toMap()
            if (q["v"] != "1") return null
            val id = q["id"]?.takeIf { it.isNotEmpty() } ?: return null
            val name = q["name"] ?: return null
            val fp = q["fp"]?.lowercase()?.takeIf { f -> f.length == 64 && f.all { it in "0123456789abcdef" } } ?: return null
            val code = q["code"]?.takeIf { it.isNotEmpty() } ?: return null
            val port = q["port"]?.toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
            val hosts = (q["hosts"] ?: "").split(',').filter { it.isNotEmpty() && HostRules.isAllowed(it) }
            return PairLink(id, name, fp, code, port, hosts)
        }

        private fun percentDecode(s: String): String {
            val out = ArrayList<Byte>(s.length)
            var i = 0
            while (i < s.length) {
                val c = s[i]
                if (c == '%' && i + 2 < s.length) {
                    val b = s.substring(i + 1, i + 3).toIntOrNull(16)
                    if (b != null) { out.add(b.toByte()); i += 3; continue }
                }
                if (c == '+') out.add(' '.code.toByte()) else c.toString().encodeToByteArray().forEach { out.add(it) }
                i++
            }
            return out.toByteArray().decodeToString()
        }
    }
}

/** The 8-character check code shown on both screens, e.g. `A1B2 C3D4`. */
fun checkCode(fingerprint: String): String {
    val p = fingerprint.uppercase().take(8)
    return if (p.length < 8) p else "${p.take(4)} ${p.drop(4)}"
}

object HostRules {
    /** Private IPv4, Tailscale (100.64/10) and loopback only. */
    fun isAllowed(host: String): Boolean {
        val parts = host.split('.')
        if (parts.size != 4) return false
        val n = parts.map { it.toIntOrNull()?.takeIf { v -> v in 0..255 } ?: return false }
        return when {
            n[0] == 10 || n[0] == 127 -> true
            n[0] == 192 && n[1] == 168 -> true
            n[0] == 172 && n[1] in 16..31 -> true
            n[0] == 100 && n[1] in 64..127 -> true
            else -> false
        }
    }
}

/** What the phone remembers about its Mac (kept in the Keychain / Keystore-encrypted storage). */
@Serializable
data class PairedMac(
    val macId: String,
    val name: String,
    val model: String = "",
    val fingerprint: String,
    val token: String,
    val port: Int,
    val hosts: List<String>,
    val lastGood: String? = null,
) {
    fun encode(): String = Json.encodeToString(serializer(), this)

    companion object {
        fun decode(s: String?): PairedMac? = s?.let { runCatching { Json.decodeFromString(serializer(), it) }.getOrNull() }
    }
}

/** Reconnect delays: 1 s doubling to 30 s. */
fun backoffMillis(attempt: Int): Long = minOf(30_000L, 1_000L shl minOf(attempt, 5))
