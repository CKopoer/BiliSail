package dev.bilisail.bilisail

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Rational
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/** The activity keeps its existing Flutter surface and MediaSession. */
class PictureInPictureHandler(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "bilisail/picture_in_picture")
    private val handler = Handler(Looper.getMainLooper())
    private var request: Int? = null
    private var pending: MethodChannel.Result? = null
    private var leaving = false
    private var resumed = false
    private var stopped = false
    private val supported: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "isSupported" -> result.success(supported)
                "enter" -> {
                    val token = call.argument<Int>("request")
                    if (!supported || Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                        token == null || request != null || activity.isFinishing || !resumed
                    ) {
                        result.success(false)
                    } else {
                        leaving = false
                        request = token
                        pending = result
                        val ratio = (call.argument<Number>("aspectRatio")?.toDouble() ?: (16.0 / 9))
                            .coerceIn(1.0 / 2.39, 2.39)
                        try {
                            val params = PictureInPictureParams.Builder()
                                .setAspectRatio(Rational((ratio * 10000).roundToInt(), 10000))
                            // Dart has published a clean, aspect-fitted fullscreen surface.
                            val source = Rect()
                            if (activity.window.decorView.getGlobalVisibleRect(source)) {
                                val dx = ((source.width() - source.height() * ratio) / 2).roundToInt()
                                val dy = ((source.height() - source.width() / ratio) / 2).roundToInt()
                                source.inset(dx.coerceAtLeast(0), dy.coerceAtLeast(0))
                                if (!source.isEmpty) params.setSourceRectHint(source)
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                params.setSeamlessResizeEnabled(true)
                            }
                            if (!activity.enterPictureInPictureMode(params.build())) {
                                confirm(false)
                            } else if (pending != null) {
                                // Some OEMs acknowledge the call but never send a mode event.
                                handler.postDelayed({
                                    if (request == token) confirm(activity.isInPictureInPictureMode)
                                }, 2500)
                            }
                        } catch (_: RuntimeException) {
                            confirm(false)
                        }
                    }
                }
                "stop" -> {
                    if (call.argument<Int>("request") == request) reset()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun confirm(active: Boolean) {
        val reply = pending ?: return
        pending = null
        handler.removeCallbacksAndMessages(null)
        if (!active) request = null
        reply.success(active)
    }

    fun changed(active: Boolean) {
        if (request == null) return
        confirm(active)
        leaving = !active
        resolveExit()
    }

    // The mode callback may arrive before or after the lifecycle callback.
    // Paused alone is ambiguous while the activity is still in PiP.
    fun visibility(resumed: Boolean, stopped: Boolean = false) {
        this.resumed = resumed
        this.stopped = stopped
        if ((stopped || resumed) && request != null && pending == null &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !activity.isInPictureInPictureMode
        ) {
            leaving = true
        }
        resolveExit()
    }

    private fun resolveExit() {
        val token = request ?: return
        if (!leaving || (!resumed && !stopped)) return
        reset()
        channel.invokeMethod(if (stopped) "closed" else "restore", mapOf("request" to token))
    }

    private fun reset() {
        confirm(false)
        request = null
        leaving = false
    }

    fun close() {
        reset()
        channel.setMethodCallHandler(null)
    }
}
