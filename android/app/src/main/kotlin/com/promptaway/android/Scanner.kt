package com.promptaway.android

import android.util.Size
import androidx.camera.compose.CameraXViewfinder
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.SurfaceRequest
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.lifecycle.awaitInstance
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.zxing.BinaryBitmap
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import java.util.concurrent.Executors
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.awaitCancellation

/** A small viewfinder that reads QR codes. The camera is on only while this is on screen. */
@Composable
fun Scanner(onCode: (String) -> Unit, onProblem: () -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val found by rememberUpdatedState(onCode)
    val failed by rememberUpdatedState(onProblem)
    var surface by remember { mutableStateOf<SurfaceRequest?>(null) }

    LaunchedEffect(owner) {
        val reading = Executors.newSingleThreadExecutor()
        val main = context.mainExecutor
        var camera: ProcessCameraProvider? = null
        try {
            camera = ProcessCameraProvider.awaitInstance(context)
            val preview = Preview.Builder().build().apply { setSurfaceProvider { surface = it } }
            // Enough detail to read a code on a laptop screen, and only the newest frame is ever looked at.
            val size = ResolutionSelector.Builder().setResolutionStrategy(ResolutionStrategy(Size(1280, 960), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER)).build()
            val frames = ImageAnalysis.Builder().setResolutionSelector(size).setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
            frames.setAnalyzer(reading) { frame -> frame.use(::readCode)?.let { text -> main.execute { found(text) } } }
            val lens = if (camera.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)) CameraSelector.DEFAULT_BACK_CAMERA else CameraSelector.DEFAULT_FRONT_CAMERA
            camera.unbindAll()
            camera.bindToLifecycle(owner, lens, preview, frames)
            awaitCancellation()
        } catch (stop: CancellationException) {
            throw stop
        } catch (_: Exception) {
            failed()
        } finally {
            camera?.unbindAll()
            reading.shutdown()
        }
    }

    Box(modifier.fillMaxWidth().height(300.dp).clip(RoundedCornerShape(28.dp)).background(palette.panel).semantics { contentDescription = "Camera view" }, Alignment.Center) {
        surface?.let { CameraXViewfinder(it, Modifier.fillMaxSize()) }
        Box(Modifier.size(196.dp).border(3.dp, palette.lamp, RoundedCornerShape(26.dp)))
    }
}

private fun readCode(frame: ImageProxy): String? {
    val plane = frame.planes[0]
    val light = ByteArray(plane.rowStride * frame.height)
    plane.buffer.apply { rewind(); get(light, 0, minOf(remaining(), light.size)) }
    return decodeQr(light, plane.rowStride, frame.width, frame.height)
}

/** [light] is brightness only, one byte per pixel. */
internal fun decodeQr(light: ByteArray, stride: Int, width: Int, height: Int): String? = try {
    QRCodeReader().decode(BinaryBitmap(HybridBinarizer(PlanarYUVLuminanceSource(light, stride, height, 0, 0, width, height, false)))).text
} catch (_: ReaderException) {
    null
}
