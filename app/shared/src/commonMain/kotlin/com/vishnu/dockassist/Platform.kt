package com.vishnu.dockassist

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import com.vishnu.dockassist.protocol.DeviceInfo
import io.ktor.client.HttpClient

/** Small secrets (the pairing, the device ID): Keychain on iOS, Keystore-encrypted prefs on Android. */
interface SecureStore {
    fun get(key: String): String?
    fun set(key: String, value: String?)
}

/** Bonjour lookup of `_dockassist._tcp`: calls back with `host:port` strings for the Mac with this ID. */
interface Discovery {
    fun find(macId: String, timeoutMs: Long, callback: (List<String>) -> Unit)
}

/** Opens the camera to scan a pairing QR code; null when cancelled. */
interface QrScanner {
    val available: Boolean
    fun scan(callback: (String?) -> Unit)
}

interface ScreenControl {
    fun keepAwake(on: Boolean)
}

/** Plain preferences for widget state (notes, checklists, timers): SharedPreferences / NSUserDefaults. */
interface Prefs {
    fun get(key: String): String?
    fun set(key: String, value: String?)
}

data class PhoneBattery(val pct: Int, val charging: Boolean, val tempC: Double?)

/** Everything else the phone itself does. */
interface Device {
    fun battery(): PhoneBattery?
    /** tick, double, firm, long, success, warning */
    fun haptic(kind: String)
    /** Wake-on-LAN magic packet to [mac] (aa:bb:cc:dd:ee:ff), broadcast on the local network. */
    fun wake(mac: String)
    fun openUrl(url: String)
    /** Extra `host:port` candidates for the Mac (USB: adb reverse on Android, the usbmuxd relay on iOS). */
    fun usbHosts(port: Int): List<String>
    /** IANA time zone of the phone, e.g. Europe/Berlin. */
    val timeZone: String
    /** BCP-47 language of the phone, e.g. de-DE. */
    val language: String
}

/** What each platform hands the shared app. */
class PlatformServices(
    val platform: String,
    val deviceName: String,
    val model: String,
    val osVersion: String,
    val appVersion: String,
    val store: SecureStore,
    val discovery: Discovery,
    val scanner: QrScanner,
    val screen: ScreenControl,
    val prefs: Prefs,
    val device: Device,
) {
    /** A random ID for this phone, made once and kept in secure storage. */
    val deviceId: String by lazy {
        store.get(KEY_DEVICE_ID) ?: ("d-" + randomHex(8)).also { store.set(KEY_DEVICE_ID, it) }
    }

    val info: DeviceInfo
        get() = DeviceInfo(deviceId, deviceName, model, platform, osVersion, appVersion)

    companion object {
        const val KEY_DEVICE_ID = "deviceId"
        const val KEY_PAIRING = "pairing"
    }
}

/** An HttpClient (with WebSockets) that accepts only the server certificate whose SHA-256 is [pinSha256Hex]. */
expect fun pinnedHttpClient(pinSha256Hex: String): HttpClient

/** Decodes PNG / JPEG bytes. */
expect fun decodeImage(bytes: ByteArray): ImageBitmap?

/** A normal HTTPS client for public APIs (weather, rates, feeds) fetched by the phone itself. */
expect fun publicHttpClient(): HttpClient

fun randomHex(bytes: Int): String {
    val r = kotlin.random.Random.Default
    return (0 until bytes).joinToString("") { r.nextInt(256).toString(16).padStart(2, '0') }
}

/**
 * A web view for Custom HTML and the Home Assistant dashboard. Pages get `window.dockassist`: `.data` (live values),
 * `.on(fn)`, `.run(keyId[, number])` and `.goto(page)`; calls arrive in [onMessage] as JSON.
 */
@Composable
expect fun WebBox(url: String?, html: String?, modifier: Modifier, data: String, onMessage: (String) -> Unit)

/** The bridge script, with the platform's way to post a message. */
fun bridgeScript(post: String): String = """
window.dockassist = { data: {}, _fns: [],
  on: function (f) { this._fns.push(f); try { f(this.data) } catch (e) {} },
  _update: function (d) { this.data = d; this._fns.forEach(function (f) { try { f(d) } catch (e) {} }) },
  run: function (id, v) { $post(JSON.stringify({ op: 'run', id: id, value: v })) },
  goto: function (p) { $post(JSON.stringify({ op: 'goto', page: p })) } };
"""

fun wrapHtml(html: String, post: String): String =
    "<!doctype html><html><head><meta name='viewport' content='width=device-width,initial-scale=1'>" +
        "<style>html,body{margin:0;background:transparent;color:#E8EAED;font-family:-apple-system,Roboto,sans-serif}</style>" +
        "<script>${bridgeScript(post)}</script></head><body>$html</body></html>"
