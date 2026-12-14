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
    precondition(name == "bilisail/window_brightness")
    binaryMessenger.invoke = handler
  }
}

final class UIApplication {
  static let shared = UIApplication()
  static let didEnterBackgroundNotification = Notification.Name("didEnterBackground")
  var connectedScenes: [Any] = []
}
final class UIWindowScene {
  enum State { case foregroundActive, background }
  var activationState = State.foregroundActive
  let screen = UIScreen()
}
final class UIScreen {
  var brightness: CGFloat = 0.4
}

// PRODUCTION_HANDLER

let messenger = FlutterBinaryMessenger()
private let handler = WindowBrightnessHandler(messenger: messenger)
let scene = UIWindowScene()
let screen = scene.screen
UIApplication.shared.connectedScenes = [scene]

func call(_ method: String, owner: Int64 = 1, value: Double? = nil) -> Any? {
  var arguments = ["owner": NSNumber(value: owner)]
  if let value { arguments["value"] = NSNumber(value: value) }
  var replies: [Any?] = []
  messenger.invoke(FlutterMethodCall(method: method, arguments: arguments)) { replies.append($0) }
  precondition(replies.count == 1)
  return replies[0]
}

precondition(call("get") as? Double == 0.4)
precondition(call("set", value: 0.7) == nil && screen.brightness == 0.7)
precondition(call("set", owner: 2, value: 0.2) == nil && screen.brightness == 0.2)
precondition(call("reset", owner: 1) == nil && screen.brightness == 0.2)
precondition(call("reset", owner: 2) == nil && screen.brightness == 0.4)

precondition(call("set", value: 0.8) == nil)
screen.brightness = 0.3 // Control Center
precondition(call("reset") == nil && screen.brightness == 0.3)
precondition(call("set", value: 0.6) == nil)
screen.brightness = 0.5
precondition(call("set", value: 0.9) == nil)
precondition((call("set", value: .nan) as? FlutterError)?.code == "invalid_argument")
precondition(screen.brightness == 0.9)

scene.activationState = .background
NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
precondition(screen.brightness == 0.5)
precondition((call("set", value: 0.8) as? FlutterError)?.code == "brightness_unavailable")
precondition(screen.brightness == 0.5)
