package dev.matjeschk.hyprlink

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Bundle
import android.util.Size
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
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

    /** The font of the app itself, which Flutter keeps in its assets. */
    private val appFont: Typeface? by lazy {
        runCatching { Typeface.createFromAsset(assets, "flutter_assets/assets/fonts/GoogleSansFlex.ttf") }.getOrNull()
    }

    private fun TextView.style(size: Float, weight: Int, ink: Int) {
        textSize = size
        setTextColor(ink)
        appFont?.let { typeface = it }
        fontVariationSettings = "'wght' $weight, 'opsz' ${size.toInt().coerceIn(12, 36)}"
    }

    private fun shape(fill: Int, radius: Int) = GradientDrawable().apply {
        setColor(fill)
        cornerRadius = dp(radius).toFloat()
    }

    private fun buildUi(): View {
        val root = FrameLayout(this).apply { setBackgroundColor(SURFACE) }

        previewView = PreviewView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
        root.addView(previewView)

        // Where the code belongs
        val frameSize = dp(248)
        root.addView(
            View(this).apply {
                layoutParams = FrameLayout.LayoutParams(frameSize, frameSize, Gravity.CENTER).apply { bottomMargin = dp(90) }
                background = shape(Color.TRANSPARENT, 40).apply { setStroke(dp(4), PRIMARY) }
            },
        )

        val sheet = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = GradientDrawable().apply {
                setColor(SHEET)
                val r = dp(32).toFloat()
                cornerRadii = floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f)
            }
            setPadding(dp(22), dp(26), dp(22), dp(20))
            // Keep the button clear of the gesture bar.
            setOnApplyWindowInsetsListener { v, insets ->
                val bar = insets.getInsets(WindowInsets.Type.systemBars()).bottom
                v.setPadding(dp(22), dp(26), dp(22), dp(20) + bar)
                insets
            }
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            )
        }
        sheet.addView(
            TextView(this).apply {
                text = "Scan the QR code"
                style(24f, 600, INK)
            },
        )
        sheet.addView(
            TextView(this).apply {
                text = "Open HyprLink on the PC and choose \"Show QR code\"."
                style(16f, 400, INK_SOFT)
                setPadding(0, dp(6), 0, dp(18))
            },
        )
        sheet.addView(
            Button(this).apply {
                text = "Cancel"
                isAllCaps = false
                stateListAnimator = null
                style(16f, 550, BUTTON_INK)
                background = RippleDrawable(ColorStateList.valueOf(0x33FFFFFF), shape(BUTTON, 27), null)
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(54))
                setOnClickListener {
                    setResult(RESULT_CANCELED)
                    finish()
                }
            },
        )
        root.addView(sheet)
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
            setResult(RESULT_CANCELED, Intent().putExtra(EXTRA_ERROR, "HyprLink needs the camera to scan the code."))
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

        // The default palette of the app (lib/theme/hypr_theme.dart), dark because the camera picture is behind it.
        private val SURFACE = Color.parseColor("#131318")
        private val SHEET = Color.parseColor("#1F1F25")
        private val PRIMARY = Color.parseColor("#C2C1FF")
        private val INK = Color.parseColor("#E4E1E9")
        private val INK_SOFT = Color.parseColor("#C8C5D0")
        private val BUTTON = Color.parseColor("#454559")
        private val BUTTON_INK = Color.parseColor("#E2E0F9")
        const val EXTRA_ERROR = "error"
        private const val REQ_CAMERA = 9101
    }
}
