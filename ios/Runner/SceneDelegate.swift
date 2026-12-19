import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    window?.rootViewController?.setNeedsStatusBarAppearanceUpdate()
  }
}

final class BiliSailViewController: FlutterViewController {
  override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
    super.viewWillTransition(to: size, with: coordinator)
    // Flutter only invalidates the status bar when its preference changes.
    // Ask UIKit to read the latest value after rotation, even if we exited meanwhile.
    coordinator.animate(alongsideTransition: nil) { [weak self] _ in
      self?.setNeedsStatusBarAppearanceUpdate()
    }
  }
}
