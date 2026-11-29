package com.vishnu.dockassist

import android.app.Activity
import android.app.Application
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.ui.DockAssistApp
import kotlinx.coroutines.MainScope
import java.lang.ref.WeakReference

class DockAssistApplication : Application() {
    var current: WeakReference<Activity>? = null
    lateinit var state: AppState
        private set

    override fun onCreate() {
        super.onCreate()
        val services = PlatformServices(
            platform = "android",
            deviceName = deviceName(this),
            model = "${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL}",
            osVersion = Build.VERSION.RELEASE ?: Build.VERSION.SDK_INT.toString(),
            appVersion = packageManager.getPackageInfo(packageName, 0).versionName ?: "0",
            store = KeystoreStore(this),
            discovery = NsdDiscovery(this),
            scanner = CameraScanner { current?.get() },
            screen = WindowScreen { current?.get() },
            prefs = SharedPrefs(this),
            device = AndroidDevice(this) { current?.get() },
        )
        state = AppState(services, MainScope())
        // Reconnect as soon as a network comes back instead of waiting out the backoff.
        if (Build.VERSION.SDK_INT >= 24) {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) { mainExecutor().execute { state.retry() } }
            })
        }
    }

    private fun mainExecutor() = java.util.concurrent.Executor { android.os.Handler(mainLooper).post(it) }
}

class MainActivity : ComponentActivity() {
    private val app get() = application as DockAssistApplication

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        app.current = WeakReference(this)
        takeLink(intent)
        setContent { DockAssistApp(app.state) }
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        takeLink(intent)
    }

    private fun takeLink(intent: android.content.Intent?) {
        val uri = intent?.data?.toString() ?: return
        if (uri.startsWith("dockassist://pair")) app.state.incomingLink.value = uri
    }

    /** The volume keys flip pages (when the panel settings allow it). */
    override fun onKeyDown(keyCode: Int, event: android.view.KeyEvent?): Boolean {
        val on = app.state.layout.value?.settings?.get("volkeys") != "0" && app.state.pairing.value != null
        if (on && (keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP || keyCode == android.view.KeyEvent.KEYCODE_VOLUME_DOWN)) {
            app.state.pageSteps.tryEmit(if (keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP) -1 else 1)
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onResume() {
        super.onResume()
        app.current = WeakReference(this)
        hideSystemBars()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideSystemBars()
    }

    /** Full screen; a swipe from the edge shows the bars for a moment. */
    private fun hideSystemBars() {
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.let {
                it.hide(WindowInsets.Type.systemBars())
                it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = (View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_FULLSCREEN
                or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN)
        }
    }
}
