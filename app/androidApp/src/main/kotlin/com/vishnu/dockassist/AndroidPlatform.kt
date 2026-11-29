package com.vishnu.dockassist

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.view.WindowManager
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Values encrypted with an AES-GCM key that never leaves the Android Keystore. */
class KeystoreStore(context: Context) : SecureStore {
    private val prefs = context.getSharedPreferences("dockassist.secure", Context.MODE_PRIVATE)
    private val alias = "dockassist.store"

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(alias, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build())
        return gen.generateKey()
    }

    override fun get(key: String): String? {
        val raw = prefs.getString(key, null) ?: return null
        return runCatching {
            val bytes = Base64.decode(raw, Base64.NO_WRAP)
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
            String(c.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8)
        }.getOrNull()
    }

    override fun set(key: String, value: String?) {
        if (value == null) { prefs.edit().remove(key).apply(); return }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key())
        val out = c.iv + c.doFinal(value.toByteArray(Charsets.UTF_8))
        prefs.edit().putString(key, Base64.encodeToString(out, Base64.NO_WRAP)).apply()
    }
}

/** Bonjour through NsdManager. Resolves one service at a time (older Androids allow no more). */
class NsdDiscovery(context: Context) : Discovery {
    private val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val main = Handler(Looper.getMainLooper())

    override fun find(macId: String, timeoutMs: Long, callback: (List<String>) -> Unit) {
        val found = mutableListOf<String>()
        val queue = ArrayDeque<NsdServiceInfo>()
        var resolving = false
        var done = false
        lateinit var listener: NsdManager.DiscoveryListener

        fun finish() {
            if (done) return
            done = true
            runCatching { nsd.stopServiceDiscovery(listener) }
            callback(found.toList())
        }

        fun resolveNext() {
            if (done || resolving) return
            val info = queue.removeFirstOrNull() ?: return
            resolving = true
            @Suppress("DEPRECATION")
            nsd.resolveService(info, object : NsdManager.ResolveListener {
                override fun onResolveFailed(s: NsdServiceInfo, code: Int) { main.post { resolving = false; resolveNext() } }
                override fun onServiceResolved(s: NsdServiceInfo) {
                    main.post {
                        resolving = false
                        val id = s.attributes["id"]?.let { String(it, Charsets.UTF_8) }
                        @Suppress("DEPRECATION")
                        val host = s.host?.hostAddress
                        if (host != null && !host.contains(':') && (id == null || id == macId)) {
                            found += "$host:${s.port}"
                            if (id == macId) { finish(); return@post }
                        }
                        resolveNext()
                    }
                }
            })
        }

        listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStartDiscoveryFailed(type: String, code: Int) { main.post { finish() } }
            override fun onStopDiscoveryFailed(type: String, code: Int) {}
            override fun onServiceLost(info: NsdServiceInfo) {}
            override fun onServiceFound(info: NsdServiceInfo) { main.post { queue.addLast(info); resolveNext() } }
        }
        runCatching { nsd.discoverServices("_dockassist._tcp", NsdManager.PROTOCOL_DNS_SD, listener) }
            .onFailure { callback(emptyList()); return }
        main.postDelayed({ finish() }, timeoutMs)
    }
}

/** Opens [ScanActivity] on top of whatever activity is in front. */
class CameraScanner(private val current: () -> Activity?) : QrScanner {
    override val available: Boolean get() = true

    override fun scan(callback: (String?) -> Unit) {
        val a = current() ?: return callback(null)
        ScanActivity.pending = callback
        a.startActivity(Intent(a, ScanActivity::class.java))
    }
}

class WindowScreen(private val current: () -> Activity?) : ScreenControl {
    override fun keepAwake(on: Boolean) {
        val w = current()?.window ?: return
        if (on) w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else w.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }
}

fun deviceName(context: Context): String =
    (if (Build.VERSION.SDK_INT >= 25) Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) else null)
        ?.takeIf { it.isNotBlank() } ?: Build.MODEL

/** Plain preferences for widget state. */
class SharedPrefs(context: Context) : Prefs {
    private val p = context.getSharedPreferences("dockassist.widgets", Context.MODE_PRIVATE)
    override fun get(key: String): String? = p.getString(key, null)
    override fun set(key: String, value: String?) {
        p.edit().apply { if (value == null) remove(key) else putString(key, value) }.apply()
    }
}

class AndroidDevice(private val context: Context, private val current: () -> Activity?) : Device {
    override fun battery(): PhoneBattery? {
        val i = context.registerReceiver(null, android.content.IntentFilter(Intent.ACTION_BATTERY_CHANGED)) ?: return null
        val level = i.getIntExtra(android.os.BatteryManager.EXTRA_LEVEL, -1)
        val scale = i.getIntExtra(android.os.BatteryManager.EXTRA_SCALE, 100)
        if (level < 0 || scale <= 0) return null
        val status = i.getIntExtra(android.os.BatteryManager.EXTRA_STATUS, -1)
        val charging = status == android.os.BatteryManager.BATTERY_STATUS_CHARGING || status == android.os.BatteryManager.BATTERY_STATUS_FULL
        val temp = i.getIntExtra(android.os.BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE)
        return PhoneBattery(level * 100 / scale, charging, if (temp == Int.MIN_VALUE) null else temp / 10.0)
    }

    override fun haptic(kind: String) {
        val view = current()?.window?.decorView ?: return
        val c = when (kind) {
            "tick" -> android.view.HapticFeedbackConstants.KEYBOARD_TAP
            "double", "firm" -> android.view.HapticFeedbackConstants.VIRTUAL_KEY
            else -> android.view.HapticFeedbackConstants.LONG_PRESS
        }
        view.performHapticFeedback(c)
    }

    override fun wake(mac: String) {
        val bytes = mac.split(':', '-').mapNotNull { it.toIntOrNull(16)?.toByte() }
        if (bytes.size != 6) return
        val packet = ByteArray(6) { 0xFF.toByte() } + List(16) { bytes }.flatten()
        Thread {
            runCatching {
                java.net.DatagramSocket().use { s ->
                    s.broadcast = true
                    for (port in listOf(9, 7)) {
                        s.send(java.net.DatagramPacket(packet, packet.size, java.net.InetAddress.getByName("255.255.255.255"), port))
                    }
                }
            }
        }.start()
    }

    override fun openUrl(url: String) {
        val a = current() ?: return
        runCatching { a.startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url))) }
    }

    /** `adb reverse` (set up by the Mac over USB) makes the Mac reachable at the phone's own loopback. */
    override fun usbHosts(port: Int) = listOf("127.0.0.1:$port")

    override val timeZone: String get() = java.util.TimeZone.getDefault().id
    override val language: String get() = java.util.Locale.getDefault().toLanguageTag()
}
