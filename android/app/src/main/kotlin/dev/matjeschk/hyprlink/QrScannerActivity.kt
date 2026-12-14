package dev.matjeschk.hyprlink

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.util.Size
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.GlobalHistogramBinarizer
import com.google.zxing.common.HybridBinarizer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 100% FLOSS native QR scanner using AndroidX CameraX + Apache-2.0 ZXing core.
 * Zero Google Play Services / MLKit dependencies.
 */
class QrScannerActivity : Activity(), LifecycleOwner {
    private val lifecycleRegistry = LifecycleRegistry(this)
    private val analyzerExecutor = Executors.newSingleThreadExecutor()
    private val handled = AtomicBoolean(false)
    private lateinit var previewView: PreviewView
    private var cameraProvider: ProcessCameraProvider? = null

    private val reader = MultiFormatReader().apply {
        setHints(
            mapOf(
                DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE),
                DecodeHintType.TRY_HARDER to true,
            ),
        )
    }

    override val lifecycle: Lifecycle
        get() = lifecycleRegistry

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        lifecycleRegistry.currentState = Lifecycle.State.CREATED
        setContentView(buildUi())

        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            startCamera()
        } else {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.CAMERA), REQ_CAMERA)
        }
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    private fun buildUi(): View {
        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.parseColor("#101216"))
        }

        previewView = PreviewView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
        root.addView(previewView)

        // Centered viewfinder frame
        val frameSize = dp(248)
        val reticle = View(this).apply {
            layoutParams = FrameLayout.LayoutParams(frameSize, frameSize, Gravity.CENTER)
            background = GradientDrawable().apply {
                setColor(Color.TRANSPARENT)
                setStroke(dp(3), Color.parseColor("#7AA2F7"))
                cornerRadius = dp(20).toFloat()
            }
        }
        root.addView(reticle)

        // Bottom hint + Cancel button
        val overlay = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(24), dp(20), dp(24), dp(42))
            setBackgroundColor(Color.parseColor("#CC101216"))
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            )
        }

        val title = TextView(this).apply {
            text = "Scan HyprLink QR Code"
            setTextColor(Color.parseColor("#F2F4F8"))
            textSize = 17f
            gravity = Gravity.CENTER
        }
        val sub = TextView(this).apply {
            text = "Open HyprLink on your PC and click Pair Phone"
            setTextColor(Color.parseColor("#9BA4B5"))
            textSize = 13f
            gravity = Gravity.CENTER
            setPadding(0, dp(4), 0, dp(16))
        }
        val cancelBtn = Button(this).apply {
            text = "Cancel"
            setTextColor(Color.parseColor("#F2F4F8"))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#222731"))
                cornerRadius = dp(12).toFloat()
            }
            setPadding(dp(24), dp(10), dp(24), dp(10))
            setOnClickListener {
                setResult(RESULT_CANCELED)
                finish()
            }
        }
        overlay.addView(title)
        overlay.addView(sub)
        overlay.addView(cancelBtn)
        root.addView(overlay)
        return root
    }

    override fun onStart() {
        super.onStart()
        lifecycleRegistry.currentState = Lifecycle.State.STARTED
    }

    override fun onResume() {
        super.onResume()
        lifecycleRegistry.currentState = Lifecycle.State.RESUMED
    }

    override fun onPause() {
        lifecycleRegistry.currentState = Lifecycle.State.STARTED
        super.onPause()
    }

    override fun onStop() {
        lifecycleRegistry.currentState = Lifecycle.State.CREATED
        super.onStop()
    }

    override fun onDestroy() {
        lifecycleRegistry.currentState = Lifecycle.State.DESTROYED
        runCatching { cameraProvider?.unbindAll() }
        analyzerExecutor.shutdownNow()
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_CAMERA && grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            startCamera()
        } else {
            setResult(RESULT_CANCELED, Intent().putExtra(EXTRA_ERROR, "Camera permission denied"))
            finish()
        }
    }

    @Suppress("DEPRECATION")
    private fun startCamera() {
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            try {
                val provider = future.get()
                cameraProvider = provider
                val preview = Preview.Builder().build().also {
                    it.setSurfaceProvider(previewView.surfaceProvider)
                }
                val analysis = ImageAnalysis.Builder()
                    .setTargetResolution(Size(1280, 720))
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .build()
                    .also { it.setAnalyzer(analyzerExecutor, ::analyzeImage) }
                provider.unbindAll()
                provider.bindToLifecycle(this, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis)
            } catch (e: Exception) {
                setResult(RESULT_CANCELED, Intent().putExtra(EXTRA_ERROR, e.message ?: "Camera error"))
                finish()
            }
        }, ContextCompat.getMainExecutor(this))
    }

    private fun analyzeImage(proxy: ImageProxy) {
        if (handled.get()) {
            proxy.close()
            return
        }
        try {
            val plane = proxy.planes.firstOrNull() ?: return
            val buf = plane.buffer
            val data = ByteArray(buf.remaining())
            buf.get(data)
            val rowStride = plane.rowStride
            val width = proxy.width
            val height = proxy.height
            // Pack Y plane tightly if rowStride > width
            val yBytes = if (rowStride == width) {
                data
            } else {
                ByteArray(width * height).also { dst ->
                    for (r in 0 until height) {
                        val srcOff = r * rowStride
                        val copyLen = minOf(width, data.size - srcOff)
                        if (copyLen > 0) System.arraycopy(data, srcOff, dst, r * width, copyLen)
                    }
                }
            }
            val source = PlanarYUVLuminanceSource(yBytes, width, height, 0, 0, width, height, false)
            val decoded = try {
                reader.decodeWithState(BinaryBitmap(HybridBinarizer(source))).text
            } catch (_: Exception) {
                reader.reset()
                reader.decodeWithState(BinaryBitmap(GlobalHistogramBinarizer(source))).text
            }
            if (decoded.startsWith("hyprlink://") && handled.compareAndSet(false, true)) {
                runOnUiThread {
                    setResult(RESULT_OK, Intent().putExtra(EXTRA_QR_TEXT, decoded))
                    finish()
                }
            }
        } catch (_: Exception) {
            // No QR code in this frame — continue scanning
        } finally {
            reader.reset()
            proxy.close()
        }
    }

    companion object {
        const val EXTRA_QR_TEXT = "qr_text"
        const val EXTRA_ERROR = "error"
        private const val REQ_CAMERA = 9101
    }
}
