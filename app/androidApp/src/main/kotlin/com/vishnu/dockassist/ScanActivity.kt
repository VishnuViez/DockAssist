package com.vishnu.dockassist

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import java.util.concurrent.Executors

/** Camera + ZXing QR scanner (works without Google Play services). */
class ScanActivity : ComponentActivity() {
    companion object {
        /** Set by [CameraScanner] before launching; called once with the text or null. */
        var pending: ((String?) -> Unit)? = null
    }

    private val analysis = Executors.newSingleThreadExecutor()
    private var delivered = false
    private val reader = MultiFormatReader().apply {
        setHints(mapOf(DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE), DecodeHintType.TRY_HARDER to true))
    }

    private val permission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) startCamera() else {
            Toast.makeText(this, "DockAssist needs the camera to scan the QR code. You can paste the link instead.",
                           Toast.LENGTH_LONG).show()
            deliver(null)
        }
    }

    private lateinit var preview: PreviewView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        preview = PreviewView(this)
        setContent {
            Box(Modifier.fillMaxSize().background(Color.Black)) {
                AndroidView({ preview }, Modifier.fillMaxSize())
                Box(Modifier.align(Alignment.Center).size(240.dp).border(3.dp, Color.White.copy(alpha = 0.8f), RoundedCornerShape(24.dp)))
                Text("Point at the QR code on the Mac", color = Color.White, fontSize = 16.sp,
                     modifier = Modifier.align(Alignment.BottomCenter).padding(48.dp))
            }
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) startCamera()
        else permission.launch(Manifest.permission.CAMERA)
    }

    private fun startCamera() {
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            val provider = future.get()
            val p = Preview.Builder().build().also { it.surfaceProvider = preview.surfaceProvider }
            val a = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
            a.setAnalyzer(analysis) { img -> decode(img) }
            runCatching {
                provider.unbindAll()
                provider.bindToLifecycle(this, CameraSelector.DEFAULT_BACK_CAMERA, p, a)
            }.onFailure {
                Toast.makeText(this, "No camera available. Paste the link instead.", Toast.LENGTH_LONG).show()
                deliver(null)
            }
        }, ContextCompat.getMainExecutor(this))
    }

    private fun decode(img: ImageProxy) {
        try {
            val plane = img.planes[0]
            val buf = plane.buffer
            val data = ByteArray(buf.remaining()).also { buf.get(it) }
            val src = PlanarYUVLuminanceSource(data, plane.rowStride, img.height, 0, 0, img.width, img.height, false)
            val text = runCatching { reader.decodeWithState(BinaryBitmap(HybridBinarizer(src))).text }.getOrNull()
            reader.reset()
            if (text != null && text.startsWith("dockassist://")) runOnUiThread { deliver(text) }
        } finally {
            img.close()
        }
    }

    private fun deliver(text: String?) {
        if (delivered) return
        delivered = true
        pending?.invoke(text)
        pending = null
        finish()
    }

    override fun onDestroy() {
        super.onDestroy()
        analysis.shutdown()
        if (!delivered) { pending?.invoke(null); pending = null }
    }
}
