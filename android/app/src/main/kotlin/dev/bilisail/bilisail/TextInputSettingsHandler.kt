package dev.bilisail.bilisail

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** No IME package names, identifiers or user input cross this channel. */
class TextInputSettingsHandler(activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "dev.bilisail.bilisail/text_input")

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "available" -> result.success(
                        !activity.getSystemService(InputMethodManager::class.java)
                            ?.enabledInputMethodList.isNullOrEmpty(),
                    )
                    "openSettings" -> {
                        activity.startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: ActivityNotFoundException) {
                result.success(false)
            } catch (_: SecurityException) {
                result.success(false)
            }
        }
    }

    fun close() = channel.setMethodCallHandler(null)
}
