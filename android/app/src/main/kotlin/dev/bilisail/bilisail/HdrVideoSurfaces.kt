package dev.bilisail.bilisail

import android.app.Activity
import android.content.Context
import android.graphics.PixelFormat
import android.graphics.Rect
import android.media.MediaCodecList
import android.os.Build
import android.view.Display
import android.view.Surface
import android.view.SurfaceControl
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import androidx.annotation.RequiresApi
import com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper
import com.alexmercerind.media_kit_video.VideoFrameCapture
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/** Keeps mpv's producer Surface alive while inline/fullscreen views exchange parents. */
@RequiresApi(29)
internal class HdrVideoSurfaces : FlutterPlugin, ActivityAware, FlutterEngine.EngineLifecycleListener {
    private var activity: Activity? = null
    private val outputs = mutableMapOf<Long, Output>()
    private lateinit var channel: MethodChannel
    private lateinit var dolbyPlayers: AndroidDolbyPlayers
    private var benchmark: SurfaceBenchmarkViews? = null
    private val hardwareTypes by lazy {
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { !it.isEncoder && it.isHardwareAccelerated }
            .flatMap { it.supportedTypes.toList() }.toSet()
    }

    private fun canHostUnderlay(): Boolean {
        val host = activity as? MainActivity ?: return false
        return Build.VERSION.SDK_INT >= 30 && host.flutterSurface != null &&
            !host.layeredProbe && !host.isFinishing && !host.isDestroyed
    }

    private fun transfer(source: String? = null): String? {
        val modes = activity?.window?.decorView?.display?.hdrCapabilities?.supportedHdrTypes
            ?: return null
        return when {
            source == "hlg" && Display.HdrCapabilities.HDR_TYPE_HLG in modes -> "hlg"
            Display.HdrCapabilities.HDR_TYPE_HDR10 in modes -> "pq"
            Display.HdrCapabilities.HDR_TYPE_HLG in modes -> "hlg"
            else -> null
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        if (binding.applicationContext.packageName == "dev.bilisail.bilisail.test") {
            benchmark = SurfaceBenchmarkViews(binding.flutterEngine, outputs) { activity as? MainActivity }
        }
        dolbyPlayers = AndroidDolbyPlayers(binding.applicationContext, binding.binaryMessenger,
            createOutput = { width, height -> Output(width, height, decoder = true).also { outputs[it.reference] = it } },
            releaseOutput = { id -> outputs.remove(id)?.close() },
            supportsVideoHdr = { activity?.window?.decorView?.display?.hdrCapabilities?.supportedHdrTypes ?: intArrayOf() })
        binding.flutterEngine.addEngineLifecycleListener(this)
        channel = MethodChannel(binding.binaryMessenger, "bilisail/hdr_video")
        binding.platformViewRegistry.registerViewFactory("bilisail/hdr_video",
            object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(context: Context, id: Int, args: Any?): PlatformView =
                    Host(context, id, (args as? Number)?.toLong())
            })
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "createDirect", "createDirectHdr" -> {
                    // The stream transfer is unknown before open. Require both
                    // modes and Android 14 HDR readback before allocating.
                    val hdr = call.method == "createDirectHdr"
                    val modes = if (hdr) activity?.window?.decorView?.display
                        ?.hdrCapabilities?.supportedHdrTypes ?: intArrayOf() else intArrayOf()
                    if (!canHostUnderlay() || (hdr && (Build.VERSION.SDK_INT < 34 ||
                            Display.HdrCapabilities.HDR_TYPE_HDR10 !in modes ||
                            Display.HdrCapabilities.HDR_TYPE_HLG !in modes))) {
                        result.success(null)
                    } else {
                        // MediaCodec supplies the buffer dimensions after track discovery.
                        val output = try {
                            val mime = call.arguments as? String
                            if (mime == null || mime !in hardwareTypes) null
                            else Output(1920, 1080, decoder = true, direct = true)
                        } catch (_: RuntimeException) {
                            null
                        }
                        if (output != null) outputs[output.reference] = output
                        result.success(output?.reference)
                    }
                }
                "enableUnderlay" -> {
                    // Reuse the producer without granting SDR capture or changing
                    // the decoder, format, dataspace or ownership of its Surface.
                    val output = outputs[(call.arguments as? Number)?.toLong()]
                    val enabled = output != null && !output.attached && canHostUnderlay()
                    if (enabled) output?.underlayEnabled = true
                    result.success(enabled)
                }
                "placeDirect" -> {
                    val id = call.argument<Number>("id")?.toLong()
                    val owner = call.argument<Number>("owner")?.toLong()
                    val output = outputs[id]
                    if (owner != null && output?.underlayEnabled == true) {
                        val bounds = call.argument<List<Int>>("bounds")
                        val rect = bounds?.let { Rect(it[0], it[1], it[2], it[3]) }
                        output.position(activity as? MainActivity, owner, rect)
                    }
                    result.success(null)
                }
                "captureDirect", "captureRenderedHdr" -> {
                    val output = outputs[call.argument<Number>("id")?.toLong()]
                    val source = output?.takeIf {
                        if (call.method == "captureDirect") it.direct
                        else Build.VERSION.SDK_INT >= 34 && !it.direct && it.underlayEnabled
                    }
                    VideoFrameCapture.capture(source?.surface,
                        call.argument<Int>("width") ?: 0, call.argument<Int>("height") ?: 0, result)
                }
                "supported" -> result.success(transfer(call.argument<String>("transfer")))
                "create" -> {
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    if (transfer() == null ||
                        width !in 2..16384 || height !in 2..16384) {
                        result.success(null)
                    } else {
                        try {
                            val output = Output(width, height)
                            outputs[output.reference] = output
                            result.success(output.reference)
                        } catch (error: RuntimeException) {
                            result.error("hdr_surface", error.javaClass.simpleName, null)
                        }
                    }
                }
                "release" -> {
                    outputs.remove((call.arguments as Number).toLong())?.close()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    internal class Output(
        val width: Int, val height: Int, decoder: Boolean = false, val direct: Boolean = false,
    ) {
        val layer = SurfaceControl.Builder().setName(if (decoder) "BiliSail codec video" else "BiliSail HDR video")
            .setFormat(if (decoder) PixelFormat.OPAQUE else PixelFormat.RGBA_1010102)
            .setBufferSize(width, height).build()
        val surface = try { Surface(layer) } catch (error: RuntimeException) {
            layer.release()
            throw error
        }
        val reference = MediaKitAndroidHelper.newGlobalObjectRef(surface).also {
            if (it == 0L) {
                surface.release()
                layer.release()
                throw IllegalStateException("Could not retain HDR surface")
            }
        }
        private val hosts = sortedMapOf<Int, SurfaceView>()
        var underlayEnabled = direct
        private var underlay: LayeredVideoHost? = null
        fun position(activity: MainActivity?, owner: Long, rect: Rect?) {
            if (underlay == null && activity?.flutterSurface != null && rect != null) {
                underlay = LayeredVideoHost(activity, this)
            }
            underlay?.update(owner, rect)
        }
        fun removeUnderlay() {
            underlay?.close()
            underlay = null
        }
        val attached get() = hosts.isNotEmpty()
        fun attach(id: Int, view: SurfaceView) {
            hosts[id] = view
            if (hosts.lastKey() == id) place(view)
        }
        private fun place(view: SurfaceView) {
            val parent = view.surfaceControl
            if (!parent.isValid || !layer.isValid || view.width <= 0 || view.height <= 0) return
            SurfaceControl.Transaction().use { tx ->
                tx.reparent(layer, parent).setLayer(layer, 1)
                    .setGeometry(layer, Rect(0, 0, width, height),
                        Rect(0, 0, view.width, view.height), Surface.ROTATION_0)
                    .setVisibility(layer, true).apply()
            }
        }
        fun detach(id: Int) {
            if (hosts.remove(id) == null || !layer.isValid) return
            if (hosts.isNotEmpty()) place(hosts.getValue(hosts.lastKey()))
            else SurfaceControl.Transaction().use { it.reparent(layer, null).setVisibility(layer, false).apply() }
        }
        fun close() {
            removeUnderlay()
            hosts.clear()
            SurfaceControl.Transaction().use { it.reparent(layer, null).setVisibility(layer, false).apply() }
            MediaKitAndroidHelper.deleteGlobalObjectRef(reference)
            surface.release()
            layer.release()
        }
    }

    private inner class Host(context: Context, val id: Int, val key: Long?) : PlatformView, SurfaceHolder.Callback {
        val surfaceView = SurfaceView(context)
        init { surfaceView.holder.addCallback(this) }
        override fun getView(): View = surfaceView
        override fun surfaceCreated(holder: SurfaceHolder) { outputs[key]?.attach(id, surfaceView) }
        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            outputs[key]?.attach(id, surfaceView)
        }
        override fun surfaceDestroyed(holder: SurfaceHolder) { outputs[key]?.detach(id) }
        override fun dispose() {
            surfaceView.holder.removeCallback(this)
            outputs[key]?.detach(id)
        }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) { activity = binding.activity }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivity() {
        outputs.values.forEach { it.removeUnderlay() }
        activity = null
    }
    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onPreEngineRestart() {
        dolbyPlayers.releaseSessions()
        benchmark?.release()
        outputs.values.filter { it.direct }.forEach { outputs.remove(it.reference)?.close() }
    }
    override fun onEngineWillDestroy() = Unit
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        binding.flutterEngine.removeEngineLifecycleListener(this)
        channel.setMethodCallHandler(null)
        benchmark?.close()
        benchmark = null
        dolbyPlayers.close()
        for (output in outputs.values) output.close()
        outputs.clear()
    }
}
