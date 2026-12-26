import AVFAudio
import Flutter
import MediaPlayer
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private lazy var downloads = BackgroundDownloads()
  private var playerBattery: FlutterMethodChannel?
  private var shareChannel: FlutterMethodChannel?
  private var downloadPhotos: DownloadPhotosHandler?
  private var deviceOrientation: DeviceOrientationHandler?
  private var playbackNetworkChannel: FlutterEventChannel?
  private var appIconChannel: FlutterMethodChannel?
  private var systemMediaVolume: SystemMediaVolumeHandler?
  private var windowBrightness: WindowBrightnessHandler?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Our sample-buffer player supplies multichannel tracks outside AVPlayer.
    do {
      try AVAudioSession.sharedInstance().setSupportsMultichannelContent(true)
    } catch {
      NSLog("Unable to advertise multichannel playback to the audio session.")
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                            completionHandler: @escaping () -> Void) {
    if identifier == BackgroundDownloads.identifier {
      downloads.handleEvents(completion: completionHandler)
    } else {
      super.application(application, handleEventsForBackgroundURLSession: identifier, completionHandler: completionHandler)
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    downloads.attach(to: engineBridge.applicationRegistrar.messenger())
    shareChannel = FlutterMethodChannel(name: "bilisail/share", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    shareChannel?.setMethodCallHandler { call, result in
      guard call.method == "shareText" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let text = args["text"] as? String, !text.isEmpty,
            let owner = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
              .filter({ $0.activationState == .foregroundActive })
              .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController,
            owner.presentedViewController == nil else {
        result(false)
        return
      }
      let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
      if let popover = sheet.popoverPresentationController {
        let bounds = owner.view.bounds
        popover.sourceView = owner.view
        popover.sourceRect = CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1)
        popover.permittedArrowDirections = []
      }
      owner.present(sheet, animated: true)
      result(true)
    }
    playerBattery = FlutterMethodChannel(name: "bilisail/player_battery", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    playerBattery?.setMethodCallHandler { call, result in
      guard call.method == "read" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let device = UIDevice.current
      let monitoring = device.isBatteryMonitoringEnabled
      if !monitoring { device.isBatteryMonitoringEnabled = true }
      defer { if !monitoring { device.isBatteryMonitoringEnabled = false } }
      let level = device.batteryLevel
      guard level >= 0, level <= 1 else { result(nil); return }
      result(["percent": Int((level * 100).rounded()), "charging": device.batteryState == .charging])
    }
    downloadPhotos = DownloadPhotosHandler(messenger: engineBridge.applicationRegistrar.messenger())
    systemMediaVolume = SystemMediaVolumeHandler(messenger: engineBridge.applicationRegistrar.messenger())
    windowBrightness = WindowBrightnessHandler(messenger: engineBridge.applicationRegistrar.messenger())
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "BiliSailAppleVideo") {
      AppleVideoSurface.register(registrar: registrar)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(name: "bilisail/app_icon", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { call, result in
      let application = UIApplication.shared
      if call.method == "getIcon" {
        result(application.alternateIconName == "BilibiliIcon" ? "bilibili" : "bilisail")
      } else if call.method == "setIcon" {
        guard let arguments = call.arguments as? [String: Any],
              let icon = arguments["icon"] as? String,
              icon == "bilisail" || icon == "bilibili" else {
          result(FlutterError(code: "invalid_icon", message: "Unknown application icon.", details: nil))
          return
        }
        let name: String? = icon == "bilibili" ? "BilibiliIcon" : nil
        if application.alternateIconName == name { result(nil); return }
        guard application.supportsAlternateIcons else {
          result(FlutterError(code: "unsupported", message: "Alternate icons are unavailable.", details: nil))
          return
        }
        application.setAlternateIconName(name) { error in
          DispatchQueue.main.async {
            if error != nil {
              result(FlutterError(code: "icon_change_failed", message: "Cannot change the application icon.", details: nil))
            } else { result(nil) }
          }
        }
      } else { result(FlutterMethodNotImplemented) }
    }
    let network = FlutterEventChannel(name: "dev.bilisail/playback_network", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    network.setStreamHandler(PlaybackNetworkHandler())
    playbackNetworkChannel = network
    appIconChannel = channel
    deviceOrientation = DeviceOrientationHandler(messenger: engineBridge.applicationRegistrar.messenger())
  }
}

private final class PlaybackNetworkHandler: NSObject, FlutterStreamHandler {
  private var monitor: NWPathMonitor?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    monitor?.cancel()
    let current = NWPathMonitor()
    monitor = current
    current.pathUpdateHandler = { [weak self, weak current] path in
      guard let current = current, self?.monitor === current else { return }
      if path.status != .satisfied { events("offline"); return }
      let wifi = path.usesInterfaceType(.wifi)
      let mobile = path.usesInterfaceType(.cellular)
      if mobile && wifi { events("unknown") }
      else if mobile { events("mobile") }
      else if wifi { events(path.isExpensive ? "meteredWifi" : "wifi") }
      else if path.usesInterfaceType(.wiredEthernet) { events("wired") }
      else { events("unknown") }
    }
    current.start(queue: .main)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    monitor?.cancel()
    monitor = nil
    return nil
  }

  deinit { monitor?.cancel() }
}

private final class WindowBrightnessHandler {
  private let channel: FlutterMethodChannel
  private var adjustment: (owner: Int64, screen: UIScreen, original: CGFloat, applied: CGFloat)?
  private var backgroundObserver: NSObjectProtocol?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "bilisail/window_brightness", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      let arguments = call.arguments as? [String: Any]
      let owner = arguments?["owner"] as? Int64
      switch call.method {
      case "get", "set":
        guard let screen = UIApplication.shared.connectedScenes
          .compactMap({ $0 as? UIWindowScene })
          .first(where: { $0.activationState == .foregroundActive })?.screen else {
          result(FlutterError(code: "brightness_unavailable", message: "No active screen", details: nil))
          return
        }
        if call.method == "get" {
          result(Double(screen.brightness))
          return
        }
        guard let owner, let value = arguments?["value"] as? Double, (0.01...1).contains(value) else {
          result(FlutterError(code: "invalid_argument", message: "Invalid brightness command", details: nil))
          return
        }
        self.apply(CGFloat(value), to: screen, owner: owner)
        result(nil)
      case "reset":
        guard let owner else {
          result(FlutterError(code: "invalid_argument", message: "Missing brightness owner", details: nil))
          return
        }
        if self.adjustment?.owner == owner { self.restore() }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    // Flutter may be suspended before its reset reaches the platform thread.
    backgroundObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.restore() }
  }

  private func apply(_ value: CGFloat, to screen: UIScreen, owner: Int64) {
    // A change in Control Center becomes the baseline for the next swipe.
    var original = screen.brightness
    if let adjustment, adjustment.screen === screen, adjustment.applied == original {
      original = adjustment.original
    }
    screen.brightness = value
    adjustment = (owner, screen, original, screen.brightness)
  }

  private func restore() {
    guard let adjustment else { return }
    self.adjustment = nil
    if adjustment.screen.brightness == adjustment.applied {
      adjustment.screen.brightness = adjustment.original
    }
  }

  deinit {
    if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
    restore()
  }
}

private final class SystemMediaVolumeHandler {
  private let channel: FlutterMethodChannel
  private let volumeUnavailable = FlutterError(
    code: "volume_unavailable", message: "Unable to adjust system media volume", details: nil)
  private var detachVolumeView: DispatchWorkItem?
  private lazy var volumeView: MPVolumeView = {
    // UIKit owns the volume slider while Flutter draws the gesture feedback.
    let view = MPVolumeView(frame: CGRect(x: -200, y: 0, width: 160, height: 32))
    view.isUserInteractionEnabled = false
    view.accessibilityElementsHidden = true
    return view
  }()

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "bilisail/system_media_volume", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      switch call.method {
      case "get":
        self.readVolume(result, deadline: .now() + .seconds(1))
      case "set":
        guard let value = call.arguments as? Double, (0...1).contains(value) else {
          result(FlutterError(code: "invalid_argument", message: "Invalid media volume", details: nil))
          return
        }
        guard let slider = self.volumeSlider() else {
          result(self.volumeUnavailable)
          return
        }
        slider.value = Float(value)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func readVolume(_ result: @escaping FlutterResult, deadline: DispatchTime) {
    // MediaPlayer can enable the slider asynchronously after the first layout.
    // Wait on the read so Flutter can coalesce motion or cancel before any write.
    if volumeSlider() != nil {
      result(Double(AVAudioSession.sharedInstance().outputVolume))
    } else if DispatchTime.now() >= deadline {
      result(volumeUnavailable)
    } else {
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(20)) {
        self.readVolume(result, deadline: deadline)
      }
    }
  }

  private func volumeSlider() -> UISlider? {
    guard let window = UIApplication.shared.connectedScenes
      .compactMap({ $0 as? UIWindowScene })
      .first(where: { $0.activationState == .foregroundActive })?.keyWindow else { return nil }
    if volumeView.superview !== window {
      window.addSubview(volumeView)
      volumeView.layoutIfNeeded()
    }
    // Release the system control after the swipe so hardware keys can show their HUD.
    detachVolumeView?.cancel()
    let view = volumeView
    let detach = DispatchWorkItem { [weak view] in view?.removeFromSuperview() }
    detachVolumeView = detach
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: detach)
    return volumeView.subviews.compactMap { $0 as? UISlider }.first { $0.isEnabled }
  }
}
