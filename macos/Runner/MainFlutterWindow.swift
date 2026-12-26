import Cocoa
import FlutterMacOS

enum WorkspaceWindowRole {
  case main, playback

  func configure(_ window: NSWindow) {
    if self == .main {
      window.styleMask.insert(.fullSizeContentView)
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      if #available(macOS 11.0, *) { window.titlebarSeparatorStyle = .none }
    }
    window.contentMinSize = NSSize(width: 420, height: 560)
    // Transparent title bars opt out of implicit tabbing. Give both regular
    // windows the same explicit identifier before AppKit first orders them in.
    window.tabbingIdentifier = "dev.bilisail.workspace"
    window.tabbingMode = .automatic
  }
}

// There must be no native FlutterViewController before Dart creates its first
// regular window: Flutter 3.47.6 enables multiview at that first FFI call.
final class MacOSApplication {
  private let engine: FlutterEngine
  private let applicationWindowChannel: FlutterMethodChannel
  private let exitChannel: FlutterMethodChannel
  private var systemFontsChannel: FlutterMethodChannel?
  private var imageExportChannel: FlutterMethodChannel?
  private var imagePickerChannel: ImagePickerChannel?
  private var appIconChannel: FlutterMethodChannel?
  private var desktopWindows: DesktopWindowController?
  private var mainGeometry: PersistentWindowGeometry?
  private var mainCaptionObservers: [NSObjectProtocol] = []
  private var mainLayoutObservation: NSKeyValueObservation?
  private var focusObservers: [NSObjectProtocol] = []
  private var workspaceObservers: [NSObjectProtocol] = []
  private var focusRevision: Int64 = 0
  private let focusDiagnostics =
    ProcessInfo.processInfo.environment["BILISAIL_WINDOW_FOCUS_DIAGNOSTICS"] == "1" ||
    ProcessInfo.processInfo.arguments.contains("--bilisail-release-smoke")

  init() {
    ReleaseSmokeNativeStage.engineCreate.emit()
    engine = FlutterEngine(name: "BiliSail", project: nil, allowHeadlessExecution: true)
    applicationWindowChannel = FlutterMethodChannel(
      name: "bilisail/application_window", binaryMessenger: engine.binaryMessenger
    )
    exitChannel = FlutterMethodChannel(
      name: "flutter/platform", binaryMessenger: engine.binaryMessenger,
      codec: FlutterJSONMethodCodec.sharedInstance()
    )
    applicationWindowChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "engine_unavailable", message: "Flutter engine is unavailable.", details: nil))
        return
      }
      if call.method == "getWindowFocus" {
        result(self.windowFocusSnapshot())
        return
      }
      if call.method == "prepareHeadlessStartup" {
        guard ProcessInfo.processInfo.arguments.contains("--bilisail-release-smoke"),
              ProcessInfo.processInfo.arguments.contains("startup") else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard self.mainGeometry == nil, self.engine.viewController == nil,
              !NSApp.windows.contains(where: { $0.isVisible }) else {
          result(FlutterError(code: "startup_probe_has_window",
                              message: "Startup lifecycle probe requires a windowless engine.", details: nil))
          return
        }
        // Replay the engine-side activation that caused the cold-start defect.
        // A directly launched CI process cannot rely on AppKit granting focus.
        // Dart must observe hidden/disabled frames before it creates a window;
        // attachMainWindow then reconciles with the real AppKit state.
        synchronizeApplicationLifecycle(self.engine, isActive: true)
        result(nil)
        return
      }
      if call.method == "probeWindowSpace" {
        // Only the explicit packaging smoke can inject this fixed, harmless
        // event into its own key window. Never use a global event tap or post.
        guard ProcessInfo.processInfo.arguments.contains("--bilisail-release-smoke"),
              ProcessInfo.processInfo.arguments.contains("startup"),
              let args = call.arguments as? [String: Any],
              let viewID = (args["viewId"] as? NSNumber)?.int64Value else {
          result(FlutterMethodNotImplemented)
          return
        }
        DispatchQueue.main.async { [weak self] in
          guard let self = self, NSApp.isActive,
                let window = NSApp.keyWindow, window.isKeyWindow,
                let controller = window.contentViewController as? FlutterViewController,
                controller.engine === self.engine, controller.viewIdentifier == viewID else {
            result(FlutterError(code: "focus_probe", message: "Probe window is not key.", details: nil))
            return
          }
          for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
              with: type, location: .zero, modifierFlags: [],
              timestamp: ProcessInfo.processInfo.systemUptime,
              windowNumber: window.windowNumber, context: nil,
              characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
            ) else {
              result(FlutterError(code: "focus_probe", message: "Probe event is unavailable.", details: nil))
              return
            }
            window.sendEvent(event)
          }
          result(nil)
        }
        return
      }
      if call.method == "prepareWindowing" {
        result(self.engine.viewController == nil)
        return
      }
      guard call.method == "attachMainWindow" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let viewID = (args["viewId"] as? NSNumber)?.int64Value,
            let handle = (args["windowHandle"] as? NSNumber)?.uint64Value,
            let window = NSApp.windows.first(where: {
              UInt64(UInt(bitPattern: Unmanaged.passUnretained($0).toOpaque())) == handle
            }),
            let controller = window.contentViewController as? FlutterViewController,
            controller.engine === self.engine, controller.viewIdentifier == viewID else {
        result(FlutterError(code: "window_unavailable", message: "Main Flutter window is unavailable.", details: nil))
        return
      }
      (NSApp.delegate as? FlutterAppDelegate)?.mainFlutterWindow = window
      self.mainGeometry?.detach()
      WorkspaceWindowRole.main.configure(window)
      window.center()
      self.mainGeometry = PersistentWindowGeometry(window: window, role: "main")
      self.desktopWindows?.trackPresentation(window, viewID: viewID)
      // Activation may have reached the headless engine before this window
      // existed, leaving Flutter hidden. Refresh the engine's own visibility
      // and activity state; the app's input-focus snapshot cannot enable frames.
      synchronizeApplicationLifecycle(self.engine, isActive: NSApp.isActive)
      result(self.observeMainCaption(window, viewID: viewID))
    }

    // Observe independently of FlutterWindowOwner: the pinned SDK installs that
    // delegate only after the regular window has already become key.
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                 NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
      focusObservers.append(NotificationCenter.default.addObserver(
        forName: name, object: nil, queue: .main
      ) { [weak self] _ in
        guard let self = self else { return }
        self.focusRevision += 1
        if self.focusDiagnostics { _ = self.windowFocusSnapshot() }
      })
    }
    for (name, event) in [(NSWorkspace.willSleepNotification, NativeLifecycleEvent.systemSleep),
                          (NSWorkspace.didWakeNotification, NativeLifecycleEvent.systemWake)] {
      workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
        forName: name, object: nil, queue: .main
      ) { _ in event.record() })
    }

    // These plugins use the messenger/texture registry headlessly. Main-window
    // operations go through the per-view WindowService, never window_manager's
    // legacy registrar.view (which only looks up implicit view 0).
    ReleaseSmokeNativeStage.pluginsRegister.emit()
    RegisterGeneratedPlugins(registry: engine)
    AppleVideoSurface.register(engine: engine)
    ReleaseSmokeNativeStage.pluginsReady.emit()

    let channel = FlutterMethodChannel(
      name: "bilisail/system_fonts",
      binaryMessenger: engine.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "listFamilies" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(NSFontManager.shared.availableFontFamilies)
    }
    systemFontsChannel = channel
    let iconChannel = FlutterMethodChannel(name: "bilisail/app_icon", binaryMessenger: engine.binaryMessenger)
    iconChannel.setMethodCallHandler { call, result in
      guard call.method == "setIcon" else { result(FlutterMethodNotImplemented); return }
      guard let arguments = call.arguments as? [String: Any],
            let name = arguments["icon"] as? String,
            name == "bilisail" || name == "bilibili" else {
        result(FlutterError(code: "invalid_icon", message: "Invalid application icon.", details: nil))
        return
      }
      if name == "bilisail" {
        // AppKit restores the installed icon and its original Dock sizing.
        // Replacing it with a raw PNG changes Launch Services' presentation.
        NSApp.applicationIconImage = nil
        result(nil)
        return
      }
      guard let bytes = arguments["image"] as? FlutterStandardTypedData,
            let image = NSImage(data: bytes.data) else {
        result(FlutterError(code: "invalid_icon", message: "Invalid application icon.", details: nil))
        return
      }
      // The ICNS retains all pixel representations; points are independent of
      // the source bitmap resolution, including on Retina displays.
      image.size = NSSize(width: 512, height: 512)
      NSApp.applicationIconImage = image
      result(nil)
    }
    appIconChannel = iconChannel
    imageExportChannel = registerImageExport(
      messenger: engine.binaryMessenger
    )
    imagePickerChannel = ImagePickerChannel(messenger: engine.binaryMessenger) { [weak self] viewID in
      guard let self = self else { return nil }
      return NSApp.windows.first { window in
        guard let controller = window.contentViewController as? FlutterViewController else { return false }
        return controller.engine === self.engine && controller.viewIdentifier == viewID
      }
    }
    desktopWindows = DesktopWindowController(
      messenger: engine.binaryMessenger
    )
  }

  private func windowFocusSnapshot() -> [String: Any] {
    let window = NSApp.keyWindow
    let controller = window?.contentViewController as? FlutterViewController
    let ownsView = controller?.engine === engine
    let key = window?.isKeyWindow == true
    let active = NSApp.isActive
    let view: Any
    if ownsView && key && active, let controller = controller {
      view = NSNumber(value: controller.viewIdentifier)
    } else {
      view = NSNull()
    }
    let responder = (window?.firstResponder).map { String(describing: type(of: $0)) } ?? "none"
    let responderInView: Bool
    if let controller = controller, let first = window?.firstResponder {
      responderInView = first === controller ||
        (first as? NSView)?.isDescendant(of: controller.view) == true
    } else {
      responderInView = false
    }
    let result: [String: Any] = [
      "revision": focusRevision, "viewId": view, "active": active,
      "isKeyWindow": key, "responder": responder,
      "responderInView": responderInView, "diagnostics": focusDiagnostics,
    ]
    if focusDiagnostics {
      // No window titles, key identities, text, URLs or account data.
      NSLog("BILISAIL_FOCUS_NATIVE revision=%lld active=%d key=%d view=%@ responder=%@ inView=%d",
            focusRevision, active ? 1 : 0, key ? 1 : 0, String(describing: view), responder,
            responderInView ? 1 : 0)
    }
    return result
  }

  private func stopObservingMainCaption() {
    mainLayoutObservation?.invalidate()
    mainLayoutObservation = nil
    for observer in mainCaptionObservers { NotificationCenter.default.removeObserver(observer) }
    mainCaptionObservers.removeAll()
  }

  private func observeMainCaption(_ window: NSWindow, viewID: Int64) -> [String: Any] {
    stopObservingMainCaption()
    // Remember the windowed footprint before AppKit moves its buttons into
    // the temporarily revealed fullscreen menu bar.
    let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
      .compactMap { window.standardWindowButton($0) }
    let right = buttons.map { $0.convert($0.bounds, to: nil).maxX }.max() ?? 0
    let width = max(82, right + 12)
    let height = max(28, window.frame.height - window.contentLayoutRect.maxY)
    // Only reserve the part of the native tab strip and title bar that
    // actually overlaps the Flutter view. A hidden fullscreen bar costs zero.
    func tabInset(_ window: NSWindow) -> CGFloat {
      guard window.tabGroup?.isTabBarVisible == true, let content = window.contentView,
            !window.contentLayoutRect.isEmpty else {
        return 0
      }
      return max(0, content.convert(content.bounds, to: nil).maxY - window.contentLayoutRect.maxY)
    }
    var fullscreen = window.styleMask.contains(.fullScreen)
    var inset = tabInset(window)
    func metrics() -> [String: Any] {
      return ["viewId": viewID, "width": fullscreen ? 0 : Double(width),
              "height": fullscreen ? 0 : Double(height), "topInset": Double(inset)]
    }
    let update = { [weak self, weak window] (newFullscreen: Bool?) in
      guard let self = self, let window = window else { return }
      let newInset = tabInset(window)
      // The other tab can enter or leave fullscreen while this one is hidden.
      let next = newFullscreen ?? window.styleMask.contains(.fullScreen)
      guard next != fullscreen || newInset != inset else { return }
      fullscreen = next
      inset = newInset
      self.applicationWindowChannel.invokeMethod("mainCaptionChanged", arguments: metrics())
    }
    mainLayoutObservation = window.observe(\.contentLayoutRect) { _, _ in update(fullscreen) }
    let events: [(Notification.Name, Bool?)] = [
      (NSWindow.didEnterFullScreenNotification, true),
      (NSWindow.willExitFullScreenNotification, false),
      (NSWindow.didExitFullScreenNotification, false),
      (NSWindow.didBecomeKeyNotification, nil),
    ]
    for (name, state) in events {
      mainCaptionObservers.append(NotificationCenter.default.addObserver(
        forName: name, object: window, queue: .main
      ) { _ in update(state) })
    }
    return metrics()
  }

  deinit {
    stopObservingMainCaption()
    imagePickerChannel?.shutDown()
    mainGeometry?.detach()
    for observer in focusObservers { NotificationCenter.default.removeObserver(observer) }
    for observer in workspaceObservers {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
  }

  func start() -> Bool { engine.run(withEntrypoint: nil) }

  func requestExit(_ completion: @escaping (ApplicationExitResponse) -> Void) {
    exitChannel.invokeMethod("System.requestAppExit", arguments: nil) { result in
      completion(ApplicationExitResponse(channelReply: result))
    }
  }

  func shutDown() {
    NativeLifecycleEvent.engineShutdownBegin.record()
    stopObservingMainCaption()
    imagePickerChannel?.shutDown()
    engine.shutDownEngine()
    NativeLifecycleEvent.engineShutdownEnd.record()
  }
}

// Use the public lifecycle delegate API so the engine's cached activity and
// visibility agree with AppKit, including background/hidden launches. Do not
// force a Dart resumed state or keep rendering genuinely hidden windows.
private func synchronizeApplicationLifecycle(_ delegate: FlutterAppLifecycleDelegate, isActive: Bool) {
  delegate.handleDidChangeOcclusionState?(
    Notification(name: NSApplication.didChangeOcclusionStateNotification, object: NSApp))
  if isActive {
    delegate.handleWillBecomeActive?(
      Notification(name: NSApplication.willBecomeActiveNotification, object: NSApp))
  } else {
    delegate.handleWillResignActive?(
      Notification(name: NSApplication.willResignActiveNotification, object: NSApp))
  }
}

private func registerImageExport(messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
  let channel = FlutterMethodChannel(name: "bilisail/image_export", binaryMessenger: messenger)
  channel.setMethodCallHandler { call, result in
    guard call.method == "save" || call.method == "copy" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let args = call.arguments as? [String: Any],
          let typed = args["bytes"] as? FlutterStandardTypedData,
          let ext = args["extension"] as? String,
          ["png", "jpg", "gif", "webp", "bmp", "avif"].contains(ext),
          !typed.data.isEmpty, typed.data.count <= 32 * 1024 * 1024 else {
      result(FlutterError(code: "invalid_image", message: "Invalid image data", details: nil))
      return
    }
    let data = typed.data
    if call.method == "copy" {
      guard let image = NSImage(data: data) else {
        result(FlutterError(code: "copy_failed", message: "Could not read image", details: nil))
        return
      }
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      if pasteboard.writeObjects([image]) { result(nil) }
      else { result(FlutterError(code: "copy_failed", message: "Could not copy image", details: nil)) }
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let manager = FileManager.default
        let pictures = try manager.url(for: .picturesDirectory, in: .userDomainMask,
                                       appropriateFor: nil, create: true)
        let directory = pictures.appendingPathComponent("BiliSail", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("BiliSail-\(UUID().uuidString).\(ext)")
        let temporary = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? manager.removeItem(at: temporary) }
        try data.write(to: temporary, options: .withoutOverwriting)
        try manager.moveItem(at: temporary, to: file)
        DispatchQueue.main.async { result(file.path) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "save_failed", message: "Could not save image", details: nil))
        }
      }
    }
  }
  return channel
}

// The SDK's public registrar currently exposes only its implicit view. Resolve
// the pinned windowing API's handle against this process's real NSWindows;
// never dereference a window pointer received over the channel.
private final class DesktopWindowController {
  private let channel: FlutterMethodChannel
  private var captions: [Int64: PlaybackTitlebarBack] = [:]
  private var geometryOwner: (view: Int64, owner: Int64)?
  private var geometryTracker: PersistentWindowGeometry?
  private var miniPlayers: [Int64: MiniPlaybackPresentation] = [:]
  private var presentations: [Int64: WindowFullScreenCoordinator] = [:]

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "bilisail/desktop_window", binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "hideApplication" {
        NSApp.hide(nil)
        result(nil)
        return
      }
      guard let self = self,
            let args = call.arguments as? [String: Any],
            let viewID = (args["viewId"] as? NSNumber)?.int64Value else {
        result(FlutterError(code: "invalid_argument", message: "Expected a view ID.", details: nil))
        return
      }
      let geometryCall = ["restoreGeometry", "captureGeometry", "saveGeometry", "retireGeometry"].contains(call.method)
      let owner = (args["owner"] as? NSNumber)?.int64Value ?? -1
      if geometryCall && owner <= 0 {
        result(FlutterError(code: "invalid_argument", message: "Expected a geometry owner.", details: nil))
        return
      }
      let ownsGeometry = self.geometryOwner?.view == viewID && self.geometryOwner?.owner == owner
      if call.method == "retireGeometry" {
        if ownsGeometry {
          self.geometryTracker?.detach()
          self.geometryTracker = nil
          self.geometryOwner = nil
          self.miniPlayers.removeValue(forKey: viewID)?.retire()
        }
        result(nil)
        return
      }
      if ["captureGeometry", "saveGeometry"].contains(call.method) && !ownsGeometry {
        result(nil)
        return
      }
      if call.method == "removeBackButton" {
        self.captions.removeValue(forKey: viewID)?.detach()
        result(nil)
        return
      }
      if call.method == "shareText" {
        guard let text = args["text"] as? String, !text.isEmpty,
              let view = NSApp.windows.compactMap({ $0.contentViewController as? FlutterViewController })
                .first(where: { $0.viewIdentifier == viewID })?.view else {
          result(false)
          return
        }
        let anchor = NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        NSSharingServicePicker(items: [text]).show(relativeTo: anchor, of: view, preferredEdge: .minY)
        result(true)
        return
      }
      guard let handle = (args["windowHandle"] as? NSNumber)?.uint64Value,
            let window = NSApp.windows.first(where: {
              UInt64(UInt(bitPattern: Unmanaged.passUnretained($0).toOpaque())) == handle
            }),
            let controller = window.contentViewController as? FlutterViewController,
            controller.viewIdentifier == viewID else {
        result(FlutterError(code: "window_unavailable", message: "Flutter window is unavailable.", details: nil))
        return
      }
      switch call.method {
      case "setMiniPlayer", "setAlwaysOnTop":
        guard let enabled = args["enabled"] as? Bool else {
          result(FlutterError(code: "invalid_argument", message: "Expected presentation state.", details: nil))
          return
        }
        if call.method == "setAlwaysOnTop" {
          window.level = enabled ? .floating : .normal
        } else if enabled {
          if self.miniPlayers[viewID] == nil {
            self.miniPlayers[viewID] = MiniPlaybackPresentation(window: window)
          }
        } else {
          self.miniPlayers.removeValue(forKey: viewID)?.restore()
        }
        result(nil)
      case "startDragging":
        if let event = NSApp.currentEvent { window.performDrag(with: event) }
        result(nil)
      case "setFullScreen", "prepareToClose":
        if call.method == "setFullScreen" && args["enabled"] as? Bool == nil {
          result(FlutterError(code: "invalid_argument", message: "Expected fullscreen state.", details: nil))
          return
        }
        let presentation = self.trackPresentation(window, viewID: viewID)
        let completion: (String?) -> Void = { error in
          if let error = error {
            result(FlutterError(code: "fullscreen_transition", message: error, details: nil))
          } else {
            result(nil)
          }
        }
        if call.method == "prepareToClose" {
          presentation.prepareToClose(completion)
        } else {
          presentation.setFullScreen(args["enabled"] as? Bool ?? false, completion: completion)
        }
      case "restoreGeometry":
        WorkspaceWindowRole.playback.configure(window)
        self.geometryTracker?.detach()
        self.geometryOwner = (viewID, owner)
        self.geometryTracker = PersistentWindowGeometry(window: window, role: "playback")
        self.trackPresentation(window, viewID: viewID)
        result(nil)
      case "captureGeometry":
        self.geometryTracker?.capture()
        result(nil)
      case "saveGeometry":
        // Capture while the mini marker still excludes compact bounds. Closing
        // must not rebuild the titlebar/resize a Flutter view being unmounted.
        self.geometryTracker?.detach()
        self.geometryTracker = nil
        self.geometryOwner = nil
        if let mini = self.miniPlayers.removeValue(forKey: viewID) {
          // Fullscreen visibility belongs to the existing transition/tab-group
          // close barrier; hiding here could also hide surviving native tabs.
          if !window.styleMask.contains(.fullScreen) { window.orderOut(nil) }
          mini.retire()
        }
        result(nil)
      case "activate":
        if window.isMiniaturized { window.deminiaturize(nil) }
        // Switching windows inside the foreground app does not require another
        // process activation. Intel CI has stalled in AppKit/WindowServer's
        // activation path after the target's initial focus was already valid.
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
        result(nil)
      case "setBackButton":
        guard let enabled = args["enabled"] as? Bool else {
          result(FlutterError(code: "invalid_argument", message: "Expected a Back enabled state.", details: nil))
          return
        }
        if self.captions[viewID] == nil {
          ReleaseSmokeNativeStage.titlebarCreate.emit()
          let caption = PlaybackTitlebarBack(
            window: window,
            onBack: { [weak self] in
              self?.channel.invokeMethod("back", arguments: ["viewId": viewID])
            },
            onHome: { [weak self] in
              self?.channel.invokeMethod("home", arguments: ["viewId": viewID])
            })
          ReleaseSmokeNativeStage.titlebarConfigure.emit()
          caption.configure(enabled: enabled, showHome: args["showHome"] as? Bool ?? false)
          self.captions[viewID] = caption
          ReleaseSmokeNativeStage.titlebarInstall.emit()
          window.addTitlebarAccessoryViewController(caption)
        } else {
          ReleaseSmokeNativeStage.titlebarConfigure.emit()
          self.captions[viewID]?.configure(enabled: enabled, showHome: args["showHome"] as? Bool ?? false)
        }
        ReleaseSmokeNativeStage.titlebarReady.emit()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @discardableResult
  func trackPresentation(_ window: NSWindow, viewID: Int64) -> WindowFullScreenCoordinator {
    if let existing = presentations[viewID] { return existing }
    let presentation = WindowFullScreenCoordinator(window: window) { [weak self] in
      self?.presentations.removeValue(forKey: viewID)
    }
    presentations[viewID] = presentation
    return presentation
  }

  deinit {
    channel.setMethodCallHandler(nil)
    for caption in captions.values { caption.detach() }
    geometryTracker?.detach()
  }
}

// Flutter 3.47.6's FFI fullscreen setter only calls toggleFullScreen and returns.
// Its destroyWindow immediately disposes the view controller before closing the
// NSWindow. Keep that controller alive until AppKit has finished transitioning;
// do not replace the SDK's window delegate or run toggles inside its callbacks.
final class WindowFullScreenCoordinator {
  private let isFullScreen: () -> Bool
  private let hasOtherTabbedWindows: () -> Bool
  private let toggle: () -> Void
  private let schedule: (@escaping () -> Void) -> Void
  private var observers: [NSObjectProtocol] = []
  // nil is a close barrier: resolve its target from the current native tab group
  // after any AppKit transition, rather than always exiting shared fullscreen.
  private var requests: [(enabled: Bool?, completion: (String?) -> Void)] = []
  // Channel requests belong to the video presentation. A system-fullscreen
  // window (including a native tab group) may already surround that presentation.
  private var playbackWasFullScreen: Bool?
  private var transitioning = false
  private var retiring = false
  private var closed = false
  private var scheduled = false
  private var deadline: DispatchWorkItem?

  init(isFullScreen: @escaping () -> Bool, toggle: @escaping () -> Void,
       hasOtherTabbedWindows: @escaping () -> Bool = { false },
       schedule: @escaping (@escaping () -> Void) -> Void = { action in
         DispatchQueue.main.async(execute: action)
       }) {
    self.isFullScreen = isFullScreen
    self.hasOtherTabbedWindows = hasOtherTabbedWindows
    self.toggle = toggle
    self.schedule = schedule
  }

  convenience init(window: NSWindow, onClosed: @escaping () -> Void) {
    self.init(isFullScreen: { [weak window] in
      window?.styleMask.contains(.fullScreen) == true
    }, toggle: { [weak window] in window?.toggleFullScreen(nil) },
      hasOtherTabbedWindows: { [weak window] in
        guard let window = window else { return false }
        return window.tabGroup?.windows.contains(where: { $0 !== window }) == true
      })
    let center = NotificationCenter.default
    for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification] {
      observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
        self?.transitionWillStart()
      })
    }
    for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
      observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
        self?.transitionDidEnd()
      })
    }
    observers.append(center.addObserver(forName: NSWindow.willCloseNotification,
                                       object: window, queue: .main) { [weak self] _ in
      self?.windowClosed()
      onClosed()
    })
  }

  deinit {
    deadline?.cancel()
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }

  func setFullScreen(_ enabled: Bool, completion: @escaping (String?) -> Void) {
    // This channel scopes video fullscreen; system menu/green-button actions
    // stay with AppKit and do not acquire this presentation's native state.
    // Late route cleanup/entry must not restart presentation of a retiring view.
    if retiring { schedule { completion(nil) }; return }
    enqueue(enabled, completion: completion)
  }

  func prepareToClose(_ completion: @escaping (String?) -> Void) {
    retiring = true
    // Retirement owns the final native state. Pending route cleanup must not
    // exit a shared fullscreen Space ahead of the tab-aware close barrier.
    let presentations = requests.filter { $0.enabled != nil }
    requests.removeAll { $0.enabled != nil }
    schedule { for request in presentations { request.completion(nil) } }
    enqueue(nil, completion: completion)
  }

  func transitionWillStart() { transitioning = true }

  func transitionDidEnd() {
    transitioning = false
    pumpLater()
  }

  func windowClosed() {
    closed = true
    finishAll("Window closed during fullscreen transition.")
  }

  private func enqueue(_ enabled: Bool?, completion: @escaping (String?) -> Void) {
    guard !closed else { schedule { completion("Window is closed.") }; return }
    requests.append((enabled, completion))
    if deadline == nil {
      let timeout = DispatchWorkItem { [weak self] in
        // Failure is explicit: Dart must retain the native view rather than
        // destroy a controller still being used by an AppKit animation.
        self?.finishAll("Timed out waiting for fullscreen transition.")
      }
      deadline = timeout
      DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
    }
    pumpLater()
  }

  private func pumpLater() {
    if scheduled { return }
    scheduled = true
    schedule { [weak self] in
      guard let self = self else { return }
      self.scheduled = false
      self.pump()
    }
  }

  private func pump() {
    guard !closed, !transitioning else { return }
    while let request = requests.first {
      let fullscreen = isFullScreen()
      let enabled: Bool
      if let requested = request.enabled {
        if requested {
          // Sample only once, after any existing AppKit animation finishes.
          // Repeated entries must not overwrite the original window state.
          if playbackWasFullScreen == nil { playbackWasFullScreen = fullscreen }
          enabled = true
        } else {
          // Only undo a native entry made by this video presentation. Preserve
          // pre-existing fullscreen, and never reverse a user's system exit.
          enabled = playbackWasFullScreen == false ? false : fullscreen
        }
      } else {
        // AppKit closes one native tab without changing the surviving tabs' Space.
        // An isolated fullscreen window still needs the original exit barrier.
        enabled = fullscreen && hasOtherTabbedWindows()
      }
      if enabled != fullscreen {
        transitioning = true
        toggle()
        return
      }
      if request.enabled == false { playbackWasFullScreen = nil }
      requests.removeFirst().completion(nil)
    }
    deadline?.cancel()
    deadline = nil
  }

  private func finishAll(_ error: String) {
    deadline?.cancel()
    deadline = nil
    let pending = requests
    requests.removeAll()
    // Notification delivery may be inside an SDK FFI stack too.
    schedule { for request in pending { request.completion(error) } }
  }
}

// Native presentation preferences are shared across accounts, with one record
// per role. Smoke builds use no persistent state or production window geometry.
final class MiniPlaybackPresentation {
  private static var active: Set<ObjectIdentifier> = []
  static func contains(_ window: NSWindow) -> Bool { active.contains(ObjectIdentifier(window)) }
  private weak var window: NSWindow?
  private let identity: ObjectIdentifier
  private let style: NSWindow.StyleMask
  private let minimum: NSSize
  private let level: NSWindow.Level
  private let zoomed: Bool
  private var normalFrame: NSRect
  private var observers: [NSObjectProtocol] = []
  private var restored = false
  private let key = "bilisail.windowGeometry.v1.miniPlayer"
  private let defaults: UserDefaults

  init(window: NSWindow, defaults: UserDefaults = .standard) {
    self.window = window
    self.defaults = defaults
    identity = ObjectIdentifier(window)
    style = window.styleMask
    minimum = window.minSize
    level = window.level
    zoomed = window.isZoomed
    normalFrame = window.frame
    Self.active.insert(identity)
    if zoomed { window.zoom(nil); normalFrame = window.frame }
    window.minSize = NSSize(width: 240, height: 135)
    window.styleMask.remove(.titled)
    window.level = .floating
    var frame = NSRect(x: normalFrame.maxX - 400, y: normalFrame.maxY - 225, width: 400, height: 225)
    if let values = defaults.array(forKey: key) as? [Double], values.count == 4 {
      frame = NSRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
    if let fitted = PlaybackGeometryTracker.fitToVisibleScreen(frame) {
      window.setFrame(fitted, display: true)
    }
    for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
      observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
        self?.save()
      })
    }
    observers.append(NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification, object: window, queue: .main
    ) { [weak self] _ in self?.retire() })
  }

  private func save() {
    guard let window = window, !window.isMiniaturized, PlaybackGeometryTracker.valid(window.frame) else { return }
    let frame = window.frame
    defaults.set([Double(frame.minX), Double(frame.minY), Double(frame.width), Double(frame.height)], forKey: key)
  }

  func restore() {
    guard !restored else { return }
    finish()
    if let window = window {
      window.styleMask = style
      window.minSize = minimum
      window.level = level
      window.setFrame(normalFrame, display: true)
      if zoomed && !window.isZoomed { window.zoom(nil) }
    }
    Self.active.remove(identity)
  }

  // Destruction/NSWindow close only releases tracking. Restoring is an explicit
  // user action and must never run after FlutterViewController disposal.
  func retire() {
    guard !restored else { return }
    finish()
    Self.active.remove(identity)
  }

  private func finish() {
    save()
    restored = true
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    observers.removeAll()
  }

  deinit { retire() }
}

private final class PersistentWindowGeometry {
  private var tracker: PlaybackGeometryTracker?
  private var normalFrame: NSRect?
  private var maximized = false
  private let key: String
  private let defaults: UserDefaults?

  init(window: NSWindow, role: String) {
    key = "bilisail.windowGeometry.v1.\(role)"
    defaults = ProcessInfo.processInfo.arguments.contains("--bilisail-release-smoke")
      ? nil : UserDefaults.standard
    if let saved = defaults?.dictionary(forKey: key),
       let version = saved["version"] as? Int, version == 1,
       let values = saved["normal"] as? [Double], values.count == 4,
       let zoomed = saved["maximized"] as? Bool {
      let frame = NSRect(x: values[0], y: values[1], width: values[2], height: values[3])
      // Saved bounds include the title bar, while the minimum is in content points.
      let minimum = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).size
      if let fitted = PlaybackGeometryTracker.fitToVisibleScreen(frame, minimum: minimum) {
        normalFrame = fitted
        maximized = zoomed
        window.setFrame(fitted, display: false)
      }
    }
    // Seed the ordinary rectangle before zooming; never replace it with the
    // visible zoomed frame. Observers are installed after restore completes.
    if normalFrame == nil { normalFrame = window.frame }
    if maximized && !window.isZoomed { window.zoom(nil) }
    tracker = PlaybackGeometryTracker(window: window) { [weak self] frame, zoomed in
      guard let self = self else { return }
      if let frame = frame { self.normalFrame = frame }
      self.maximized = zoomed
      self.save()
    }
  }

  private func save() {
    guard let frame = normalFrame, PlaybackGeometryTracker.valid(frame) else { return }
    let record: [String: Any] = [
      "version": 1, "normal": [Double(frame.minX), Double(frame.minY),
                                 Double(frame.width), Double(frame.height)],
      "maximized": maximized,
    ]
    if let previous = defaults?.dictionary(forKey: key),
       NSDictionary(dictionary: previous).isEqual(to: record) { return }
    defaults?.set(record, forKey: key)
  }

  func capture() { tracker?.capture() }
  func detach() {
    tracker?.capture()
    tracker?.detach()
    tracker = nil
  }
  deinit { detach() }
}

// Frame coordinates stay in Cocoa desktop points. Preserve normal bounds while
// zoomed, miniaturized, or transitioning to/from native fullscreen.
private final class PlaybackGeometryTracker {
  private weak var window: NSWindow?
  private let onCapture: (NSRect?, Bool) -> Void
  private var observers: [NSObjectProtocol] = []
  private var fullscreenTransition = false

  init(window: NSWindow, onCapture: @escaping (NSRect?, Bool) -> Void) {
    self.window = window
    self.onCapture = onCapture
    let center = NotificationCenter.default
    for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                 NSWindow.willMiniaturizeNotification] {
      observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
        self?.capture()
      })
    }
    observers.append(center.addObserver(forName: NSWindow.willEnterFullScreenNotification,
                                       object: window, queue: .main) { [weak self] _ in
      self?.capture()
      self?.fullscreenTransition = true
    })
    observers.append(center.addObserver(forName: NSWindow.willExitFullScreenNotification,
                                       object: window, queue: .main) { [weak self] _ in
      self?.fullscreenTransition = true
    })
    observers.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification,
                                       object: window, queue: .main) { [weak self] _ in
      self?.fullscreenTransition = false
      self?.capture()
    })
    observers.append(center.addObserver(forName: NSWindow.willCloseNotification,
                                       object: window, queue: .main) { [weak self] _ in
      self?.capture()
      self?.detach()
    })
    capture()
  }

  func capture() {
    guard let window = window, !fullscreenTransition,
          !MiniPlaybackPresentation.contains(window),
          !window.isMiniaturized,
          !window.styleMask.contains(.fullScreen), Self.valid(window.frame) else { return }
    onCapture(window.isZoomed ? nil : window.frame, window.isZoomed)
  }

  static func valid(_ frame: NSRect) -> Bool {
    frame.origin.x.isFinite && frame.origin.y.isFinite &&
      frame.width.isFinite && frame.height.isFinite &&
      abs(frame.origin.x) <= 1_000_000 && abs(frame.origin.y) <= 1_000_000 &&
      frame.width >= 100 && frame.height >= 100 &&
      frame.width <= 100_000 && frame.height <= 100_000
  }

  static func fitToVisibleScreen(_ saved: NSRect, minimum: NSSize = .zero) -> NSRect? {
    guard valid(saved), !NSScreen.screens.isEmpty else { return nil }
    // Prefer overlap; after a display is removed choose the nearest work area.
    let screen = NSScreen.screens.min { first, second in
      func score(_ screen: NSScreen) -> CGFloat {
        let area = saved.intersection(screen.visibleFrame)
        if !area.isNull && !area.isEmpty { return -(area.width * area.height) }
        return hypot(saved.midX - screen.visibleFrame.midX, saved.midY - screen.visibleFrame.midY)
      }
      return score(first) < score(second)
    }
    guard let work = screen?.visibleFrame, valid(work) else { return nil }
    let width = min(max(saved.width, minimum.width), work.width)
    let height = min(max(saved.height, minimum.height), work.height)
    return NSRect(x: max(work.minX, min(saved.minX, work.maxX - width)),
                  y: max(work.minY, min(saved.minY, work.maxY - height)),
                  width: width, height: height)
  }

  func detach() {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers.removeAll()
    window = nil
  }

  deinit { detach() }
}

final class PlaybackTitlebarBack: NSTitlebarAccessoryViewController {
  let backButton = NSButton(title: "‹", target: nil, action: nil)
  private let homeButton = NSButton(title: "⌂", target: nil, action: nil)
  private weak var playbackWindow: NSWindow?
  private let onBack: () -> Void
  private let onHome: () -> Void
  private var observers: [NSObjectProtocol] = []

  init(window: NSWindow, onBack: @escaping () -> Void, onHome: @escaping () -> Void) {
    self.playbackWindow = window
    self.onBack = onBack
    self.onHome = onHome
    super.init(nibName: nil, bundle: nil)
    // AppKit's layout setter can consult the view. Install the programmatic
    // view first so it never falls back to loading a nib for this subclass.
    view = NSView(frame: NSRect(x: 0, y: 0, width: 36, height: 28))
    layoutAttribute = .left
    backButton.frame = NSRect(x: 3, y: 3, width: 30, height: 22)
    backButton.bezelStyle = .texturedRounded
    backButton.font = .systemFont(ofSize: 20)
    backButton.setAccessibilityLabel("返回上一视频或浏览窗口")
    backButton.toolTip = "返回上一视频或浏览窗口"
    backButton.target = self
    backButton.action = #selector(back)
    view.addSubview(backButton)
    homeButton.frame = NSRect(x: 37, y: 3, width: 30, height: 22)
    homeButton.bezelStyle = .texturedRounded
    homeButton.image = NSImage(systemSymbolName: "house", accessibilityDescription: "回到主页")
    homeButton.imagePosition = .imageOnly
    homeButton.setAccessibilityLabel("回到主页")
    homeButton.toolTip = "回到主页"
    homeButton.target = self
    homeButton.action = #selector(home)
    homeButton.isHidden = true
    view.addSubview(homeButton)
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: NSWindow.willEnterFullScreenNotification,
                                       object: window, queue: .main) { [weak self] _ in
      self?.view.isHidden = true
    })
    observers.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification,
                                       object: window, queue: .main) { [weak self] _ in
      self?.view.isHidden = false
    })
  }

  required init?(coder: NSCoder) { return nil }

  func configure(enabled: Bool, showHome: Bool) {
    backButton.isEnabled = enabled
    homeButton.isEnabled = enabled
    homeButton.isHidden = !showHome
    // A left/right accessory owns only its width; AppKit owns its height.
    // Do not reset the live titlebar's height or trigger redundant layout.
    let width: CGFloat = showHome ? 72 : 36
    if view.frame.width != width {
      view.setFrameSize(NSSize(width: width, height: view.frame.height))
    }
  }

  @objc private func back() {
    // A double click is one navigation action, matching the Windows caption.
    if let event = NSApp.currentEvent,
       event.type == .leftMouseDown || event.type == .leftMouseUp,
       event.clickCount > 1 { return }
    onBack()
  }

  @objc private func home() {
    if let event = NSApp.currentEvent,
       event.type == .leftMouseDown || event.type == .leftMouseUp,
       event.clickCount > 1 { return }
    onHome()
  }

  func detach() {
    guard let window = playbackWindow else { return }
    if let index = window.titlebarAccessoryViewControllers.firstIndex(where: { $0 === self }) {
      window.removeTitlebarAccessoryViewController(at: index)
    }
    playbackWindow = nil
  }

  deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }
}
