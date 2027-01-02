import Flutter
import UIKit
import UniformTypeIdentifiers

final class DownloadStorageHandler: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  private let channel: FlutterMethodChannel
  private var picker: UIDocumentPickerViewController?
  private enum Purpose { case directory, openSettings, saveSettings(URL) }
  private var purpose = Purpose.directory
  private var selection: FlutterResult?
  private var copies: [String: Progress] = [:]
  private let worker = DispatchQueue(label: "dev.bilisail.download.files", qos: .utility)
  // Confined to worker. Selection is provisional until the settings dialog saves.
  private let grants = DownloadFolderGrants()

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "dev.bilisail/download_storage", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      self.handle(call, result)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "pickDownloadDirectory":
      pick(.directory, result)
    case "openSettings":
      pick(.openSettings, result)
    case "saveSettings":
      guard let path = call.arguments as? String else {
        result(FlutterError(code: "storage", message: nil, details: nil))
        return
      }
      pick(.saveSettings(URL(fileURLWithPath: path)), result)
    case "cancel":
      if let id = call.arguments as? String { copies[id]?.cancel() }
      result(nil)
    case "discardDownloadDirectory", "rememberDownloadDirectory", "checkDownloadDirectory":
      guard let path = call.arguments as? String else {
        result(FlutterError(code: "permission", message: nil, details: nil))
        return
      }
      run(result) {
        if call.method == "discardDownloadDirectory" {
          self.grants.discard(path)
        } else {
          try self.grants.check(path, remember: call.method == "rememberDownloadDirectory")
        }
        return nil
      }
    case "publish", "verify", "delete":
      guard let args = call.arguments as? [String: String], let id = args["taskId"],
            let path = args["destination"], copies[id] == nil else {
        result(FlutterError(code: "storage", message: nil, details: nil))
        return
      }
      let progress = Progress(totalUnitCount: 1)
      if call.method == "publish" { copies[id] = progress }
      run({ value in
        if call.method == "publish" { self.copies[id] = nil }
        result(value)
      }) {
        let files = try self.files(args)
        return try self.grants.coordinate(path, writing: call.method != "verify") { root -> Any? in
          if call.method == "delete" {
            try files.delete(in: root)
            return nil
          }
          let media = call.method == "publish"
            ? try files.publish(in: root) { progress.isCancelled }
            : try files.verified(in: root)
          return media.mapValues { $0.absoluteString }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func files(_ args: [String: String]) throws -> DownloadFiles {
    guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    else { throw DownloadFileError.missing }
    return try DownloadFiles(args, documents: documents)
  }

  // Hold the coordinated read through PhotoKit's actual import, off the main queue.
  func importVideo(_ args: [String: String], result: @escaping FlutterResult,
                   importFile: @escaping (URL) throws -> Void) {
    run(result) {
      let files = try self.files(args)
      if let destination = files.destination {
        try self.grants.coordinate(destination, writing: false) { root in
          try importFile(files.photoVideo(in: root))
        }
      } else {
        try importFile(files.photoVideo(in: nil))
      }
      return nil
    }
  }

  private func run(_ result: @escaping FlutterResult, _ operation: @escaping () throws -> Any?) {
    worker.async {
      let value: Any?
      do {
        value = try operation()
      } catch {
        let code = (error as? DownloadFileError)?.rawValue ?? "storage"
        value = FlutterError(code: code, message: nil, details: nil)
      }
      DispatchQueue.main.async { result(value) }
    }
  }

  private func pick(_ purpose: Purpose, _ result: @escaping FlutterResult) {
    guard selection == nil else {
      result(FlutterError(code: "picker_busy", message: nil, details: nil))
      return
    }
    guard var presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
      .first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController else {
      result(FlutterError(code: "unavailable", message: nil, details: nil))
      return
    }
    while let next = presenter.presentedViewController { presenter = next }
    guard !presenter.isBeingDismissed, presenter.viewIfLoaded?.window != nil else {
      result(FlutterError(code: "picker_busy", message: nil, details: nil))
      return
    }
    let controller: UIDocumentPickerViewController
    switch purpose {
    case .directory:
      controller = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
    case .openSettings:
      controller = UIDocumentPickerViewController(forOpeningContentTypes: [.json], asCopy: false)
    case .saveSettings(let source):
      controller = UIDocumentPickerViewController(forExporting: [source], asCopy: true)
    }
    self.purpose = purpose
    controller.allowsMultipleSelection = false
    controller.delegate = self
    controller.presentationController?.delegate = self
    selection = result
    picker = controller
    presenter.present(controller, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard controller === picker, let reply = selection else { return }
    selection = nil
    picker = nil
    if case .saveSettings = purpose {
      reply(true)
      return
    }
    guard let url = urls.first, url.isFileURL else {
      reply(FlutterError(code: "permission", message: nil, details: nil))
      return
    }
    if case .openSettings = purpose {
      run(reply) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var contents: Data?
        let limit = 2 * 1024 * 1024
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { file in
          guard let handle = try? FileHandle(forReadingFrom: file) else { return }
          defer { try? handle.close() }
          contents = try? handle.read(upToCount: limit + 1)
        }
        guard error == nil, let contents else { throw DownloadFileError.missing }
        guard contents.count <= limit else {
          return FlutterError(code: "too_large", message: nil, details: nil)
        }
        return FlutterStandardTypedData(bytes: contents)
      }
      return
    }
    run(reply) {
      try self.grants.select(url)
      return [url.path]
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard controller === picker else { return }
    let reply = selection
    selection = nil
    picker = nil
    if case .directory = purpose { reply?([String]()) } else { reply?(nil) }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if let picker, presentationController.presentedViewController === picker {
      documentPickerWasCancelled(picker)
    }
  }
}

private final class DownloadFolderGrants {
  private let bookmarkStore = FileManager.default.urls(for: .applicationSupportDirectory,
    in: .userDomainMask).first?.appendingPathComponent("download-folders.plist")
  private var pending: URL?
  // mpv opens file URLs after the channel returns. Keep one grant per root,
  // including previous choices referenced by existing offline tasks.
  private var active: [String: URL] = [:]

  deinit {
    pending?.stopAccessingSecurityScopedResource()
    for url in active.values { url.stopAccessingSecurityScopedResource() }
  }

  func select(_ url: URL) throws {
    guard url.startAccessingSecurityScopedResource() else { throw DownloadFileError.permission }
    // Private task directories can be recursively removed with the old task.
    if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
      let offline = documents.resolvingSymlinksInPath().appendingPathComponent("BiliSail/offline")
      if url.resolvingSymlinksInPath().pathComponents.starts(with: offline.pathComponents) {
        url.stopAccessingSecurityScopedResource()
        throw DownloadFileError.permission
      }
    }
    pending?.stopAccessingSecurityScopedResource()
    pending = url
  }

  func discard(_ path: String) {
    if pending?.path == path {
      pending?.stopAccessingSecurityScopedResource()
      pending = nil
    }
  }

  private func bookmarks() throws -> [String: Data] {
    guard let bookmarkStore else { throw DownloadFileError.permission }
    guard FileManager.default.fileExists(atPath: bookmarkStore.path) else { return [:] }
    return try PropertyListDecoder().decode([String: Data].self, from: Data(contentsOf: bookmarkStore))
  }

  private func save(_ url: URL) throws {
    guard let bookmarkStore else { throw DownloadFileError.permission }
    var bookmarks = try bookmarks()
    bookmarks[url.path] = try url.bookmarkData(options: .minimalBookmark,
                                              includingResourceValuesForKeys: nil, relativeTo: nil)
    try FileManager.default.createDirectory(at: bookmarkStore.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    try PropertyListEncoder().encode(bookmarks).write(to: bookmarkStore, options: .atomic)
  }

  private func restore(_ path: String) throws -> URL {
    if let url = active[path] { return url }
    var stale = false
    guard let data = try? bookmarks()[path],
          let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI],
                             relativeTo: nil, bookmarkDataIsStale: &stale),
          url.isFileURL, url.path == path, url.startAccessingSecurityScopedResource()
    else { throw DownloadFileError.permission }
    active[path] = url
    if stale { try? save(url) }
    return url
  }

  func check(_ path: String, remember: Bool) throws {
    let selection = remember && pending?.path == path ? pending : nil
    do {
      let url = try selection ?? restore(path)
      try coordinated(url, writing: true) { root in
        let probe = root.appendingPathComponent(".bilisail-\(UUID().uuidString)")
        try Data([0]).write(to: probe, options: .withoutOverwriting)
        try FileManager.default.removeItem(at: probe)
      }
      if let selection {
        try save(selection)
        active[path]?.stopAccessingSecurityScopedResource()
        active[path] = selection
        pending = nil
      }
    } catch {
      throw DownloadFileError.permission
    }
  }

  func coordinate<T>(_ path: String, writing: Bool, _ action: (URL) throws -> T) throws -> T {
    try coordinated(restore(path), writing: writing, action)
  }

  private func coordinated<T>(_ url: URL, writing: Bool, _ action: (URL) throws -> T) throws -> T {
    var outcome: Result<T, Error>?
    var error: NSError?
    let coordinator = NSFileCoordinator()
    func access(_ root: URL) {
      outcome = Result {
        guard root.isFileURL, root.standardizedFileURL.path == url.standardizedFileURL.path,
              let values = try? root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true
        else { throw DownloadFileError.permission }
        return try action(root)
      }
    }
    if writing {
      coordinator.coordinate(writingItemAt: url, options: [], error: &error, byAccessor: access)
    } else {
      coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error, byAccessor: access)
    }
    guard let outcome, error == nil else { throw DownloadFileError.permission }
    return try outcome.get()
  }
}
