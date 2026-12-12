package dev.bilisail.bilisail

import com.abandoft.webview_all_android.WebViewFlutterAndroidExternalApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

/** Focus only the WebView identified by the visible passport dialog. */
class PassportWebFocusPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "bilisail/passport_web_focus").apply {
            setMethodCallHandler { call, result ->
                if (call.method != "focus") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val id = (call.arguments as? Number)?.toLong()
                val view = id?.let { WebViewFlutterAndroidExternalApi.getWebView(binding, it) }
                result.success(
                    view != null && view.isAttachedToWindow && view.isShown &&
                        view.hasWindowFocus() && view.requestFocus(),
                )
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
