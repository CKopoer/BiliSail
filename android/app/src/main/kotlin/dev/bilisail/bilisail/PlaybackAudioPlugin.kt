package dev.bilisail.bilisail

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

/** Mixing has no focus callbacks. Observe routes and communication mode without phone permissions. */
class PlaybackAudioPlugin : FlutterPlugin {
    private lateinit var context: Context
    private lateinit var audio: AudioManager
    private lateinit var channel: MethodChannel
    private val handler = Handler(Looper.getMainLooper())
    private var watching = false
    private var inCall = false
    private var removeListener: (() -> Unit)? = null
    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (watching && intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                channel.invokeMethod("noisy", null)
            }
        }
    }
    private val poll = object : Runnable {
        override fun run() {
            if (!watching) return
            updateMode(audio.mode)
            handler.postDelayed(this, 1000)
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        channel = MethodChannel(binding.binaryMessenger, "bilisail/playback_audio")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "inCall" -> result.success(isCall(audio.mode))
                "watch" -> {
                    if (!watching) start()
                    result.success(inCall)
                }
                "stop" -> {
                    stop()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun isCall(mode: Int) = mode == AudioManager.MODE_RINGTONE ||
        mode == AudioManager.MODE_IN_CALL || mode == AudioManager.MODE_IN_COMMUNICATION ||
        (Build.VERSION.SDK_INT >= 30 && mode == AudioManager.MODE_CALL_SCREENING)

    private fun updateMode(mode: Int) {
        if (!watching || inCall == isCall(mode)) return
        inCall = isCall(mode)
        channel.invokeMethod("call", inCall)
    }

    private fun start() {
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(noisy, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(noisy, filter)
        }
        watching = true
        if (Build.VERSION.SDK_INT >= 31) {
            val listener = AudioManager.OnModeChangedListener { updateMode(it) }
            audio.addOnModeChangedListener(context.mainExecutor, listener)
            removeListener = { audio.removeOnModeChangedListener(listener) }
        } else {
            handler.postDelayed(poll, 1000)
        }
        inCall = isCall(audio.mode)
    }

    private fun stop() {
        if (!watching) return
        watching = false
        handler.removeCallbacks(poll)
        removeListener?.invoke()
        removeListener = null
        context.unregisterReceiver(noisy)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        stop()
        channel.setMethodCallHandler(null)
    }
}
