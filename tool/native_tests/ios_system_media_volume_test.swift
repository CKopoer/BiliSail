import Dispatch
import Foundation

typealias FlutterResult = (Any?) -> Void
struct FlutterMethodCall { let method: String; let arguments: Any? }
struct FlutterError { let code: String; let message: String; let details: Any? }
let FlutterMethodNotImplemented = "not-implemented"
final class FlutterBinaryMessenger {
  var invoke: ((FlutterMethodCall, @escaping FlutterResult) -> Void)!
}
struct FlutterMethodChannel {
  let name: String
  let binaryMessenger: FlutterBinaryMessenger
  func setMethodCallHandler(_ handler: @escaping (FlutterMethodCall, @escaping FlutterResult) -> Void) {
    binaryMessenger.invoke = handler
  }
}

final class AVAudioSession {
  static let session = AVAudioSession()
  static func sharedInstance() -> AVAudioSession { session }
  var outputVolume: Float = 0.25
}
final class UIApplication {
  static let shared = UIApplication()
  let connectedScenes: [Any] = [UIWindowScene()]
}
final class UIWindowScene {
  enum State { case foregroundActive }
  let activationState = State.foregroundActive
  let keyWindow: UIWindow? = UIWindow()
}
final class UIWindow {
  func addSubview(_ view: MPVolumeView) { view.superview = self }
}
final class UISlider {
  var isEnabled = false
  var writes: [Float] = []
  var value: Float = 0 { didSet { writes.append(value) } }
}
final class MPVolumeView {
  static var current: MPVolumeView!
  var superview: UIWindow?
  var subviews: [Any] = []
  var isUserInteractionEnabled = true
  var accessibilityElementsHidden = false
  init(frame: CGRect) { Self.current = self }
  func layoutIfNeeded() {}
  func removeFromSuperview() { superview = nil }
}

// PRODUCTION_HANDLER

let messenger = FlutterBinaryMessenger()
private let handler = SystemMediaVolumeHandler(messenger: messenger)
let slider = UISlider()
let read = FlutterMethodCall(method: "get", arguments: nil)
var reads = 0

func checkUnavailableRoute() {
  precondition(MPVolumeView.current.superview == nil, "Release the hardware volume HUD after a swipe")
  slider.isEnabled = false
  let dartTimeout = DispatchTime.now() + .seconds(2)
  messenger.invoke(read) { response in
    reads += 1
    precondition((response as? FlutterError)?.code == "volume_unavailable")
    precondition(DispatchTime.now() < dartTimeout)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
      precondition(MPVolumeView.current.superview == nil)
      precondition(reads == 2 && slider.writes == [0.75])
      exit(0)
    }
  }
}

// Like PlayerSwipeControls, write as soon as the initial read returns.
messenger.invoke(read) { response in
  reads += 1
  guard let start = response as? Double else { preconditionFailure("First read failed") }
  messenger.invoke(FlutterMethodCall(method: "set", arguments: start + 0.25)) { error in
    precondition(error == nil, "First swipe failed before MediaPlayer enabled the slider")
    precondition(slider.writes == [0.75], "Use the current volume when the slider is ready")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { checkUnavailableRoute() }
  }
}
let view = MPVolumeView.current!
view.subviews = [slider]
DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
  precondition(view.superview != nil, "Detached the volume control during preparation")
  precondition(reads == 0 && slider.writes.isEmpty)
  AVAudioSession.session.outputVolume = 0.5
  slider.isEnabled = true
}
dispatchMain()
