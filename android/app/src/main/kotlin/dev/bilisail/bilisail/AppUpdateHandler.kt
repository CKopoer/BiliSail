package dev.bilisail.bilisail

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** Only the direct, release-signed variant declares the install permission. */
@Suppress("DEPRECATION")
internal class AppUpdateHandler(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "bilisail/app_update")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val pm = activity.packageManager
    private val eligible = activity.packageName == "dev.bilisail.bilisail" &&
        pm.getPackageInfo(activity.packageName, PackageManager.GET_PERMISSIONS)
            .requestedPermissions?.contains(Manifest.permission.REQUEST_INSTALL_PACKAGES) == true
    private var pending: MethodChannel.Result? = null
    private var registered = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "installation" -> result.success(if (eligible) "apk" else null)
                "install" -> {
                    val path = call.arguments as? String
                    if (!eligible || path == null || pending != null) {
                        result.success("当前无法安装此更新")
                    } else {
                        pending = result
                        try {
                            if (Build.VERSION.SDK_INT >= 26 && !pm.canRequestPackageInstalls()) {
                                activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:${activity.packageName}")))
                                finish("请允许此来源安装应用，返回后再次点击安装更新")
                            } else {
                                prepare(File(path))
                            }
                        } catch (_: RuntimeException) {
                            finish("系统不允许安装，请检查安装来源设置")
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun prepare(file: File) {
        val action = "${activity.packageName}.UPDATE.${UUID.randomUUID()}"
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= 33) {
            activity.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            activity.registerReceiver(receiver, filter)
        }
        registered = true
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val callback = PendingIntent.getBroadcast(activity, 0,
            Intent(action).setPackage(activity.packageName), flags)
        main.postDelayed({ finish("安装确认超时，请检查当前版本后重试") }, 300_000)
        val request = pending
        worker.execute {
            try {
                if (file.canonicalFile.parentFile != File(activity.cacheDir, "app_updates").canonicalFile ||
                    file.extension != "apk" || !compatible(file)) {
                    main.post { if (pending === request) finish("安装包身份、签名或版本不匹配") }
                    return@execute
                }
                val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
                params.setAppPackageName(activity.packageName)
                params.setSize(file.length())
                if (Build.VERSION.SDK_INT >= 31) {
                    params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
                }
                val installer = pm.packageInstaller
                val id = installer.createSession(params)
                try {
                    installer.openSession(id).use { session ->
                        session.openWrite("base.apk", 0, file.length()).use { output ->
                            file.inputStream().use { it.copyTo(output) }
                            session.fsync(output)
                        }
                        check(!Thread.currentThread().isInterrupted)
                        session.commit(callback.intentSender)
                    }
                } catch (error: Exception) {
                    installer.abandonSession(id)
                    throw error
                }
            } catch (_: Exception) {
                main.post { if (pending === request) finish("无法准备安装，请检查存储空间和系统权限") }
            }
        }
    }

    private fun compatible(file: File): Boolean {
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                    else PackageManager.GET_SIGNATURES
        val old = pm.getPackageInfo(activity.packageName, flags)
        val next = pm.getPackageArchiveInfo(file.path, flags) ?: return false
        fun PackageInfo.signers() = if (Build.VERSION.SDK_INT >= 28)
            signingInfo?.apkContentsSigners else signatures
        val current = old.signers()?.toSet().orEmpty()
        return next.packageName == old.packageName && next.versionCode > old.versionCode &&
            current.isNotEmpty() && current == next.signers()?.toSet()
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
                PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                    val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                    try {
                        activity.startActivity(requireNotNull(confirm))
                    } catch (_: RuntimeException) {
                        finish("无法打开系统安装界面")
                    }
                }
                PackageInstaller.STATUS_SUCCESS -> finish("更新已安装")
                PackageInstaller.STATUS_FAILURE_ABORTED -> finish("已取消安装")
                PackageInstaller.STATUS_FAILURE_STORAGE -> finish("存储空间不足")
                PackageInstaller.STATUS_FAILURE_BLOCKED -> finish("系统策略禁止安装")
                else -> finish("安装失败，请检查安装包和设备兼容性")
            }
        }
    }

    private fun finish(message: String) {
        main.removeCallbacksAndMessages(null)
        if (registered) activity.unregisterReceiver(receiver)
        registered = false
        pending?.success(message)
        pending = null
    }

    fun close() {
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
        finish("安装界面已关闭")
    }
}
