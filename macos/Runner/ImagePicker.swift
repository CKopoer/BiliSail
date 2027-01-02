import Cocoa
import CoreFoundation
import FlutterMacOS
import UniformTypeIdentifiers

enum PickerPurpose {
  case images
  case openSettings
  case saveSettings
  case downloadDirectory(URL?)
}

protocol ImageSelectionPanel: AnyObject {
  var urls: [URL] { get }
  func begin(for window: NSWindow, completion: @escaping (NSApplication.ModalResponse) -> Void)
  func cancel()
}

private final class SystemImageSelectionPanel: ImageSelectionPanel {
  private let panel: NSSavePanel

  init(_ purpose: PickerPurpose) {
    switch purpose {
    case .saveSettings:
      let save = NSSavePanel()
      save.title = "导出设置"
      save.nameFieldStringValue = "BiliSail-settings.json"
      save.allowedContentTypes = [.json]
      save.canCreateDirectories = true
      self.panel = save
    case .openSettings:
      let open = NSOpenPanel()
      open.title = "导入设置"
      open.allowedContentTypes = [.json]
      self.panel = open
    case .images:
      let panel = NSOpenPanel()
      self.panel = panel
      panel.title = "选择图片"
      panel.canChooseFiles = true
      panel.canChooseDirectories = false
      panel.canCreateDirectories = false
      panel.allowsMultipleSelection = true
      panel.allowedContentTypes = [.jpeg, .png, .gif]
    case .downloadDirectory(let initial):
      let panel = NSOpenPanel()
      self.panel = panel
      panel.title = "选择下载目录"
      panel.prompt = "选择目录"
      panel.canChooseFiles = false
      panel.canChooseDirectories = true
      panel.canCreateDirectories = true
      panel.allowsMultipleSelection = false
      panel.directoryURL = initial
    }
  }

  var urls: [URL] {
    if let open = panel as? NSOpenPanel { return open.urls }
    return panel.url.map { [$0] } ?? []
  }

  func begin(for window: NSWindow, completion: @escaping (NSApplication.ModalResponse) -> Void) {
    // AppKit stays on the main thread, but the Flutter channel does not enter
    // an application-modal run loop. The explicit caller owns this sheet.
    panel.beginSheetModal(for: window, completionHandler: completion)
  }

  func cancel() {
    if let parent = panel.sheetParent {
      parent.endSheet(panel, returnCode: .cancel)
    } else {
      panel.cancel(nil)
    }
    panel.orderOut(nil)
  }
}

enum ImageSelectionResult: Equatable {
  case selected([String])
  case directory(URL)
  case cancelled
  case unavailable
  case busy
  case failed
}

// All request state belongs to the AppKit thread. The platform channel is a
// thin adapter so window retirement and late sheet callbacks can be unit tested.
final class ImageSelectionCoordinator {
  private final class Request {
    let viewID: Int64
    weak var owner: NSWindow?
    let panel: ImageSelectionPanel
    var completion: ((ImageSelectionResult) -> Void)?
    var closeObserver: NSObjectProtocol?

    init(viewID: Int64, owner: NSWindow, panel: ImageSelectionPanel,
         completion: @escaping (ImageSelectionResult) -> Void) {
      self.viewID = viewID
      self.owner = owner
      self.panel = panel
      self.completion = completion
    }
  }

  private let resolveWindow: (Int64) -> NSWindow?
  private let makePanel: (PickerPurpose) -> ImageSelectionPanel
  private let notifications: NotificationCenter
  private let schedule: (@escaping () -> Void) -> Void
  private var pending: Request?
  private var stopped = false

  init(resolveWindow: @escaping (Int64) -> NSWindow?,
       makePanel: @escaping (PickerPurpose) -> ImageSelectionPanel = { SystemImageSelectionPanel($0) },
       notifications: NotificationCenter = .default,
       schedule: @escaping (@escaping () -> Void) -> Void = { action in
         DispatchQueue.main.async(execute: action)
       }) {
    self.resolveWindow = resolveWindow
    self.makePanel = makePanel
    self.notifications = notifications
    self.schedule = schedule
  }

  func pick(viewID: Int64, purpose: PickerPurpose = .images,
            completion: @escaping (ImageSelectionResult) -> Void) {
    guard !stopped else { completion(.unavailable); return }
    guard pending == nil else { completion(.busy); return }
    guard let window = resolveWindow(viewID) else { completion(.unavailable); return }
    guard window.attachedSheet == nil else { completion(.busy); return }
    let request = Request(viewID: viewID, owner: window, panel: makePanel(purpose), completion: completion)
    pending = request
    request.closeObserver = notifications.addObserver(
      forName: NSWindow.willCloseNotification, object: window, queue: .main
    ) { [weak self, weak request] _ in
      guard let self = self, let request = request else { return }
      self.finish(request, with: .unavailable, cancel: true)
    }
    request.panel.begin(for: window) { [weak self, weak request] response in
      // Leave the native sheet completion stack before sending a Flutter reply.
      self?.schedule { [weak self, weak request] in
        guard let self = self, let request = request, self.pending === request else { return }
        guard let owner = request.owner, self.resolveWindow(request.viewID) === owner else {
          self.finish(request, with: .unavailable)
          return
        }
        if response == .cancel {
          self.finish(request, with: .cancelled)
        } else if response == .OK {
          let urls = request.panel.urls
          guard !urls.isEmpty, urls.count <= 18,
                urls.allSatisfy({ $0.isFileURL && !$0.path.isEmpty }) else {
            self.finish(request, with: .failed)
            return
          }
          switch purpose {
          case .openSettings, .saveSettings:
            self.finish(request, with: urls.count == 1 ? .selected([urls[0].path]) : .failed)
          case .images:
            self.finish(request, with: .selected(urls.map { $0.path }))
          case .downloadDirectory:
            self.finish(request, with: urls.count == 1 ? .directory(urls[0]) : .failed)
          }
        } else {
          self.finish(request, with: .failed)
        }
      }
    }
  }

  private func finish(_ request: Request, with result: ImageSelectionResult, cancel: Bool = false) {
    guard pending === request else { return }
    pending = nil
    if let observer = request.closeObserver { notifications.removeObserver(observer) }
    request.closeObserver = nil
    let completion = request.completion
    request.completion = nil
    // Cancelling can synchronously invoke the panel callback. Retire the request
    // first so it cannot deliver a second result or affect a newer request.
    if cancel { request.panel.cancel() }
    completion?(result)
  }

  func shutDown() {
    stopped = true
    if let request = pending { finish(request, with: .unavailable, cancel: true) }
  }

  deinit { shutDown() }
}

// Keep previous roots available for downloads that still use them. Only a
// confirmed setting creates a persistent bookmark. A selection is provisional.
final class DownloadDirectoryBookmarks {
  private let defaults: UserDefaults
  private let key = "downloadDirectoryBookmarks.v1"
  private var active: [String: URL] = [:]
  private var pending: URL?

  init(defaults: UserDefaults = .standard) { self.defaults = defaults }

  func select(_ url: URL) {
    pending?.stopAccessingSecurityScopedResource()
    pending = url
  }

  func discard(_ path: String) {
    guard pending?.path == path else { return }
    pending?.stopAccessingSecurityScopedResource()
    pending = nil
  }

  func remember(_ path: String) throws {
    guard let url = pending, url.path == path else { return }
    try save(url)
    active[path]?.stopAccessingSecurityScopedResource()
    active[path] = url
    pending = nil
  }

  func restore(_ path: String) {
    guard active[path] == nil, pending?.path != path,
          let data = defaults.dictionary(forKey: key)?[path] as? Data else { return }
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: data,
                            options: [.withSecurityScope, .withoutUI, .withoutMounting],
                            relativeTo: nil, bookmarkDataIsStale: &stale),
          url.isFileURL, url.path == path, url.startAccessingSecurityScopedResource() else { return }
    active[path] = url
    if stale { try? save(url) }
  }

  private func save(_ url: URL) throws {
    let data = try url.bookmarkData(options: .withSecurityScope,
                                    includingResourceValuesForKeys: nil, relativeTo: nil)
    var bookmarks = defaults.dictionary(forKey: key) ?? [:]
    bookmarks[url.path] = data
    defaults.set(bookmarks, forKey: key)
  }

  func shutDown() {
    pending?.stopAccessingSecurityScopedResource()
    pending = nil
    for url in active.values { url.stopAccessingSecurityScopedResource() }
    active.removeAll()
  }

  deinit { shutDown() }
}

final class ImagePickerChannel {
  private let channel: FlutterMethodChannel
  private let coordinator: ImageSelectionCoordinator
  private let bookmarks = DownloadDirectoryBookmarks()

  init(messenger: FlutterBinaryMessenger, resolveWindow: @escaping (Int64) -> NSWindow?) {
    coordinator = ImageSelectionCoordinator(resolveWindow: resolveWindow)
    channel = FlutterMethodChannel(name: "bilisail/image_picker", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "window_unavailable", message: "The app is closing.", details: nil))
        return
      }
      if ["restoreDownloadDirectory", "rememberDownloadDirectory", "discardDownloadDirectory"].contains(call.method) {
        guard let path = call.arguments as? String, path.hasPrefix("/") else {
          result(FlutterError(code: "invalid_argument", message: "Expected a directory.", details: nil))
          return
        }
        do {
          switch call.method {
          case "restoreDownloadDirectory": self.bookmarks.restore(path)
          case "discardDownloadDirectory": self.bookmarks.discard(path)
          default: try self.bookmarks.remember(path)
          }
          result(nil)
        } catch {
          result(FlutterError(code: "bookmark_failed", message: "Could not save folder access.", details: nil))
        }
        return
      }
      guard ["pickImages", "pickDownloadDirectory", "openSettings", "saveSettings"].contains(call.method) else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let number = args["viewId"] as? NSNumber,
            CFGetTypeID(number) != CFBooleanGetTypeID(),
            let viewID = Int64(number.stringValue), viewID >= 0 else {
        result(FlutterError(code: "invalid_argument", message: "Expected a picker view ID.", details: nil))
        return
      }
      let initial = (args["initialDirectory"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) }
      let purpose: PickerPurpose
      switch call.method {
      case "pickImages": purpose = .images
      case "openSettings": purpose = .openSettings
      case "saveSettings": purpose = .saveSettings
      default: purpose = .downloadDirectory(initial)
      }
      self.coordinator.pick(viewID: viewID, purpose: purpose) { [bookmarks = self.bookmarks] selection in
        switch selection {
        case .selected(let paths): result(paths)
        case .directory(let url):
          bookmarks.select(url)
          result([url.path])
        case .cancelled: result([String]())
        case .unavailable:
          result(FlutterError(code: "window_unavailable", message: "The picker view is closed.", details: nil))
        case .busy:
          result(FlutterError(code: "picker_busy", message: "A picker is already open.", details: nil))
        case .failed:
          result(FlutterError(code: "picker_failed", message: "Could not read selection.", details: nil))
        }
      }
    }
  }

  func shutDown() {
    channel.setMethodCallHandler(nil)
    coordinator.shutDown()
    bookmarks.shutDown()
  }

  deinit { shutDown() }
}
