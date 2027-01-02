package dev.bilisail.bilisail

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.BatteryManager
import android.os.Bundle
import android.os.Process
import android.view.ViewTreeObserver
import android.content.res.Configuration
import com.ryanheise.audioservice.AudioServiceActivity
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import io.flutter.util.ViewUtils
import java.io.File

class MainActivity : AudioServiceActivity() {
    private lateinit var startup: StartupLog
    private val playbackLinks = PlaybackLinks(this)
    private var applicationExit: MethodChannel? = null
    private var share: MethodChannel? = null
    private var bilibiliLogin: MethodChannel? = null
    private var playerBattery: MethodChannel? = null
    private var confirmedExit = false
    private var downloadStorage: DownloadStorageHandler? = null
    private var imageExport: ImageExportHandler? = null
    private var logExport: LogExportHandler? = null
    private var settingsFile: SettingsFileHandler? = null
    private var windowBrightness: WindowBrightnessHandler? = null
    private var systemMediaVolume: SystemMediaVolumeHandler? = null
    private var mobileWindow: MobileWindowHandler? = null
    private var appIcon: AppIconHandler? = null
    private var textInputSettings: TextInputSettingsHandler? = null
    private var pictureInPicture: PictureInPictureHandler? = null
    private var appRequestDevice: AppRequestDeviceHandler? = null
    private var appUpdate: AppUpdateHandler? = null

    // The dedicated Profile probe selects its window type before creation.
    // Keep RenderMode.surface so Flutter never goes through TextureView.
    internal val layeredProbe by lazy {
        packageName == "dev.bilisail.bilisail.test" &&
            intent.getBooleanExtra("bilisail-layered", false) &&
            getMetaData()?.getBoolean("dev.bilisail.surfaceProbe") == true
    }
    internal var flutterSurface: FlutterSurfaceView? = null
        private set
    private val videoLayers = mutableSetOf<LayeredVideoHost>()

    // R+ can change Z order after the window is attached. Concurrent sessions
    // keep alpha until the last visible video leaves this Activity.
    internal fun showVideoLayer(host: LayeredVideoHost, visible: Boolean) {
        val front = flutterSurface ?: return
        val wasActive = videoLayers.isNotEmpty()
        if (visible) videoLayers.add(host) else videoLayers.remove(host)
        if (wasActive == videoLayers.isNotEmpty() || layeredProbe) return
        front.holder.setFormat(if (visible) android.graphics.PixelFormat.TRANSLUCENT
            else android.graphics.PixelFormat.OPAQUE)
        front.setZOrderOnTop(visible)
    }

    override fun getTransparencyMode(): TransparencyMode =
        if (layeredProbe) TransparencyMode.transparent else super.getTransparencyMode()

    override fun onFlutterSurfaceViewCreated(flutterSurfaceView: FlutterSurfaceView) {
        super.onFlutterSurfaceViewCreated(flutterSurfaceView)
        flutterSurface = flutterSurfaceView
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val app = applicationContext
        startup = StartupLog(
            { File(app.filesDir, "logs") },
            Process.myPid(),
            FlutterEngineCache.getInstance().get(AudioServicePlugin.getFlutterEngineId()) != null,
        )
        startup.record(StartupLog.Event.activityCreated)
        setIntent(playbackLinks.capture(intent, restored = savedInstanceState != null))
        super.onCreate(savedInstanceState)
        val decor = window.decorView
        decor.viewTreeObserver.addOnDrawListener(object : ViewTreeObserver.OnDrawListener {
            override fun onDraw() {
                startup.record(StartupLog.Event.windowDraw)
                // The observer cannot be mutated during draw dispatch.
                decor.post { decor.viewTreeObserver.removeOnDrawListener(this) }
            }
        })
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(playbackLinks.capture(intent))
    }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        startup.record(StartupLog.Event.flutterUiDisplayed)
    }

    override fun onDestroy() {
        startup.record(StartupLog.Event.activityDestroyed)
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        startup.record(StartupLog.Event.engineAttached)
        super.configureFlutterEngine(flutterEngine)
        playbackLinks.attach(flutterEngine.dartExecutor.binaryMessenger)
        bilibiliLogin = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bilisail/bilibili_login")
        bilibiliLogin?.setMethodCallHandler { call, result ->
            if (call.method != "open") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val link = (call.arguments as? String)?.let { Uri.parse(it) }
            if (isFinishing || isDestroyed || link?.scheme != "bilibili" || link.authority != "browser") {
                result.success(false)
                return@setMethodCallHandler
            }
            // Never hand a login QR to a browser or another scheme handler.
            try {
                startActivity(Intent(Intent.ACTION_VIEW, link).setPackage("tv.danmaku.bili"))
                result.success(true)
            } catch (_: ActivityNotFoundException) {
                result.success(false)
            } catch (_: SecurityException) {
                result.success(false)
            }
        }
        share = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bilisail/share")
        share?.setMethodCallHandler { call, result ->
            val text = call.argument<String>("text")
            if (call.method != "shareText") {
                result.notImplemented()
            } else if (text.isNullOrBlank() || isFinishing || isDestroyed) {
                result.success(false)
            } else {
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_TEXT, text)
                }
                try {
                    startActivity(Intent.createChooser(send, null))
                    result.success(true)
                } catch (_: android.content.ActivityNotFoundException) {
                    result.success(false)
                } catch (_: SecurityException) {
                    result.success(false)
                }
            }
        }
        applicationExit = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bilisail/application_exit")
        applicationExit?.setMethodCallHandler { call, result ->
            if (call.method == "finishTask") {
                finishTaskAfterCleanup(flutterEngine)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        if (android.os.Build.VERSION.SDK_INT >= 29 &&
            !flutterEngine.plugins.has(HdrVideoSurfaces::class.java)) {
            flutterEngine.plugins.add(HdrVideoSurfaces())
        }
        if (!flutterEngine.plugins.has(DownloadExecutionPlugin::class.java)) {
            flutterEngine.plugins.add(DownloadExecutionPlugin())
        }
        if (!flutterEngine.plugins.has(PlaybackAudioPlugin::class.java)) {
            flutterEngine.plugins.add(PlaybackAudioPlugin())
        }
        if (!flutterEngine.plugins.has(CastMulticastPlugin::class.java)) {
            flutterEngine.plugins.add(CastMulticastPlugin())
        }
        if (!flutterEngine.plugins.has(DeviceCapabilitiesPlugin::class.java)) {
            flutterEngine.plugins.add(DeviceCapabilitiesPlugin())
        }
        if (!flutterEngine.plugins.has(PassportWebFocusPlugin::class.java)) {
            flutterEngine.plugins.add(PassportWebFocusPlugin())
        }
        updateDisplayMetrics(flutterEngine)
        val icons = AppIconHandler(this, flutterEngine.dartExecutor.binaryMessenger)
        appIcon = icons
        textInputSettings = TextInputSettingsHandler(this, flutterEngine.dartExecutor.binaryMessenger)
        appRequestDevice = AppRequestDeviceHandler(this, flutterEngine.dartExecutor.binaryMessenger)
        appUpdate = AppUpdateHandler(this, flutterEngine.dartExecutor.binaryMessenger)
        downloadStorage = DownloadStorageHandler(this, flutterEngine.dartExecutor.binaryMessenger)
        playerBattery = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bilisail/player_battery")
        playerBattery?.setMethodCallHandler { call, result ->
            if (call.method != "read") {
                result.notImplemented()
            } else {
                // Query the sticky intent once. No receiver survives a hidden toolbar.
                val state = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                val level = state?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
                val scale = state?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
                val charging = state?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) == BatteryManager.BATTERY_STATUS_CHARGING
                result.success(if (scale > 0 && level in 0..scale) mapOf(
                    "percent" to (100L * level / scale).toInt(), "charging" to charging
                ) else null)
            }
        }
        imageExport = ImageExportHandler(this, flutterEngine.dartExecutor.binaryMessenger)
        logExport = LogExportHandler(this, flutterEngine.dartExecutor.binaryMessenger)
        settingsFile = SettingsFileHandler(this, flutterEngine.dartExecutor.binaryMessenger)
        windowBrightness = WindowBrightnessHandler(this, flutterEngine.dartExecutor.binaryMessenger)
        systemMediaVolume = SystemMediaVolumeHandler(this, flutterEngine.dartExecutor.binaryMessenger)
        mobileWindow = MobileWindowHandler(this, flutterEngine.dartExecutor.binaryMessenger, icons::setTaskTitle)
        pictureInPicture = PictureInPictureHandler(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    private fun finishTaskAfterCleanup(engine: FlutterEngine) {
        confirmedExit = true
        // A launcher tap can arrive before onDestroy. Never hand the isolate
        // with closed Dart dependencies to another Activity.
        val cache = FlutterEngineCache.getInstance()
        val id = AudioServicePlugin.getFlutterEngineId()
        if (cache.get(id) === engine) cache.remove(id)
        finishAndRemoveTask()
    }

    override fun shouldDestroyEngineWithHost(): Boolean =
        confirmedExit || super.shouldDestroyEngineWithHost()

    override fun onResume() {
        updateDisplayMetrics(flutterEngine)
        super.onResume()
        startup.record(StartupLog.Event.activityResumed)
        mobileWindow?.setResumed(true)
        pictureInPicture?.visibility(resumed = true)
    }

    override fun onPause() {
        pictureInPicture?.visibility(resumed = false)
        mobileWindow?.setResumed(false)
        super.onPause()
    }

    override fun onStop() {
        pictureInPicture?.visibility(resumed = false, stopped = true)
        super.onStop()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        (flutterEngine?.plugins?.get(DeviceCapabilitiesPlugin::class.java) as? DeviceCapabilitiesPlugin)
            ?.configurationChanged()
        updateDisplayMetrics(flutterEngine)
        mobileWindow?.reapplyFullScreen()
    }

    override fun onMultiWindowModeChanged(active: Boolean, newConfig: Configuration) {
        super.onMultiWindowModeChanged(active, newConfig)
        mobileWindow?.reportMultiWindowMode(active)
    }

    override fun onPictureInPictureModeChanged(active: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(active, newConfig)
        pictureInPicture?.changed(active)
    }

    private fun updateDisplayMetrics(engine: FlutterEngine?) {
        // audio_service creates its cached engine with an Application context,
        // so Flutter cannot initialize the full display until an Activity owns it.
        if (engine != null) ViewUtils.calculateMaximumDisplayMetrics(this, engine)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) startup.record(StartupLog.Event.windowFocused)
        if (hasFocus) mobileWindow?.reapplyFullScreen()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        downloadStorage?.onActivityResult(requestCode)
        settingsFile?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        imageExport?.onPermissionResult(requestCode, grantResults)
        logExport?.onPermissionResult(requestCode, grantResults)
        downloadStorage?.onPermissionResult(requestCode)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        playbackLinks.detach()
        bilibiliLogin?.setMethodCallHandler(null)
        bilibiliLogin = null
        share?.setMethodCallHandler(null)
        share = null
        applicationExit?.setMethodCallHandler(null)
        applicationExit = null
        appRequestDevice?.close()
        appRequestDevice = null
        appUpdate?.close()
        appUpdate = null
        pictureInPicture?.close()
        pictureInPicture = null
        appIcon?.close()
        appIcon = null
        textInputSettings?.close()
        textInputSettings = null
        mobileWindow?.close()
        mobileWindow = null
        windowBrightness?.close()
        windowBrightness = null
        systemMediaVolume?.close()
        systemMediaVolume = null
        downloadStorage?.close()
        downloadStorage = null
        playerBattery?.setMethodCallHandler(null)
        playerBattery = null
        imageExport?.close()
        imageExport = null
        logExport?.close()
        logExport = null
        settingsFile?.close()
        settingsFile = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
