package com.vishnu.dockassist

import android.annotation.SuppressLint
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView

private class Loaded(var url: String? = null, var html: String? = null, var ready: Boolean = false)

@SuppressLint("SetJavaScriptEnabled")
@Composable
actual fun WebBox(url: String?, html: String?, modifier: Modifier, data: String, onMessage: (String) -> Unit) {
    val loaded = remember { Loaded() }
    val main = remember { Handler(Looper.getMainLooper()) }
    AndroidView(
        factory = { ctx ->
            WebView(ctx).apply {
                setBackgroundColor(Color.TRANSPARENT)
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.mediaPlaybackRequiresUserGesture = false
                addJavascriptInterface(object {
                    @JavascriptInterface fun post(msg: String) { main.post { onMessage(msg) } }
                }, "DockAssistNative")
                webViewClient = object : WebViewClient() {
                    override fun onPageFinished(view: WebView, u: String?) {
                        loaded.ready = true
                        // Pages loaded by address get the bridge after they load.
                        if (loaded.url != null) view.evaluateJavascript(bridgeScript("DockAssistNative.post"), null)
                    }
                }
            }
        },
        modifier = modifier,
        update = { w ->
            if (url != null && url != loaded.url) {
                loaded.url = url; loaded.html = null; loaded.ready = false
                w.loadUrl(url)
            } else if (url == null && html != null && html != loaded.html) {
                loaded.html = html; loaded.url = null; loaded.ready = false
                w.loadDataWithBaseURL("https://dockassist.local/", wrapHtml(html, "DockAssistNative.post"), "text/html", "utf-8", null)
            }
            if (loaded.ready) w.evaluateJavascript("window.dockassist && dockassist._update($data)", null)
        },
    )
}
