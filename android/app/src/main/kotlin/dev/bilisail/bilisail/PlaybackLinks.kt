package dev.bilisail.bilisail

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.verify.domain.DomainVerificationManager
import android.content.pm.verify.domain.DomainVerificationUserState
import android.net.Uri
import android.os.BadParcelableException
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

private const val OPEN_URL = "dev.bilisail.bilisail.OPEN_PLAYBACK_URL"
private const val OPEN_TEXT = "dev.bilisail.bilisail.OPEN_SHARED_TEXT"

private fun Intent.fromHistory() = (flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0

private fun Intent.boundedText(limit: Int): String = try {
    getCharSequenceExtra(Intent.EXTRA_TEXT)?.takeIf { it.length <= limit }?.toString().orEmpty()
} catch (_: BadParcelableException) {
    ""
}

/** Return to our task even when the sender launches VIEW or SEND in its own task. */
class PlaybackLinkActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            if (savedInstanceState != null || intent.fromHistory()) return
            // Reconstruct the request. Never forward arbitrary extras, ClipData,
            // URI grants, or a sender-specified Flutter route or engine.
            val target = Intent(this, MainActivity::class.java)
            val text = when (intent.action) {
                Intent.ACTION_VIEW -> {
                    target.action = OPEN_URL
                    intent.dataString?.takeIf { it.length <= 2048 }.orEmpty()
                }
                Intent.ACTION_SEND -> {
                    if (intent.type != "text/plain") return
                    target.action = OPEN_TEXT
                    intent.boundedText(8192)
                }
                else -> return
            }
            target.putExtra(Intent.EXTRA_TEXT, text)
            target.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP)
            startActivity(target)
        } finally {
            finish()
        }
    }
}

/** One unconsumed delivery, including when Flutter is still starting up. */
internal class PlaybackLinks(private val activity: Activity) {
    private var pending: Map<String, String>? = null
    private var channel: MethodChannel? = null

    fun capture(intent: Intent, restored: Boolean = false): Intent {
        val key = when (intent.action) {
            OPEN_URL -> "url"
            OPEN_TEXT -> "text"
            else -> return intent
        }
        if (!restored && !intent.fromHistory()) {
            pending = mapOf(key to intent.boundedText(if (key == "url") 2048 else 8192))
            channel?.invokeMethod("available", null)
        }
        return Intent(Intent.ACTION_MAIN).setFlags(intent.flags)
    }

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "bilisail/playback_links").also { bridge ->
            bridge.setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        val event = pending
                        pending = null
                        result.success(event)
                    }
                    "associatedCount" -> result.success(associatedCount())
                    "openSettings" -> result.success(openSettings())
                    else -> result.notImplemented()
                }
            }
            // A cached audio engine may already have an active Dart listener.
            if (pending != null) bridge.invokeMethod("available", null)
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun associatedCount(): Int? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null
        return try {
            val manager = activity.getSystemService(DomainVerificationManager::class.java)
            val state = manager?.getDomainVerificationUserState(activity.packageName) ?: return null
            if (!state.isLinkHandlingAllowed) return 0
            state.hostToStateMap.values.count {
                it == DomainVerificationUserState.DOMAIN_STATE_SELECTED ||
                    it == DomainVerificationUserState.DOMAIN_STATE_VERIFIED
            }
        } catch (_: PackageManager.NameNotFoundException) {
            null
        } catch (_: SecurityException) {
            null
        }
    }

    private fun openSettings(): Boolean {
        if (activity.isFinishing || activity.isDestroyed) return false
        val uri = Uri.fromParts("package", activity.packageName, null)
        fun launch(action: String): Boolean = try {
            activity.startActivity(Intent(action, uri))
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            launch(Settings.ACTION_APP_OPEN_BY_DEFAULT_SETTINGS)) return true
        return launch(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
    }
}
