import Flutter
import Photos
import UIKit

final class DownloadPhotosHandler {
  private let storage: DownloadStorageHandler
  private let images: PlayerImageExportHandler
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    storage = DownloadStorageHandler(messenger: messenger)
    images = PlayerImageExportHandler(messenger: messenger)
    channel = FlutterMethodChannel(name: "dev.bilisail/download_photos", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "requestAccess" || call.method == "saveVideo" else {
      result(FlutterMethodNotImplemented)
      return
    }
    // A prompt at enqueue may have been skipped while the scene was inactive.
    // Recheck at import, including an explicit retry from a completed task.
    let finish: (PHAuthorizationStatus) -> Void = { status in
      guard call.method == "saveVideo" else { result(nil); return }
      guard status == .authorized || status == .limited else {
        result(FlutterError(code: "photosDenied", message: nil, details: nil))
        return
      }
      guard let args = call.arguments as? [String: String] else {
        result(FlutterError(code: "missing", message: nil, details: nil))
        return
      }
      self.storage.importVideo(args, result: result) { video in
        // Let PhotoKit validate the resource instead of gating it on UIKit's
        // Camera Roll compatibility check. Never move the offline original.
        do {
          try PHPhotoLibrary.shared().performChangesAndWait {
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            options.originalFilename = video.lastPathComponent
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: video, options: options)
          }
        } catch let error as PHPhotosError {
          switch error.code {
          case .accessRestricted, .accessUserDenied: throw DownloadFileError.photosDenied
          case .invalidResource: throw DownloadFileError.unsupported
          case .missingResource: throw DownloadFileError.missing
          default: throw DownloadFileError.storage
          }
        }
      }
    }
    let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    if status == .notDetermined && UIApplication.shared.applicationState == .active {
      PHPhotoLibrary.requestAuthorization(for: .addOnly) { decision in
        DispatchQueue.main.async { finish(decision) }
      }
    } else {
      finish(status)
    }
  }
}

// Frame export deliberately exposes add-only Photos access, not the clipboard
// or a filesystem path supplied by the caller.
final class PlayerImageExportHandler {
  private let channel: FlutterMethodChannel
  private var saving = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "bilisail/image_export", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "save" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard !self.saving else {
        result(FlutterError(code: "busy", message: nil, details: nil))
        return
      }
      guard let args = call.arguments as? [String: Any],
            let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data,
            bytes.count <= 32 * 1024 * 1024,
            bytes.starts(with: [0xff, 0xd8, 0xff]) ||
              bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
        result(FlutterError(code: "invalid_image", message: nil, details: nil))
        return
      }
      self.saving = true
      let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
      if status == .notDetermined && UIApplication.shared.applicationState == .active {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { decision in
          DispatchQueue.main.async { self.save(bytes, decision, result) }
        }
      } else {
        self.save(bytes, status, result)
      }
    }
  }

  private func save(_ bytes: Data, _ status: PHAuthorizationStatus, _ result: @escaping FlutterResult) {
    guard status == .authorized || status == .limited else {
      saving = false
      result(FlutterError(code: "permission_denied", message: nil, details: nil))
      return
    }
    PHPhotoLibrary.shared().performChanges({
      PHAssetCreationRequest.forAsset().addResource(with: .photo, data: bytes, options: nil)
    }) { success, _ in
      DispatchQueue.main.async {
        self.saving = false
        if success {
          result("Photos")
        } else {
          result(FlutterError(code: "export_failed", message: nil, details: nil))
        }
      }
    }
  }
}
