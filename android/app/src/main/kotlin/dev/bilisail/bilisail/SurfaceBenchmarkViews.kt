package dev.bilisail.bilisail

import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Test-package only. Use the product HDR host but keep its producer across route changes. */
@RequiresApi(29)
internal class SurfaceBenchmarkViews(
    engine: FlutterEngine,
    private val outputs: MutableMap<Long, HdrVideoSurfaces.Output>,
    private val activity: () -> MainActivity?,
) : AutoCloseable {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "dev.bilisail/surface_benchmark")
    private var current: HdrVideoSurfaces.Output? = null
    private var LayeredVideoHost: LayeredVideoHost? = null

    init {
        channel.setMethodCallHandler { call, result ->
            val output = current
            try {
                when (call.method) {
                    "create" -> {
                        check(output == null)
                        val width = requireNotNull(call.argument<Int>("width"))
                        val height = requireNotNull(call.argument<Int>("height"))
                        require(width in 2..4096 && height in 2..2304)
                        val target = HdrVideoSurfaces.Output(width, height, decoder = true)
                        outputs[target.reference] = target
                        current = target
                        val host = activity()
                        if (host?.layeredProbe == true) LayeredVideoHost = LayeredVideoHost(host, target)
                        result.success(mapOf("id" to target.reference, "layered" to (LayeredVideoHost != null)))
                    }
                    "place" -> {
                        if (output != null && output.reference == call.argument<Number>("id")?.toLong()) {
                            checkNotNull(LayeredVideoHost).place(
                                requireNotNull(call.argument<Int>("left")),
                                requireNotNull(call.argument<Int>("top")),
                                requireNotNull(call.argument<Int>("width")),
                                requireNotNull(call.argument<Int>("height")),
                            )
                        }
                        result.success(null)
                    }
                    "composition" -> result.success(mapOf(
                        "hcpp" to engine.platformViewsController2.isHcppEnabled,
                        "attached" to (output?.attached == true),
                    ) + (LayeredVideoHost?.details() ?: emptyMap()))
                    "frame" -> {
                        check(output != null && (call.arguments as Number).toLong() == output.reference)
                        // Only before measurement. A queued buffer is not proof of physical presentation.
                        if (!output.attached || !output.surface.isValid) {
                            result.success(false)
                        } else {
                            val bitmap = Bitmap.createBitmap(2, 2, Bitmap.Config.ARGB_8888)
                            PixelCopy.request(output.surface, bitmap, { status ->
                                bitmap.recycle()
                                result.success(status == PixelCopy.SUCCESS && current === output && output.attached)
                            }, Handler(Looper.getMainLooper()))
                        }
                    }
                    "release" -> {
                        if (output?.reference == (call.arguments as Number).toLong()) release()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: RuntimeException) {
                result.error("surface_benchmark", error.javaClass.simpleName, null)
            }
        }
    }

    fun release() {
        val output = current ?: return
        current = null
        LayeredVideoHost?.close()
        LayeredVideoHost = null
        outputs.remove(output.reference)?.close()
    }

    override fun close() {
        channel.setMethodCallHandler(null)
        release()
    }
}
