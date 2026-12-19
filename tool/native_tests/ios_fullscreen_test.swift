import Foundation

class UIScene {}
class UIWindow {
  var rootViewController: FlutterViewController?
}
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
  var prefersStatusBarHidden = false
  var updates: [Bool] = []
  var transitions = 0
  func setNeedsStatusBarAppearanceUpdate() { updates.append(prefersStatusBarHidden) }
  func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
    transitions += 1
  }
}

// PRODUCTION_CLASSES

let delegate = SceneDelegate()
let controller = BiliSailViewController()
delegate.window = UIWindow()
delegate.window?.rootViewController = controller
controller.prefersStatusBarHidden = true
let rotation = UIViewControllerTransitionCoordinator()
controller.viewWillTransition(to: CGSize(width: 844, height: 390), with: rotation)
precondition(controller.transitions == 1)
rotation.completion?(TransitionContext())
precondition(controller.updates == [true])
delegate.sceneDidBecomeActive(UIScene())
precondition(delegate.active && controller.updates == [true, true])

// An exit may overtake the previous rotation's completion.
let late = UIViewControllerTransitionCoordinator()
controller.viewWillTransition(to: CGSize(width: 390, height: 844), with: late)
controller.prefersStatusBarHidden = false
late.completion?(TransitionContext())
precondition(controller.updates == [true, true, false])
