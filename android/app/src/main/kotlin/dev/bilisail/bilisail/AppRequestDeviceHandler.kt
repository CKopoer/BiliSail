package dev.bilisail.bilisail

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/** Public OS facts only; no Android ID, IMEI, OAID, installed apps or credentials. */
class AppRequestDeviceHandler(context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "dev.bilisail/app_request_device")
    private val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    private val events = EventChannel(messenger, "dev.bilisail/playback_network")
    private val main = Handler(Looper.getMainLooper())
    private var callback: ConnectivityManager.NetworkCallback? = null

    private fun playbackNetwork(): String {
        val network = connectivity.activeNetwork ?: return "offline"
        val caps = connectivity.getNetworkCapabilities(network) ?: return "unknown"
        val wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
        val mobile = caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
        return when {
            // A VPN can still identify a single underlying transport.
            caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) && wifi == mobile -> "vpn"
            wifi && mobile -> "unknown"
            mobile && caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "mobileVpn"
            mobile -> "mobile"
            wifi && !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) -> "meteredWifi"
            wifi -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "wired"
            else -> "unknown"
        }
    }

    private fun stopWatching() {
        val current = callback ?: return
        callback = null
        connectivity.unregisterNetworkCallback(current)
    }

    init {
        events.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                stopWatching()
                val observer = object : ConnectivityManager.NetworkCallback() {
                    // Late onLost events can refer to the previous default network.
                    private fun refresh() {
                        main.post {
                            if (callback === this) sink.success(playbackNetwork())
                        }
                    }
                    override fun onAvailable(network: Network) = refresh()
                    override fun onLost(network: Network) = refresh()
                    override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = refresh()
                }
                connectivity.registerDefaultNetworkCallback(observer)
                callback = observer
                sink.success(playbackNetwork())
            }

            override fun onCancel(arguments: Any?) = stopWatching()
        })

        channel.setMethodCallHandler { call, result ->
            if (call.method != "read") {
                result.notImplemented()
            } else {
                val capabilities = connectivity.getNetworkCapabilities(connectivity.activeNetwork)
                val network = when {
                    capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true -> "wifi"
                    capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true -> "mobile"
                    else -> ""
                }
                result.success(mapOf("model" to Build.MODEL, "osVersion" to Build.VERSION.RELEASE, "network" to network))
            }
        }
    }

    fun close() {
        stopWatching()
        events.setStreamHandler(null)
        channel.setMethodCallHandler(null)
    }
}
