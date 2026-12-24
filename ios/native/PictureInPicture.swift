import AVFoundation
import AVKit
import Flutter
import UIKit

/// Owned by the media-kit plugin in this engine. No player, network request
/// or private AVKit API is needed. The renderer publishes immutable IOSurfaces.
@available(iOS 15.0, *)
final class PictureInPictureBridge: NSObject, AVPictureInPictureControllerDelegate,
  AVPictureInPictureSampleBufferPlaybackDelegate {
  private typealias Arguments = [String: Any]
  private let channel: FlutterMethodChannel
  private let manager: VideoOutputManager
  private weak var output: VideoOutput?
  private var controller: AVPictureInPictureController?
  private var observation: NSKeyValueObservation?
  private var layer: AVSampleBufferDisplayLayer?
  private var pending: FlutterResult?
  private var request = 0
  private var started = false
  private var restoring = false
  private var duration = CMTime.zero
  private var live = false
  private var playing = false
  private var frameCount = 0
  private var probe = false

  init(messenger: FlutterBinaryMessenger, manager: VideoOutputManager) {
    channel = FlutterMethodChannel(name: "bilisail/picture_in_picture", binaryMessenger: messenger)
    self.manager = manager
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(false); return }
      self.handle(call, result)
    }
    NotificationCenter.default.addObserver(self, selector: #selector(resume),
      name: UIApplication.didBecomeActiveNotification, object: nil)
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? Arguments ?? [:]
    switch call.method {
    case "isSupported":
      result(AVPictureInPictureController.isPictureInPictureSupported())
    case "enter":
      begin(args, result, probe: false)
    #if targetEnvironment(simulator) && DEBUG
    case "probe":
      begin(args, result, probe: true)
    #endif
    case "update", "stop":
      if args["request"] as? Int == request {
        if call.method == "stop" { finish(notify: false) } else { update(args) }
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func begin(_ args: Arguments, _ result: @escaping FlutterResult, probe: Bool) {
    guard layer == nil, probe || AVPictureInPictureController.isPictureInPictureSupported(),
      let token = args["request"] as? Int,
      let handle = args["handle"] as? Int64,
      let output = manager.output(for: handle),
      let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
        .first(where: { $0.activationState == .foregroundActive })?.windows.first(where: { $0.isKeyWindow }),
      let view = window.rootViewController?.view
    else { result(false); return }

    let layer = AVSampleBufferDisplayLayer()
    var clock: CMTimebase?
    guard CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault,
      sourceClock: CMClockGetHostTimeClock(), timebaseOut: &clock) == noErr,
      let timebase = clock else { result(false); return }
    layer.controlTimebase = timebase
    layer.videoGravity = .resizeAspect
    if let rect = args["rect"] as? [Double], rect.count == 4 {
      layer.frame = CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
    } else {
      layer.frame = CGRect(x: 0, y: view.safeAreaInsets.top, width: view.bounds.width,
        height: view.bounds.width * 9 / 16)
    }
    view.layer.addSublayer(layer)
    self.layer = layer
    self.output = output
    self.probe = probe
    pending = result
    request = token
    frameCount = 0
    update(args)
    output.pictureClosed = { [weak self] in self?.finish(notify: true) }
    output.pictureFrame = { [weak self] buffer in self?.enqueue(buffer) }
    output.setPictureMode(true)
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak layer] in
      guard let self = self, layer != nil, layer === self.layer, self.pending != nil else { return }
      self.finish(notify: false)
    }
  }

  private func update(_ args: Arguments) {
    guard let timebase = layer?.controlTimebase else { return }
    live = args["live"] as? Bool ?? false
    duration = CMTime(value: args["duration"] as? Int64 ?? 0, timescale: 1000)
    let position = CMTime(value: args["position"] as? Int64 ?? 0, timescale: 1000)
    let rate = args["rate"] as? Double ?? 0
    if abs(CMTimebaseGetTime(timebase).seconds - position.seconds) > 0.35 {
      CMTimebaseSetTime(timebase, time: position)
    }
    if CMTimebaseGetRate(timebase) != rate { CMTimebaseSetRate(timebase, rate: rate) }
    playing = args["playing"] as? Bool ?? false
    controller?.invalidatePlaybackState()
  }

  private func enqueue(_ buffer: CVPixelBuffer) {
    guard let layer = layer, let clock = layer.controlTimebase else { return }
    if layer.status == .failed { layer.flush() }
    guard layer.isReadyForMoreMediaData else { return }
    var format: CMVideoFormatDescription?
    var sample: CMSampleBuffer?
    var timing = CMSampleTimingInfo(duration: .invalid,
      presentationTimeStamp: CMTimebaseGetTime(clock), decodeTimeStamp: .invalid)
    guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
      imageBuffer: buffer, formatDescriptionOut: &format) == noErr, let description = format,
      CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
        imageBuffer: buffer, formatDescription: description, sampleTiming: &timing,
        sampleBufferOut: &sample) == noErr, let frame = sample else { return }
    if let attachments = CMSampleBufferGetSampleAttachmentsArray(frame, createIfNecessary: true)
      as? [NSMutableDictionary] {
      attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
    }
    layer.enqueue(frame)
    frameCount += 1
    if probe {
      if frameCount >= 3 && layer.status == .rendering {
        pending?(true)
        pending = nil
        finish(notify: false)
      }
      return
    }
    guard controller == nil else { return }
    let source = AVPictureInPictureController.ContentSource(
      sampleBufferDisplayLayer: layer, playbackDelegate: self)
    let pip = AVPictureInPictureController(contentSource: source)
    controller = pip
    pip.delegate = self
    pip.requiresLinearPlayback = live
    observation = pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) {
      [weak self] pip, _ in
      DispatchQueue.main.async {
        guard let self = self, self.controller === pip, pip.isPictureInPicturePossible,
              self.pending != nil, self.observation != nil else { return }
        self.observation = nil
        pip.startPictureInPicture()
      }
    }
  }

  // Never recreate an OpenGL renderer while the app is in the background.
  private weak var deferredOutput: VideoOutput?
  @objc private func resume() {
    deferredOutput?.setPictureMode(false)
    deferredOutput = nil
  }

  private func finish(notify: Bool) {
    guard let layer = layer else { return }
    observation = nil
    controller?.delegate = nil
    controller?.stopPictureInPicture()
    controller = nil
    output?.pictureFrame = nil
    output?.pictureClosed = nil
    deferredOutput = output
    if UIApplication.shared.applicationState == .active { resume() }
    output = nil
    layer.flushAndRemoveImage()
    layer.removeFromSuperlayer()
    self.layer = nil
    pending?(false)
    pending = nil
    if notify && started && !restoring {
      channel.invokeMethod("closed", arguments: ["request": request])
    }
    started = false
    restoring = false
  }

  func pictureInPictureControllerDidStartPictureInPicture(_ pip: AVPictureInPictureController) {
    guard pip === controller else { return }
    started = true
    // Keep the source attached to the scene without obscuring Flutter controls.
    layer?.opacity = 0
    pending?(true)
    pending = nil
  }

  func pictureInPictureController(_ pip: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error) {
    if pip === controller { finish(notify: false) }
  }

  func pictureInPictureControllerDidStopPictureInPicture(_ pip: AVPictureInPictureController) {
    if pip === controller { finish(notify: true) }
  }

  func pictureInPictureController(_ pip: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
    guard pip === controller else { completion(false); return }
    restoring = true
    channel.invokeMethod("restore", arguments: ["request": request]) { response in
      completion(response as? Bool ?? false)
    }
  }

  func pictureInPictureController(_ pip: AVPictureInPictureController, setPlaying value: Bool) {
    guard pip === controller else { return }
    channel.invokeMethod("setPlaying", arguments: ["request": request, "playing": value])
  }

  func pictureInPictureControllerTimeRangeForPlayback(_ pip: AVPictureInPictureController) -> CMTimeRange {
    CMTimeRange(start: .zero, duration: live || duration.seconds <= 0 ? .positiveInfinity : duration)
  }

  func pictureInPictureControllerIsPlaybackPaused(_ pip: AVPictureInPictureController) -> Bool {
    !playing
  }

  func pictureInPictureController(_ pip: AVPictureInPictureController,
    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

  func pictureInPictureController(_ pip: AVPictureInPictureController, skipByInterval interval: CMTime,
    completionHandler completion: @escaping () -> Void) {
    guard pip === controller, !live, interval.seconds.isFinite else { completion(); return }
    channel.invokeMethod("skip", arguments: [
      "request": request, "delta": Int(interval.seconds * 1000)
    ]) { _ in completion() }
  }
}
