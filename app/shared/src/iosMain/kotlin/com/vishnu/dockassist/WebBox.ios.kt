package com.vishnu.dockassist

import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.UIKitView
import kotlinx.cinterop.ExperimentalForeignApi
import platform.CoreGraphics.CGRectZero
import platform.Foundation.NSURL
import platform.Foundation.NSURLRequest
import platform.UIKit.UIColor
import platform.WebKit.WKScriptMessage
import platform.WebKit.WKScriptMessageHandlerProtocol
import platform.WebKit.WKUserContentController
import platform.WebKit.WKUserScript
import platform.WebKit.WKUserScriptInjectionTime
import platform.WebKit.WKWebView
import platform.WebKit.WKWebViewConfiguration
import platform.darwin.NSObject

private class BridgeHandler(var onMessage: (String) -> Unit) : NSObject(), WKScriptMessageHandlerProtocol {
    override fun userContentController(userContentController: WKUserContentController, didReceiveScriptMessage: WKScriptMessage) {
        (didReceiveScriptMessage.body as? String)?.let(onMessage)
    }
}

private class Loaded(var url: String? = null, var html: String? = null)

private const val POST = "window.webkit.messageHandlers.dockassist.postMessage"

@OptIn(ExperimentalForeignApi::class)
@Composable
actual fun WebBox(url: String?, html: String?, modifier: Modifier, data: String, onMessage: (String) -> Unit) {
    val handler = remember { BridgeHandler(onMessage) }
    handler.onMessage = onMessage
    val loaded = remember { Loaded() }
    UIKitView(
        factory = {
            val cfg = WKWebViewConfiguration()
            cfg.userContentController.addScriptMessageHandler(handler, "dockassist")
            // Every page, including ones loaded by address, gets the bridge.
            cfg.userContentController.addUserScript(WKUserScript(bridgeScript(POST),
                WKUserScriptInjectionTime.WKUserScriptInjectionTimeAtDocumentStart, true))
            cfg.allowsInlineMediaPlayback = true
            WKWebView(CGRectZero.let { platform.CoreGraphics.CGRectMake(0.0, 0.0, 10.0, 10.0) }, cfg).apply {
                opaque = false
                backgroundColor = UIColor.clearColor
                scrollView.backgroundColor = UIColor.clearColor
            }
        },
        modifier = modifier,
        update = { w ->
            if (url != null && url != loaded.url) {
                loaded.url = url; loaded.html = null
                NSURL.URLWithString(url)?.let { w.loadRequest(NSURLRequest.requestWithURL(it)) }
            } else if (url == null && html != null && html != loaded.html) {
                loaded.html = html; loaded.url = null
                w.loadHTMLString(wrapHtml(html, POST).replace("<script>${bridgeScript(POST)}</script>", ""), NSURL.URLWithString("https://dockassist.local/"))
            }
            w.evaluateJavaScript("window.dockassist && dockassist._update($data)", null)
        },
    )
}
