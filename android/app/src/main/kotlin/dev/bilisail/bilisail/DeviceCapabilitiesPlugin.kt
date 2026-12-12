package dev.bilisail.bilisail

import android.app.ActivityManager
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// audio_service can retain one engine across Activity replacements. Keep the
// last delivered value with that engine, but release every Activity reference.
class DeviceCapabilitiesPlugin : FlutterPlugin, ActivityAware {
    private var channel: DeviceCapabilitiesChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = DeviceCapabilitiesChannel(binding.binaryMessenger)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        val activity = binding.activity
        channel?.bind {
            val manager = activity.packageManager
            val mode = activity.resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK
            mapOf(
                "leanback" to manager.hasSystemFeature(PackageManager.FEATURE_LEANBACK),
                "television" to (mode == Configuration.UI_MODE_TYPE_TELEVISION),
                "touchscreen" to manager.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN),
                "lowRam" to checkNotNull(activity.getSystemService(ActivityManager::class.java)).isLowRamDevice,
                "api" to Build.VERSION.SDK_INT,
                "abis" to Build.SUPPORTED_ABIS.toList(),
            )
        }
    }

    fun configurationChanged() { channel?.refresh() }
    override fun onDetachedFromActivity() { channel?.unbind() }
    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.unbind()
        channel = null
    }
}

internal class DeviceCapabilitiesChannel(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "dev.bilisail.bilisail/device")
    private var read: (() -> Map<String, Any>)? = null
    private var last: Map<String, Any>? = null
    private var requested = false

    fun bind(probe: () -> Map<String, Any>) {
        read = probe
        channel.setMethodCallHandler { call, result ->
            if (call.method != "capabilities") {
                result.notImplemented()
            } else {
                requested = true
                val current = snapshot()
                if (current == null) {
                    result.error("probe_failed", "Device capabilities unavailable.", null)
                } else {
                    last = current
                    result.success(current)
                }
            }
        }
        refresh()
    }

    private fun snapshot(): Map<String, Any>? = try {
        read?.invoke()
    } catch (_: RuntimeException) {
        // A missing vendor service must not crash startup or reset a good snapshot.
        null
    }

    fun refresh() {
        if (!requested) return
        val current = snapshot() ?: return
        if (current == last) return
        last = current
        channel.invokeMethod("capabilitiesChanged", current)
    }

    fun unbind() {
        read = null
        channel.setMethodCallHandler(null)
    }
}
