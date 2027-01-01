import AVFoundation
import Darwin
import Metal
import QuartzCore
#if os(macOS)
import AppKit
import FlutterMacOS
private typealias AppleView = NSView
#else
import Flutter
import UIKit
private typealias AppleView = UIView
#endif

// The original platform-view path remains available in compatibility mode.
// Independent planes live below Flutter and follow its hole in backing pixels.
final class AppleVideoSurface: NSObject, FlutterPlatformViewFactory {
  private var layers: [Int64: PlaybackMetalLayer] = [:]
  private var planes: [Int64: VideoPlane] = [:]
  private var pressureFallbacks: Int64 = 0
  private let controllerForView: (Int64) -> FlutterViewController?

  #if os(macOS)
  static func register(engine: FlutterEngine) {
    let registrar = engine.registrar(forPlugin: "BiliSailAppleVideo")
    let factory = AppleVideoSurface { [weak engine] viewID in
      for window in NSApp.windows {
        guard let controller = window.contentViewController as? FlutterViewController,
              controller.engine === engine, controller.viewIdentifier == viewID else { continue }
        return controller
      }
      return nil
    }
    registrar.register(factory, withId: "bilisail/hdr_video")
    factory.listen(on: engine.binaryMessenger)
  }
  #else
  static func register(registrar: FlutterPluginRegistrar) {
    let factory = AppleVideoSurface { [weak registrar] _ in
      registrar?.viewController as? FlutterViewController
    }
    registrar.register(factory, withId: "bilisail/hdr_video")
    factory.listen(on: registrar.messenger())
  }
  #endif

  private init(controllerForView: @escaping (Int64) -> FlutterViewController?) {
    self.controllerForView = controllerForView
  }

  private func displayTransfer(_ view: Int64) -> String? {
    #if os(macOS)
    guard let screen = controllerForView(view)?.view.window?.screen else { return nil }
    return screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1 ? "pq" : "srgb"
    #else
    guard let screen = controllerForView(view)?.viewIfLoaded?.window?.windowScene?.screen else { return nil }
    #if !targetEnvironment(simulator)
    if #available(iOS 16.0, *), screen.potentialEDRHeadroom > 1 { return "pq" }
    #endif
    return "srgb"
    #endif
  }

  private func listen(on messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "bilisail/hdr_video", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "supported":
        guard let view = args?["view"] as? NSNumber else { result(nil); return }
        let display = self.displayTransfer(view.int64Value)
        if display != nil, args?["layered"] as? Bool == true, args?["transfer"] as? String == "srgb" {
          result("srgb")
        } else {
          result(display)
        }
      case "create":
        guard let width = args?["width"] as? Int, let height = args?["height"] as? Int,
              (2...16384).contains(width), (2...16384).contains(height),
              let view = args?["view"] as? NSNumber,
              let supported = self.displayTransfer(view.int64Value),
              let transfer = args?["transfer"] as? String else { result(nil); return }
        let layered = args?["layered"] as? Bool == true
        if args?["direct"] as? Bool == true {
          guard layered, transfer == "srgb" ||
            (supported == "pq" && (transfer == "pq" || transfer == "hlg")) else { result(nil); return }
          let sink = SampleBufferSink(transfer: transfer)
          let id = Int64(Int(bitPattern: Unmanaged.passUnretained(sink).toOpaque()))
          self.planes[id] = VideoPlane(layer: sink.layer, sink: sink)
          result(id)
          return
        }
        guard transfer == "srgb" || transfer == supported,
              let device = MTLCreateSystemDefaultDevice() else { result(nil); return }
        let layer = PlaybackMetalLayer()
        layer.device = device
        // Start with SDR. Only a successful Vulkan colorspace negotiation can
        // change this to a tagged high precision HDR swapchain.
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        // MoltenVK derives the natural swapchain extent from bounds × contentsScale.
        // Keep that extent equal to the drawable size mpv reads on reconfiguration.
        layer.contentsScale = 1
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        layer.drawableSize = layer.bounds.size
        if #available(iOS 16.0, macOS 10.11, *) {
          layer.wantsExtendedDynamicRangeContent = transfer == "pq"
        }
        let id = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        self.layers[id] = layer
        if layered { self.planes[id] = VideoPlane(layer: layer) }
        result(id)
      case "place":
        guard let args = args, let id = args["id"] as? NSNumber,
              let plane = self.planes[id.int64Value], let view = args["view"] as? NSNumber,
              let controller = self.controllerForView(view.int64Value)
        else { result(false); return }
        result(plane.place(in: controller, arguments: args))
      case "hide":
        if let id = args?["id"] as? NSNumber, let owner = args?["owner"] as? NSNumber {
          self.planes[id.int64Value]?.hide(owner: owner.int64Value)
        }
        result(nil)
      case "matches":
        guard let id = (args?["id"] as? NSNumber)?.int64Value else { result(false); return }
        let transfer = args?["transfer"] as? String
        if let plane = self.planes[id], let sink = plane.sink {
          result(plane.isInWindow && sink.matches(transfer))
        } else if let layer = self.layers[id] {
          result(layer.isInWindow && layer.matchesPresented(transfer ?? layer.transfer ?? ""))
        } else { result(false) }
      case "attached":
        guard let id = (call.arguments as? NSNumber)?.int64Value else { result(false); return }
        result(self.planes[id]?.isInWindow ?? self.layers[id]?.isInWindow ?? false)
      case "rejected":
        guard let id = (call.arguments as? NSNumber)?.int64Value else { result(true); return }
        result(self.planes[id]?.sink?.rejected ?? true)
      case "measure":
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { result(nil); return }
        let active = self.planes.values.filter { $0.isInWindow }
        let sink = active.first?.sink
        let user = Int64(usage.ru_utime.tv_sec) * 1000000 + Int64(usage.ru_utime.tv_usec)
        let system = Int64(usage.ru_stime.tv_sec) * 1000000 + Int64(usage.ru_stime.tv_usec)
        let counters = ["cpuUs": user + system, "attached": Int64(active.count),
                        "submitted": Int64(sink?.acceptedFrames ?? 0), "skipped": Int64(sink?.skippedFrames ?? 0),
                        "pressureFallbacks": self.pressureFallbacks]
        if #available(iOS 17.4, macOS 14.4, *), let sink = sink {
          sink.layer.sampleBufferRenderer.loadVideoPerformanceMetrics { metrics in
            DispatchQueue.main.async {
              var measured = counters
              if let metrics = metrics {
                measured["rendererFrames"] = Int64(metrics.totalNumberOfFrames)
                measured["rendererDrops"] = Int64(metrics.numberOfDroppedFrames)
              }
              result(measured)
            }
          }
        } else {
          result(counters)
        }
      case "describe":
        guard let id = (call.arguments as? NSNumber)?.int64Value else { result(nil); return }
        result(self.planes[id]?.sink?.outputDescription ?? self.layers[id]?.outputDescription)
      case "geometry":
        result(self.layers.values.compactMap { $0.presentationGeometry } +
               self.planes.values.compactMap { $0.sampleGeometry })
      case "release":
        if let id = call.arguments as? NSNumber {
          if let plane = self.planes.removeValue(forKey: id.int64Value) {
            if plane.sink?.backpressured == true { self.pressureFallbacks += 1 }
            plane.release()
          }
          self.layers.removeValue(forKey: id.int64Value)?.removeFromSuperlayer()
        }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  #if os(macOS)
  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? { FlutterStandardMessageCodec.sharedInstance() }
  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    MetalHost(target: (args as? NSNumber).flatMap { layers[$0.int64Value] })
  }
  #else
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    MetalHost(target: (args as? NSNumber).flatMap { layers[$0.int64Value] })
  }
  #endif
}

// One non-interactive container per Flutter view. Keep the window opaque and
// restore the foreground when the last player leaves this view.
private final class VideoBackground: AppleView {
  private weak var controller: FlutterViewController?
  #if os(macOS)
  private let original: NSColor?
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  #else
  private let original: UIColor?
  private let wasOpaque: Bool
  #endif

  static func forView(_ controller: FlutterViewController) -> VideoBackground? {
    #if os(macOS)
    let parent = controller.view
    #else
    guard let parent = controller.view.superview else { return nil }
    #endif
    if let background = parent.subviews.compactMap({ $0 as? VideoBackground })
        .first(where: { $0.controller === controller }) {
      return background
    }
    return VideoBackground(controller: controller, parent: parent)
  }

  private init(controller: FlutterViewController, parent: AppleView) {
    self.controller = controller
    #if os(macOS)
    original = controller.backgroundColor
    super.init(frame: parent.bounds)
    wantsLayer = true
    autoresizingMask = [.width, .height]
    controller.backgroundColor = .clear
    parent.addSubview(self, positioned: .below, relativeTo: nil)
    #else
    let foreground = controller.view!
    original = foreground.backgroundColor
    wasOpaque = controller.isViewOpaque
    super.init(frame: foreground.frame)
    isUserInteractionEnabled = false
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
    clipsToBounds = true
    controller.isViewOpaque = false
    foreground.backgroundColor = .clear
    parent.insertSubview(self, belowSubview: foreground)
    #endif
  }

  required init?(coder: NSCoder) { return nil }

  func removeIfEmpty() {
    guard subviews.isEmpty else { return }
    #if os(macOS)
    controller?.backgroundColor = original ?? .black
    #else
    controller?.view.backgroundColor = original
    controller?.isViewOpaque = wasOpaque
    #endif
    removeFromSuperview()
  }
}

private final class VideoPlane {
  private struct Placement {
    weak var controller: FlutterViewController?
    let pixels: CGRect
  }

  let sink: SampleBufferSink?
  private let layer: CALayer
  private let host = MetalHost(target: nil)
  private var placements: [Int64: Placement] = [:]
  var isInWindow: Bool { host.window != nil && layer.superlayer != nil }

  init(layer: CALayer, sink: SampleBufferSink? = nil) {
    self.layer = layer
    self.sink = sink
    (layer as? PlaybackMetalLayer)?.host = host
    #if os(macOS)
    host.layer?.addSublayer(layer)
    #else
    host.layer.addSublayer(layer)
    #endif
  }

  func place(in controller: FlutterViewController, arguments: [String: Any]) -> Bool {
    guard let newOwner = arguments["owner"] as? NSNumber,
          let x = arguments["x"] as? NSNumber, let y = arguments["y"] as? NSNumber,
          let width = arguments["width"] as? NSNumber, let height = arguments["height"] as? NSNumber,
          width.intValue > 0, height.intValue > 0, controller.view.window != nil else { return false }
    let pixels = CGRect(x: CGFloat(x.doubleValue), y: CGFloat(y.doubleValue),
                        width: CGFloat(width.doubleValue), height: CGFloat(height.doubleValue))
    placements[newOwner.int64Value] = Placement(controller: controller, pixels: pixels)
    return updatePlacement()
  }

  // A retained inline viewport may not repaint when a fullscreen route leaves.
  // Keep the last rectangle of every mounted owner, without retaining windows.
  private func updatePlacement() -> Bool {
    placements = placements.filter { $0.value.controller?.view.window != nil }
    guard let latest = placements.max(by: { $0.key < $1.key })?.value,
          let controller = latest.controller, let window = controller.view.window,
          let parent = VideoBackground.forView(controller) else {
      detach()
      return false
    }
    #if os(macOS)
    let scale = window.backingScaleFactor
    #else
    let scale = window.screen.scale
    parent.frame = controller.view.frame
    #endif
    let rect = latest.pixels.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if host.superview !== parent {
      detach()
      parent.addSubview(host)
    }
    host.frame = rect
    if let metal = layer as? PlaybackMetalLayer {
      // Flutter already fitted the picture and snapped all four edges. A
      // second aspect fit can uncover a fraction of a pixel inside the hole.
      fit(metal, host.bounds, fitted: true)
    } else {
      layer.contentsScale = scale
      layer.frame = host.bounds
    }
    CATransaction.commit()
    return isInWindow
  }

  var sampleGeometry: [String: [CGFloat]]? {
    guard isInWindow, sink != nil else { return nil }
    return ["host": [host.bounds.width, host.bounds.height],
            "frame": [layer.frame.minX, layer.frame.minY, layer.frame.maxX, layer.frame.maxY]]
  }

  private func detach() {
    let background = host.superview as? VideoBackground
    host.removeFromSuperview()
    background?.removeIfEmpty()
  }
  func hide(owner: Int64) {
    if placements.removeValue(forKey: owner) != nil { _ = updatePlacement() }
  }
  func release() {
    placements.removeAll()
    detach()
    sink?.close()
    layer.removeFromSuperlayer()
  }
}

// The new renderer supports submission directly from mpv's VO thread. On
// earlier systems keep at most one pending sample while the main thread is busy.
private final class SampleBufferSink: NSObject {
  let layer = AVSampleBufferDisplayLayer()
  private var backgroundRenderer: AVQueuedSampleBufferRendering?
  private let transfer: String
  private let lock = NSLock()
  private var pending: CMSampleBuffer?
  private var scheduled = false
  private var closed = false
  private var failed = false
  private var accepted = 0
  private var skipped = 0
  private var reset = false
  private var recentSkips: UInt64 = 0
  private var recentCount = 0
  private var lastDeadline: Double?
  private var overloaded = false

  var backpressured: Bool {
    lock.lock()
    defer { lock.unlock() }
    return overloaded
  }

  // One bit per actual decoded sample. Ignore partial windows after a seek,
  // pause or stall. Keep presenting until the normal display poll moves this
  // session to Metal, so a busy renderer never stops playback on its own.
  private func observe(_ sample: CMSampleBuffer, skippedFrame: Bool) {
    if skippedFrame { skipped += 1 }
    if overloaded { return }
    let deadline = CMSampleBufferGetPresentationTimeStamp(sample).seconds
    if let previous = lastDeadline, abs(deadline - previous) > 0.25 {
      recentSkips = 0
      recentCount = 0
    }
    lastDeadline = deadline
    recentSkips = (recentSkips << 1) & ((UInt64(1) << 60) - 1)
    if skippedFrame { recentSkips |= 1 }
    recentCount = min(60, recentCount + 1)
    overloaded = recentCount == 60 && recentSkips.nonzeroBitCount >= 12
  }

  var rejected: Bool {
    lock.lock()
    defer { lock.unlock() }
    return failed || closed
  }

  var skippedFrames: Int {
    lock.lock()
    defer { lock.unlock() }
    return skipped
  }

  var acceptedFrames: Int {
    lock.lock()
    defer { lock.unlock() }
    return accepted
  }

  init(transfer: String) {
    self.transfer = transfer
    super.init()
    layer.videoGravity = .resize
    if #available(iOS 17, macOS 14, *) {
      backgroundRenderer = layer.sampleBufferRenderer
    }
  }

  @objc(bilisailSubmit:transfer:)
  func submit(_ sample: CMSampleBuffer?, transfer: String) {
    lock.lock()
    defer { lock.unlock() }
    guard !closed && !failed else { return }
    guard let sample = sample, transfer == self.transfer else {
      pending = nil
      failed = true
      return
    }
    if let renderer = backgroundRenderer {
      let ready = renderer.isReadyForMoreMediaData
      observe(sample, skippedFrame: !ready)
      if !ready { return }
      renderer.enqueue(sample)
      accepted += 1
      return
    }
    observe(sample, skippedFrame: pending != nil)
    pending = sample
    if !scheduled {
      scheduled = true
      DispatchQueue.main.async { [weak self] in self?.display() }
    }
  }

  @objc(bilisailReset)
  func resetFrame() {
    lock.lock()
    defer { lock.unlock() }
    if closed { return }
    recentSkips = 0
    recentCount = 0
    lastDeadline = nil
    if let renderer = backgroundRenderer {
      renderer.flush()
      return
    }
    pending = nil
    reset = true
  }

  private func display() {
    lock.lock()
    defer { lock.unlock() }
    let sample = pending
    pending = nil
    let flush = reset
    reset = false
    scheduled = false
    guard !closed else { return }
    if flush || layer.status == .failed { layer.flush() }
    guard let sample = sample else { return }
    if !layer.isReadyForMoreMediaData {
      // The next frame may never arrive while paused. Discard queued samples,
      // keeping the currently displayed image until the new one is ready.
      layer.flush()
    }
    layer.enqueue(sample)
    accepted += 1
  }

  func matches(_ expected: String?) -> Bool {
    lock.lock()
    let valid = !closed && !failed && !overloaded && accepted > 0
    lock.unlock()
    guard valid, expected == nil || expected == transfer,
          layer.status == .rendering else { return false }
    if #available(iOS 17.4, macOS 14.4, *) { return layer.isReadyForDisplay }
    return true
  }

  var outputDescription: String {
    lock.lock()
    defer { lock.unlock() }
    return "transfer=\(transfer) submissions=\(accepted) skipped=\(skipped) failed=\(failed) overloaded=\(overloaded) status=\(layer.status.rawValue)"
  }

  func close() {
    lock.lock()
    closed = true
    pending = nil
    lock.unlock()
    layer.flushAndRemoveImage()
  }
}

private final class PlaybackMetalLayer: CAMetalLayer {
  private let lock = NSLock()
  private var presentedTransfer: String?
  private var submittedSDR = false
  private var observedDrawables = 0
  private var droppedDrawables = 0
  weak var host: AppleView?
  var isInWindow: Bool { host?.window != nil && superlayer != nil }

  // Read on the platform thread by the playback probe, after presentation.
  var presentationGeometry: [String: [CGFloat]]? {
    guard isInWindow, let host = host else { return nil }
    return [
      "natural": [bounds.width * contentsScale, bounds.height * contentsScale],
      "drawable": [drawableSize.width, drawableSize.height],
      "frame": [frame.minX, frame.minY, frame.maxX, frame.maxY],
      "host": [host.bounds.width, host.bounds.height],
    ]
  }

  var transfer: String? {
    if colorspace?.name == CGColorSpace.sRGB { return "srgb" }
    if #available(iOS 16.0, macOS 10.15, *), wantsExtendedDynamicRangeContent,
       colorspace?.name == CGColorSpace.itur_2100_PQ,
       [.rgb10a2Unorm, .bgr10a2Unorm, .rgba16Float].contains(pixelFormat) {
      return "pq"
    }
    return nil
  }

  var outputDescription: String {
    lock.lock()
    let presented = presentedTransfer ?? "pending"
    let counts = "\(observedDrawables)/\(droppedDrawables) submittedSDR=\(submittedSDR)"
    lock.unlock()
    return "attached=\(isInWindow) observed/dropped=\(counts) format=\(pixelFormat.rawValue) transfer=\(transfer ?? "unknown") presented=\(presented)"
  }

  func matchesPresented(_ expected: String) -> Bool {
    guard transfer == expected else { return false }
    lock.lock()
    defer { lock.unlock() }
    return presentedTransfer == expected || (expected == "srgb" && submittedSDR)
  }

  override func nextDrawable() -> CAMetalDrawable? {
    let drawable = super.nextDrawable()
    if let drawable = drawable, drawable.texture.width > 1, drawable.texture.height > 1,
       let space = transfer, !matchesPresented(space) {
      lock.lock()
      observedDrawables += 1
      lock.unlock()
      if space == "srgb" {
        // Metal simulators do not implement presentation timestamps. Track the
        // swapchain's actual present call for SDR, including paused playback.
        return SubmittedDrawable(drawable) { [weak self] in
          guard let self = self else { return }
          self.lock.lock()
          self.submittedSDR = true
          self.lock.unlock()
        }
      }
      #if !targetEnvironment(simulator)
      drawable.addPresentedHandler { [weak self] frame in
        guard let self = self else { return }
        self.lock.lock()
        if frame.presentedTime > 0 { self.presentedTransfer = space } else { self.droppedDrawables += 1 }
        self.lock.unlock()
      }
      #endif
    }
    return drawable
  }
}

// MoltenVK presents from its Metal command buffer's scheduled handler. Forward
// the first SDR drawable to Core Animation and observe precisely that handoff.
private final class SubmittedDrawable: NSObject, CAMetalDrawable {
  private let base: CAMetalDrawable
  private let submitted: () -> Void

  init(_ base: CAMetalDrawable, submitted: @escaping () -> Void) {
    self.base = base
    self.submitted = submitted
  }

  var texture: MTLTexture { base.texture }
  var layer: CAMetalLayer { base.layer }
  #if !targetEnvironment(simulator)
  var drawableID: Int { base.drawableID }
  var presentedTime: CFTimeInterval { base.presentedTime }
  func addPresentedHandler(_ block: @escaping MTLDrawablePresentedHandler) {
    base.addPresentedHandler(block)
  }
  #endif
  func present() { base.present(); submitted() }
  func present(at time: CFTimeInterval) { base.present(at: time); submitted() }
  func present(afterMinimumDuration duration: CFTimeInterval) {
    #if targetEnvironment(simulator)
    base.present()
    #else
    base.present(afterMinimumDuration: duration)
    #endif
    submitted()
  }
}

#if os(macOS)
private final class MetalHost: NSView {
  private let target: PlaybackMetalLayer?
  init(target: PlaybackMetalLayer?) {
    self.target = target
    super.init(frame: .zero)
    wantsLayer = true
    target?.host = self
    if let target = target { layer?.addSublayer(target) }
  }
  required init?(coder: NSCoder) { return nil }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func layout() {
    super.layout()
    if let target = target, target.superlayer === layer { fit(target, bounds) }
  }
}
#else
private final class MetalHost: UIView, FlutterPlatformView {
  private let target: PlaybackMetalLayer?
  init(target: PlaybackMetalLayer?) {
    self.target = target
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    target?.host = self
    if let target = target { layer.addSublayer(target) }
  }
  required init?(coder: NSCoder) { return nil }
  func view() -> UIView { self }
  override func layoutSubviews() {
    super.layoutSubviews()
    if let target = target, target.superlayer === layer { fit(target, bounds) }
  }
}
#endif

private func fit(_ target: PlaybackMetalLayer, _ bounds: CGRect, fitted: Bool = false) {
  guard !bounds.isEmpty else { return }
  // Resize only the composited image. Changing the Metal layer's bounds here
  // can shrink the swapchain while mpv still draws into a source-sized viewport.
  let sx = bounds.width / target.bounds.width
  let sy = bounds.height / target.bounds.height
  let scale = min(sx, sy)
  CATransaction.begin()
  CATransaction.setDisableActions(true)
  target.position = CGPoint(x: bounds.midX, y: bounds.midY)
  target.setAffineTransform(CGAffineTransform(scaleX: fitted ? sx : scale, y: fitted ? sy : scale))
  CATransaction.commit()
}
