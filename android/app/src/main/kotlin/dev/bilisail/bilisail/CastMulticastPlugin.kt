package dev.bilisail.bilisail

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

class CastMulticastPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null
    private var lock: WifiManager.MulticastLock? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val wifi = binding.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        channel = MethodChannel(binding.binaryMessenger, "bilisail/cast_multicast").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> {
                        val receiver = lock ?: wifi?.createMulticastLock("BiliSail:SSDP")?.also { lock = it }
                        receiver?.acquire()
                        result.success(receiver != null)
                    }
                    "release" -> {
                        if (lock?.isHeld == true) lock?.release()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        lock?.let {
            it.setReferenceCounted(false)
            if (it.isHeld) it.release()
        }
        lock = null
    }
}
