import Foundation

typealias FlutterResult = (Any?) -> Void
struct FlutterMethodCall { let method: String; let arguments: Any? }
struct FlutterError { let code: String; let message: String?; let details: Any? }
struct FlutterStandardTypedData { let data: Data }
let FlutterMethodNotImplemented = "not-implemented"
final class FlutterBinaryMessenger {
  var invoke: ((FlutterMethodCall, @escaping FlutterResult) -> Void)!
}
struct FlutterMethodChannel {
  let name: String
  let binaryMessenger: FlutterBinaryMessenger
  func setMethodCallHandler(_ handler: @escaping (FlutterMethodCall, @escaping FlutterResult) -> Void) {
    precondition(name == "bilisail/image_export")
    binaryMessenger.invoke = handler
  }
}
final class UIApplication {
  static let shared = UIApplication()
  enum State { case active, background }
  var applicationState = State.active
}
enum PHAuthorizationStatus { case authorized, limited, denied, notDetermined }
enum PHAccessLevel { case addOnly }
enum PHAssetResourceType { case photo }
struct PHAssetCreationRequest {
  static var frames = [Data]()
  static func forAsset() -> Self { Self() }
  func addResource(with: PHAssetResourceType, data: Data, options: Any?) {
    Self.frames.append(data)
  }
}
struct PHPhotoLibrary {
  static var status = PHAuthorizationStatus.notDetermined
  static var request: ((PHAuthorizationStatus) -> Void)?
  static var finish: ((Bool, Error?) -> Void)?
  static func shared() -> Self { Self() }
  static func authorizationStatus(for level: PHAccessLevel) -> PHAuthorizationStatus { status }
  static func requestAuthorization(for level: PHAccessLevel, _ reply: @escaping (PHAuthorizationStatus) -> Void) {
    precondition(request == nil)
    request = reply
  }
  func performChanges(_ changes: () -> Void, completionHandler: @escaping (Bool, Error?) -> Void) {
    precondition(Self.finish == nil)
    changes()
    Self.finish = completionHandler
  }
  static func complete(_ success: Bool) {
    let reply = finish!
    finish = nil
    reply(success, nil)
    drain()
  }
}

func drain() {
  RunLoop.main.run(until: Date().addingTimeInterval(0.025))
}

// PRODUCTION_HANDLER

let messenger = FlutterBinaryMessenger()
let jpeg = Data([0xff, 0xd8, 0xff, 0xe0])
let png = Data([137, 80, 78, 71, 13, 10, 26, 10])
var replies = [String]()
func call(_ data: Data, method: String = "save") {
  let args = ["bytes": FlutterStandardTypedData(data: data)]
  messenger.invoke(FlutterMethodCall(method: method, arguments: args)) { result in
    replies.append((result as? FlutterError)?.code ?? (result as! String))
  }
}

withExtendedLifetime(PlayerImageExportHandler(messenger: messenger)) {
  call(jpeg, method: "copy")
  call(Data())
  UIApplication.shared.applicationState = .background
  call(jpeg)
  precondition(replies == ["not-implemented", "invalid_image", "permission_denied"])
  precondition(PHPhotoLibrary.request == nil && PHAssetCreationRequest.frames.isEmpty)
  UIApplication.shared.applicationState = .active
  call(jpeg)
  call(png)
  precondition(replies.last == "busy")
  PHPhotoLibrary.request!(.authorized)
  drain()
  call(jpeg)
  precondition(replies.count == 5 && replies.last == "busy")
  PHPhotoLibrary.complete(true)
  precondition(replies.last == "Photos")
  PHPhotoLibrary.status = .denied
  call(jpeg)
  precondition(replies.last == "permission_denied")
  PHPhotoLibrary.status = .limited
  call(png)
  PHPhotoLibrary.complete(false)
  precondition(replies.last == "export_failed")
  PHPhotoLibrary.status = .authorized
  call(png)
  PHPhotoLibrary.complete(true)
  precondition(replies.count == 9 && replies.last == "Photos")
  precondition(PHAssetCreationRequest.frames == [jpeg, png, png])
}
