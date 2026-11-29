package com.vishnu.dockassist

import androidx.compose.ui.window.ComposeUIViewController
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.ui.DockAssistApp
import kotlinx.coroutines.MainScope
import platform.UIKit.UIViewController

/** What the Swift app holds: the shared state, its Compose view, and hooks for system events. */
class IosAppHost(services: PlatformServices) {
    private val state = AppState(services, MainScope())

    fun makeViewController(): UIViewController = ComposeUIViewController { DockAssistApp(state) }

    /** A `dockassist://pair?…` link opened from another app. */
    fun openLink(url: String) {
        if (url.startsWith("dockassist://pair")) state.incomingLink.value = url
    }

    /** The app came to the front or the network changed: reconnect now. */
    fun retry() { state.retry() }
}
