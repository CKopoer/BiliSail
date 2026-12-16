import Flutter
import Photos
import UIKit

final class DownloadPhotosHandler {
  private let images: PlayerImageExportHandler
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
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
    switch call.method {
    case "requestAccess":
      if UIApplication.shared.applicationState == .active &&
          PHPhotoLibrary.authorizationStatus(for: .addOnly) == .notDetermined {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in
          DispatchQueue.main.async { result(nil) }
        }
      } else {
        result(nil)
      }
    case "saveVideo":
      saveVideo(call, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func saveVideo(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard canAddToPhotos else {
      result(FlutterError(code: "permission", message: nil, details: nil))
      return
    }
    guard let args = call.arguments as? [String: String],
          let scope = args["scopeDirectory"], isHex(scope, length: 16),
          let task = args["taskId"], isHex(task, length: 32),
          let name = args["fileName"], isVideoFileName(name),
          let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    else {
      result(FlutterError(code: "missing", message: nil, details: nil))
      return
    }

    // Dart verifies the completed task and its owner. Rebuild the path from
    // the system's Documents directory and reject links below that anchor.
    let folderName = args["taskDirectory"] ?? task
    guard folderName == task || isSafeComponent(folderName) else {
      result(FlutterError(code: "missing", message: nil, details: nil))
      return
    }
    let folder = documents.resolvingSymlinksInPath()
      .appendingPathComponent("BiliSail", isDirectory: true)
      .appendingPathComponent("offline", isDirectory: true)
      .appendingPathComponent(scope, isDirectory: true)
      .appendingPathComponent(folderName, isDirectory: true)
    let video = folder.appendingPathComponent(name, isDirectory: false)
    guard isReadableVideo(video),
          folderName == task || ownsFolder(folder, task: task) else {
      result(FlutterError(code: "missing", message: nil, details: nil))
      return
    }
    guard UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(video.path) else {
      result(FlutterError(code: "unsupported", message: nil, details: nil))
      return
    }
    PHPhotoLibrary.shared().performChanges({
      let options = PHAssetResourceCreationOptions()
      options.shouldMoveFile = false
      options.originalFilename = name
      PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: video, options: options)
    }) { success, _ in
      DispatchQueue.main.async {
        if success {
          result(nil)
        } else {
          let code = self.canAddToPhotos ? "importFailed" : "permission"
          result(FlutterError(code: code, message: nil, details: nil))
        }
      }
    }
  }

  private var canAddToPhotos: Bool {
    let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    return status == .authorized || status == .limited
  }

  private func isHex(_ value: String, length: Int) -> Bool {
    value.utf8.count == length && value.utf8.allSatisfy {
      (UInt8(48)...UInt8(57)).contains($0) || (UInt8(97)...UInt8(102)).contains($0)
    }
  }

  private func isVideoFileName(_ name: String) -> Bool {
    (name.hasSuffix(".mp4") || name.hasSuffix(".mkv")) && isSafeComponent(name)
  }

  private func isSafeComponent(_ name: String) -> Bool {
    !name.isEmpty && !name.hasPrefix(".") && name.utf8.count <= 255 &&
      !name.contains("/") && !name.contains("\\") &&
      name.unicodeScalars.allSatisfy { $0.value >= 32 && !(127...159).contains($0.value) }
  }

  private func ownsFolder(_ folder: URL, task: String) -> Bool {
    let marker = folder.appendingPathComponent(".bilisail-task", isDirectory: false)
    guard marker.resolvingSymlinksInPath().path == marker.path,
          (try? marker.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
          let data = try? Data(contentsOf: marker),
          let owner = try? JSONDecoder().decode([String: String].self, from: data)
    else { return false }
    return owner["id"] == task
  }

  private func isReadableVideo(_ video: URL) -> Bool {
    video.resolvingSymlinksInPath().path == video.path &&
      (try? video.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true &&
      FileManager.default.isReadableFile(atPath: video.path)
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
