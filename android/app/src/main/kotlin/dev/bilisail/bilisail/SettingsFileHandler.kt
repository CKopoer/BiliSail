package dev.bilisail.bilisail

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/** One-time SAF grants only. No storage permission or retained URI. */
internal class SettingsFileHandler(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "bilisail/settings_file")
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var output: ByteArray? = null

    init {
        channel.setMethodCallHandler { call, result ->
            val save = when (call.method) {
                "saveSettings" -> true
                "openSettings" -> false
                else -> { result.notImplemented(); return@setMethodCallHandler }
            }
            if (pending != null) {
                result.error("picker_busy", null, null)
                return@setMethodCallHandler
            }
            val bytes = call.arguments as? ByteArray
            if (save && (bytes == null || bytes.isEmpty() || bytes.size > maxBytes)) {
                result.error("invalid_file", null, null)
                return@setMethodCallHandler
            }
            val intent = Intent(if (save) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/json"
                if (save) putExtra(Intent.EXTRA_TITLE, "BiliSail-settings.json")
            }
            pending = result
            output = if (save) bytes else null
            try {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(intent, request)
            } catch (_: RuntimeException) {
                finish(result, error = "unavailable")
            }
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != request) return
        val reply = pending ?: return
        if (resultCode == Activity.RESULT_CANCELED) {
            finish(reply)
            return
        }
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || uri.scheme != "content") {
            finish(reply, error = "invalid_file")
            return
        }
        val bytes = output
        worker.execute {
            try {
                if (bytes != null) {
                    checkNotNull(activity.contentResolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                    activity.runOnUiThread { finish(reply, true) }
                } else {
                    val contents = read(uri)
                    activity.runOnUiThread {
                        if (contents == null) finish(reply, error = "too_large") else finish(reply, contents)
                    }
                }
            } catch (_: Exception) {
                activity.runOnUiThread { finish(reply, error = "storage") }
            }
        }
    }

    private fun read(uri: Uri): ByteArray? {
        val buffer = ByteArray(8192)
        val bytes = ByteArrayOutputStream()
        checkNotNull(activity.contentResolver.openInputStream(uri)).use { input ->
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                if (bytes.size() + count > maxBytes) return null
                bytes.write(buffer, 0, count)
            }
        }
        return bytes.toByteArray()
    }

    private fun finish(reply: MethodChannel.Result, value: Any? = null, error: String? = null) {
        if (pending !== reply) return
        pending = null
        output = null
        if (error == null) reply.success(value) else reply.error(error, null, null)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        pending?.let { finish(it) }
        worker.shutdown()
    }

    private companion object {
        const val request = 24027
        const val maxBytes = 2 * 1024 * 1024
    }
}
