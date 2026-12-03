package dev.bilisail.bilisail

import android.content.Context
import android.media.AudioManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

class SystemMediaVolumeHandler(context: Context, messenger: BinaryMessenger) {
    private val audioManager = context.getSystemService(AudioManager::class.java)
    private val channel = MethodChannel(messenger, "bilisail/system_media_volume")

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "get" && call.method != "set") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val audio = checkNotNull(audioManager)
                val stream = AudioManager.STREAM_MUSIC
                val maximum = audio.getStreamMaxVolume(stream)
                check(!audio.isVolumeFixed && maximum > 0)
                val current = audio.getStreamVolume(stream)
                if (call.method == "get") {
                    result.success(current.toDouble() / maximum)
                } else {
                    val value = call.arguments as? Double
                    if (value == null || !value.isFinite() || value !in 0.0..1.0) {
                        result.error("invalid_argument", "Invalid media volume", null)
                        return@setMethodCallHandler
                    }
                    val minimum = if (Build.VERSION.SDK_INT >= 28) audio.getStreamMinVolume(stream) else 0
                    val target = (value * maximum).roundToInt().coerceAtLeast(minimum)
                    if (target != current) audio.setStreamVolume(stream, target, 0)
                    result.success(null)
                }
            } catch (error: RuntimeException) {
                result.error("volume_unavailable", "Unable to adjust system media volume", null)
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
    }
}
