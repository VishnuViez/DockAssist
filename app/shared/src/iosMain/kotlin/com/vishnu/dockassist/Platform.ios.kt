package com.vishnu.dockassist

import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.toComposeImageBitmap
import io.ktor.client.HttpClient
import io.ktor.client.engine.darwin.Darwin
import io.ktor.client.plugins.websocket.WebSockets
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.UByteVar
import kotlinx.cinterop.allocArray
import kotlinx.cinterop.convert
import kotlinx.cinterop.get
import kotlinx.cinterop.memScoped
import kotlinx.cinterop.reinterpret
import org.jetbrains.skia.Image
import platform.CoreCrypto.CC_SHA256
import platform.CoreCrypto.CC_SHA256_DIGEST_LENGTH
import platform.CoreFoundation.CFArrayGetCount
import platform.CoreFoundation.CFArrayGetValueAtIndex
import platform.CoreFoundation.CFDataGetBytePtr
import platform.CoreFoundation.CFDataGetLength
import platform.CoreFoundation.CFRelease
import platform.Foundation.NSURLAuthenticationMethodServerTrust
import platform.Foundation.NSURLCredential
import platform.Foundation.NSURLSessionAuthChallengeCancelAuthenticationChallenge
import platform.Foundation.NSURLSessionAuthChallengePerformDefaultHandling
import platform.Foundation.NSURLSessionAuthChallengeUseCredential
import platform.Foundation.credentialForTrust
import platform.Foundation.serverTrust
import platform.Security.SecCertificateCopyData
import platform.Security.SecCertificateRef
import platform.Security.SecTrustCopyCertificateChain
import platform.Security.SecTrustRef

@OptIn(ExperimentalForeignApi::class)
private fun leafSha256(trust: SecTrustRef): String? {
    val chain = SecTrustCopyCertificateChain(trust) ?: return null
    try {
        if (CFArrayGetCount(chain) < 1) return null
        val leaf: SecCertificateRef = CFArrayGetValueAtIndex(chain, 0)?.reinterpret() ?: return null
        val data = SecCertificateCopyData(leaf) ?: return null
        try {
            val len = CFDataGetLength(data).toInt()
            val ptr = CFDataGetBytePtr(data) ?: return null
            return memScoped {
                val out = allocArray<UByteVar>(CC_SHA256_DIGEST_LENGTH)
                CC_SHA256(ptr, len.convert(), out)
                (0 until CC_SHA256_DIGEST_LENGTH).joinToString("") { out[it].toInt().toString(16).padStart(2, '0') }
            }
        } finally {
            CFRelease(data)
        }
    } finally {
        CFRelease(chain)
    }
}

@OptIn(ExperimentalForeignApi::class)
actual fun pinnedHttpClient(pinSha256Hex: String): HttpClient = HttpClient(Darwin) {
    install(WebSockets) { pingIntervalMillis = 10_000 }
    engine {
        configureRequest { setTimeoutInterval(5.0) }
        handleChallenge { _, _, challenge, completion ->
            val space = challenge.protectionSpace
            if (space.authenticationMethod != NSURLAuthenticationMethodServerTrust) {
                completion(NSURLSessionAuthChallengePerformDefaultHandling, null)
                return@handleChallenge
            }
            val trust = space.serverTrust
            // Accept exactly the pinned certificate; never fall back to the system trust store.
            if (trust != null && leafSha256(trust).equals(pinSha256Hex, ignoreCase = true)) {
                completion(NSURLSessionAuthChallengeUseCredential, NSURLCredential.credentialForTrust(trust))
            } else {
                completion(NSURLSessionAuthChallengeCancelAuthenticationChallenge, null)
            }
        }
    }
}

actual fun decodeImage(bytes: ByteArray): ImageBitmap? =
    runCatching { Image.makeFromEncoded(bytes).toComposeImageBitmap() }.getOrNull()

actual fun publicHttpClient(): HttpClient = HttpClient(Darwin) {
    engine { configureRequest { setTimeoutInterval(20.0) } }
}
