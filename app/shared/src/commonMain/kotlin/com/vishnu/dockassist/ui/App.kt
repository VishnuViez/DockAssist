package com.vishnu.dockassist.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.runtime.key
import com.vishnu.dockassist.i18n.I18n
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.net.PairLink
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.state.Toast
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun DockAssistApp(state: AppState) {
    val layout by state.layout.collectAsState()
    val settings = layout?.settings.orEmpty()
    val theme = settings["theme"] ?: "dark"
    val lang = settings["lang"]?.takeIf { it.isNotEmpty() } ?: state.platform.device.language
    // Theme and language are plain values read while drawing, so a change redraws everything.
    key(theme, lang) {
        Palette.applyTheme(theme)
        I18n.language = lang
        DockTheme {
            val pairing by state.pairing.collectAsState()
            val adding by state.addingMac.collectAsState()
            val incoming by state.incomingLink.collectAsState()
            Box(Modifier.fillMaxSize().background(Palette.bg)) {
                if (pairing == null || adding || incoming != null) PairingScreen(state) else PanelScreen(state)
                ToastHost(state)
            }
        }
    }
}

@Composable
private fun ToastHost(state: AppState) {
    var toast by remember { mutableStateOf<Toast?>(null) }
    LaunchedEffect(state) {
        state.toasts.collect { t ->
            toast = t
            launch { delay(if (t.error) 5000 else 2500); if (toast == t) toast = null }
        }
    }
    Box(Modifier.fillMaxSize().safeDrawingPadding().padding(16.dp), contentAlignment = Alignment.TopCenter) {
        AnimatedVisibility(toast != null, enter = fadeIn(), exit = fadeOut()) {
            val t = toast ?: return@AnimatedVisibility
            Text(
                t.text, color = Palette.text, fontSize = 14.sp,
                modifier = Modifier.widthIn(max = 520.dp).clip(RoundedCornerShape(14.dp))
                    .background(if (t.error) Palette.red.copy(alpha = 0.25f) else Palette.cardHi)
                    .padding(horizontal = 16.dp, vertical = 10.dp),
            )
        }
    }
}

@Composable
fun PairingScreen(state: AppState) {
    val scope = rememberCoroutineScope()
    var pasted by remember { mutableStateOf("") }
    var pending by remember { mutableStateOf<PairLink?>(null) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val notice by state.pairingMessage.collectAsState()
    val scanner = state.platform.scanner

    fun accept(raw: String?) {
        if (raw == null) return
        val l = PairLink.parse(raw)
        if (l == null) error = t("That is not a DockAssist pairing code.") else { error = null; pending = l }
    }

    val incoming by state.incomingLink.collectAsState()
    LaunchedEffect(incoming) {
        incoming?.let { if (it.isNotEmpty()) accept(it); state.incomingLink.value = null; if (state.pairing.value != null) state.addingMac.value = true }
    }

    Column(
        Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
    ) {
        Column(Modifier.widthIn(max = 480.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text("DockAssist", fontSize = 34.sp, fontWeight = FontWeight.Bold, color = Palette.text)
            Text(t("A desk panel and control deck for your Mac"), color = Palette.dim, fontSize = 16.sp,
                 textAlign = TextAlign.Center)
            Spacer(Modifier.height(28.dp))
            notice?.let {
                Text(it, color = Palette.amber, textAlign = TextAlign.Center, modifier = Modifier.padding(bottom = 16.dp))
            }
            val p = pending
            if (p == null) {
                Text(t("On the Mac, open DockAssist from the menu bar and choose Pair a phone."),
                     color = Palette.text, textAlign = TextAlign.Center)
                Spacer(Modifier.height(20.dp))
                if (scanner.available) {
                    Button(onClick = { scanner.scan { accept(it) } }, modifier = Modifier.fillMaxWidth().height(52.dp)) {
                        Text(t("Scan the QR code"), fontSize = 17.sp)
                    }
                    Spacer(Modifier.height(20.dp))
                    Text(t("or paste the link from the Mac's Copy link button"), color = Palette.dim, fontSize = 13.sp)
                }
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(pasted, { pasted = it }, singleLine = true, modifier = Modifier.fillMaxWidth(),
                                  placeholder = { Text("dockassist://pair?…") })
                Spacer(Modifier.height(8.dp))
                OutlinedButton(onClick = { accept(pasted) }, enabled = pasted.isNotBlank(), modifier = Modifier.fillMaxWidth()) {
                    Text(t("Use this link"))
                }
                if (state.pairing.value != null) {
                    Spacer(Modifier.height(16.dp))
                    OutlinedButton(onClick = { state.addingMac.value = false }) { Text(t("Back to the panel")) }
                }
            } else {
                Text(t("Pair with"), color = Palette.dim)
                Text(p.name, fontSize = 24.sp, fontWeight = FontWeight.SemiBold, color = Palette.text,
                     textAlign = TextAlign.Center)
                Spacer(Modifier.height(20.dp))
                Text(t("Check that the Mac shows this code"), color = Palette.dim)
                Text(p.checkCode, fontSize = 36.sp, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold,
                     color = Palette.text, modifier = Modifier.padding(vertical = 8.dp))
                Spacer(Modifier.height(16.dp))
                if (busy) {
                    CircularProgressIndicator()
                    Text(t("Pairing…"), color = Palette.dim, modifier = Modifier.padding(top = 8.dp))
                } else {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        OutlinedButton(onClick = { pending = null }) { Text(t("Cancel")) }
                        Button(onClick = {
                            busy = true; error = null
                            scope.launch {
                                val e = state.pairWith(p)
                                busy = false
                                if (e != null) { error = e; pending = null } else state.addingMac.value = false
                            }
                        }, colors = ButtonDefaults.buttonColors(containerColor = Palette.green)) {
                            Text(t("It matches, pair"), color = Palette.bg)
                        }
                    }
                }
            }
            error?.let { Text(it, color = Palette.red, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 16.dp)) }
        }
    }
}
