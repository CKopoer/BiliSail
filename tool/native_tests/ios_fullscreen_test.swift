import Foundation

typealias FlutterResult = (Any?) -> Void
struct FlutterMethodCall { let method: String; let arguments: Any? }
let FlutterMethodNotImplemented = "not-implemented"
final class FlutterBinaryMessenger {
  var invoke: ((FlutterMethodCall, @escaping FlutterResult) -> Void)!
  var heights: [Double] = []
}
struct FlutterMethodChannel {
  let name: String
  let binaryMessenger: FlutterBinaryMessenger
  func setMethodCallHandler(_ handler: @escaping (FlutterMethodCall, @escaping FlutterResult) -> Void) {
    precondition(name == "bilisail/mobile_window")
    binaryMessenger.invoke = handler
  }
  func invokeMethod(_ name: String, arguments: Any?) {
    guard name == "statusBarHeightChanged", let height = arguments as? Double else {
      preconditionFailure("Unexpected status bar report")
    }
    binaryMessenger.heights.append(height)
  }
}
final class DispatchQueue {
  static let main = DispatchQueue()
  var tasks: [() -> Void] = []
  func async(_ work: @escaping () -> Void) { tasks.append(work) }
  func drain() {
    // One deferred measurement and at most one retry.
    for _ in 0..<2 where !tasks.isEmpty { tasks.removeFirst()() }
    precondition(tasks.isEmpty)
  }
}
class UIScene { var title: String? }
class UIStatusBarManager {
  var isStatusBarHidden = true
  var statusBarFrame = CGRect(x: 0, y: 0, width: 812, height: 44)
}
class UIScreen { let scale: CGFloat = 3 }
class UIWindowScene: UIScene {
  let screen = UIScreen()
  var statusBarManager: UIStatusBarManager?
}
class UIWindow {
  var rootViewController: FlutterViewController?
  var windowScene: UIWindowScene?
}
class UIView { var window: UIWindow? }
class FlutterSceneDelegate {
  var window: UIWindow?
  var active = false
  func sceneDidBecomeActive(_ scene: UIScene) { active = true }
}
struct TransitionContext {}
class UIViewControllerTransitionCoordinator {
  var completion: ((TransitionContext) -> Void)?
  func animate(alongsideTransition: ((TransitionContext) -> Void)?, completion: @escaping (TransitionContext) -> Void) {
    self.completion = completion
  }
}
class FlutterViewController {
  let binaryMessenger = FlutterBinaryMessenger()
  let view = UIView()
  var viewIfLoaded: UIView? { view }
  var flutterHidden = false
  var prefersStatusBarHidden: Bool { flutterHidden }
  var updates: [Bool] = []
  var transitions = 0
  func viewDidLoad() {}
  func viewDidAppear(_ animated: Bool) {}
  func viewDidLayoutSubviews() {}
  func viewSafeAreaInsetsDidChange() {}
  func setNeedsStatusBarAppearanceUpdate() { updates.append(prefersStatusBarHidden) }
  func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
    transitions += 1
  }
}

// PRODUCTION_CLASSES

let delegate = SceneDelegate()
let controller = BiliSailViewController()
let scene = UIWindowScene()
let bar = UIStatusBarManager()
scene.statusBarManager = bar
delegate.window = UIWindow()
delegate.window?.rootViewController = controller
delegate.window?.windowScene = scene
controller.viewDidLoad()
let messenger = controller.binaryMessenger
func invoke(_ method: String, _ arguments: Any) {
  var replies = 0
  messenger.invoke(FlutterMethodCall(method: method, arguments: arguments)) { result in
    precondition(result == nil)
    replies += 1
  }
  precondition(replies == 1)
}

// Flutter can send the first title before the view joins its window.
invoke("setTitle", "Home - BiliSail")
precondition(scene.title == nil)
controller.view.window = delegate.window
controller.viewDidAppear(false)
precondition(scene.title == "Home - BiliSail")
invoke("setTitle", "Video - BiliSail")
precondition(scene.title == "Video - BiliSail")

// Browsing defers to Flutter. A presentation can reset Flutter's preference
// without ending playback, including on an already landscape phone.
controller.flutterHidden = true
precondition(controller.prefersStatusBarHidden)
controller.flutterHidden = false
precondition(!controller.prefersStatusBarHidden)
invoke("setFullScreen", true)
DispatchQueue.main.drain()
precondition(controller.updates == [true] && messenger.heights.isEmpty)
let rotation = UIViewControllerTransitionCoordinator()
controller.viewWillTransition(to: CGSize(width: 844, height: 390), with: rotation)
precondition(controller.transitions == 1)
bar.isStatusBarHidden = false
rotation.completion?(TransitionContext())
controller.viewDidLayoutSubviews()
controller.viewDidLayoutSubviews()
DispatchQueue.main.drain()
precondition(controller.updates == [true, true, true])
precondition(messenger.heights == [132])
controller.viewDidLayoutSubviews()
DispatchQueue.main.drain()
precondition(controller.updates.count == 3 && messenger.heights == [132])

bar.isStatusBarHidden = true
delegate.sceneDidBecomeActive(scene)
DispatchQueue.main.drain()
precondition(delegate.active && controller.updates.last == true)
precondition(messenger.heights == [132, 0])
bar.isStatusBarHidden = false
controller.viewDidAppear(true)
DispatchQueue.main.drain()
precondition(scene.title == "Video - BiliSail")
precondition(messenger.heights == [132, 0, 132])

// Exit can overtake a pending measurement and the rotation's completion.
let late = UIViewControllerTransitionCoordinator()
controller.viewWillTransition(to: CGSize(width: 390, height: 844), with: late)
bar.statusBarFrame.size.height = 20
controller.viewDidLayoutSubviews()
invoke("setFullScreen", false)
late.completion?(TransitionContext())
DispatchQueue.main.drain()
precondition(controller.updates.suffix(2) == [false, false])
precondition(messenger.heights == [132, 0, 132])
bar.statusBarFrame.size.height = 44
invoke("setFullScreen", true)
DispatchQueue.main.drain()
precondition(messenger.heights == [132, 0, 132, 132])
bar.isStatusBarHidden = true
controller.viewSafeAreaInsetsDidChange()
DispatchQueue.main.drain()
precondition(messenger.heights.last == 0)
