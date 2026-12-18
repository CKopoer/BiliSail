import Foundation

enum DownloadFileError: String, Error {
  case permission, photosDenied, missing, storage, cancelled, unsupported
}

/// Build both paths from trusted roots and fixed task components. A path from
/// SQLite or a platform message is never a source or a deletion target.
struct DownloadFiles {
  let id: String
  let directory: URL
  let stem: String?
  let output: String
  let destination: String?

  init(_ args: [String: String], documents: URL) throws {
    guard let scope = args["scopeDirectory"], Self.hex(scope, 16),
          let task = args["taskId"], Self.hex(task, 32),
          let output = args["output"], ["mp4", "mkv", "separate"].contains(output)
    else { throw DownloadFileError.missing }
    let stem = args["fileStem"]
    if let stem, !Self.component(stem) { throw DownloadFileError.missing }
    let name = args["taskDirectory"] ?? task
    guard name == task || (args["destination"] == nil && Self.component(name)) else {
      throw DownloadFileError.missing
    }
    var folder = documents.resolvingSymlinksInPath()
    for part in ["BiliSail", "offline", scope, name] {
      folder.appendPathComponent(part, isDirectory: true)
      try Self.require(folder, .typeDirectory)
    }
    let marker = folder.appendingPathComponent(".bilisail-task")
    guard let owner = try? JSONDecoder().decode([String: String].self, from: Self.metadata(marker)),
          owner["id"] == task else { throw DownloadFileError.missing }
    self.directory = folder
    self.id = task
    self.stem = stem
    self.output = output
    self.destination = args["destination"]
  }

  private static func hex(_ value: String, _ count: Int) -> Bool {
    value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }

  private static func component(_ value: String) -> Bool {
    !value.isEmpty && !value.hasPrefix(".") && value.utf8.count <= 240 &&
      !value.contains("/") && !value.contains("\\") &&
      value.unicodeScalars.allSatisfy { $0.value >= 32 && !(127...159).contains($0.value) }
  }

  private static func require(_ file: URL, _ type: FileAttributeType) throws {
    let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
    guard attributes?[.type] as? FileAttributeType == type else { throw DownloadFileError.missing }
  }

  private static func metadata(_ url: URL) throws -> Data {
    try require(url, .typeRegular)
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let data = try file.read(upToCount: 4097), data.count <= 4096 else {
      throw DownloadFileError.missing
    }
    return data
  }

  private var media: [String: String] {
    let title = stem ?? "media"
    return output == "separate"
      ? ["video.m4s": "\(title).video.m4s", "audio.m4s": "\(title).audio.m4s"]
      : ["media.\(output)": "\(title).\(output)"]
  }

  func photoVideo(in root: URL?) throws -> URL {
    guard output != "separate" else { throw DownloadFileError.unsupported }
    if let root {
      guard let video = try verified(in: root).values.first else { throw DownloadFileError.missing }
      return video
    }
    guard destination == nil else { throw DownloadFileError.permission }
    let file = directory.appendingPathComponent("\(stem ?? "media").\(output)")
    try Self.require(file, .typeRegular)
    return file
  }

  // Keep the selected collision suffix privately. A retry after publication
  // but before the SQLite commit must find the same output.
  private var journal: URL { directory.appendingPathComponent(".bilisail-publication") }

  private func recordedFolder(in root: URL) throws -> URL? {
    guard FileManager.default.fileExists(atPath: journal.path) else { return nil }
    guard let name = String(data: try Self.metadata(journal), encoding: .utf8),
          Self.component(name), let stem, name == stem || name.hasPrefix(stem + " (") else {
      throw DownloadFileError.missing
    }
    return root.appendingPathComponent(name, isDirectory: true)
  }

  private func checkOwner(_ folder: URL) throws {
    try Self.require(folder, .typeDirectory)
    let marker = folder.appendingPathComponent(".bilisail-task")
    guard try Self.metadata(marker) == Data(id.utf8) else { throw DownloadFileError.missing }
  }

  func verified(in root: URL) throws -> [String: URL] {
    guard let folder = try recordedFolder(in: root) else { throw DownloadFileError.missing }
    try checkOwner(folder)
    return try media.mapValues { name in
      let url = folder.appendingPathComponent(name)
      try Self.require(url, .typeRegular)
      guard FileManager.default.isReadableFile(atPath: url.path) else { throw DownloadFileError.missing }
      return url
    }
  }

  private func copy(_ source: URL, to target: URL, cancelled: () -> Bool) throws {
    try Self.require(source, .typeRegular)
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    try Data().write(to: target, options: .withoutOverwriting)
    let file = try FileHandle(forWritingTo: target)
    do {
      while let bytes = try input.read(upToCount: 1024 * 1024), !bytes.isEmpty {
        if cancelled() { throw DownloadFileError.cancelled }
        try file.write(contentsOf: bytes)
      }
      try file.synchronize()
    } catch {
      try? file.close()
      throw error
    }
    try file.close()
  }

  func publish(in root: URL, cancelled: () -> Bool) throws -> [String: URL] {
    guard let stem else { throw DownloadFileError.missing }
    let manager = FileManager.default
    if let published = try recordedFolder(in: root), manager.fileExists(atPath: published.path) {
      return try verified(in: root)
    }
    let staging = root.appendingPathComponent(".bilisail-\(id)", isDirectory: true)
    if manager.fileExists(atPath: staging.path) { try removeOwnedFiles(staging) }
    try manager.createDirectory(at: staging, withIntermediateDirectories: false)
    try Data(id.utf8).write(to: staging.appendingPathComponent(".bilisail-task"),
                            options: .withoutOverwriting)
    do {
      for (key, name) in media {
        try copy(directory.appendingPathComponent(key),
                 to: staging.appendingPathComponent(name), cancelled: cancelled)
      }
      for index in 1...1000 {
        if cancelled() { throw DownloadFileError.cancelled }
        let name = index == 1 ? stem : "\(stem) (\(index))"
        let folder = root.appendingPathComponent(name, isDirectory: true)
        if manager.fileExists(atPath: folder.path) { continue }
        try Data(name.utf8).write(to: journal, options: .atomic)
        try manager.moveItem(at: staging, to: folder)
        return try verified(in: root)
      }
      throw DownloadFileError.storage
    } catch {
      try? removeOwnedFiles(staging)
      throw error
    }
  }

  func delete(in root: URL) throws {
    if let folder = try recordedFolder(in: root), FileManager.default.fileExists(atPath: folder.path) {
      try removeOwnedFiles(folder)
    }
    let staging = root.appendingPathComponent(".bilisail-\(id)", isDirectory: true)
    if FileManager.default.fileExists(atPath: staging.path) { try removeOwnedFiles(staging) }
  }

  private func removeOwnedFiles(_ folder: URL) throws {
    try checkOwner(folder)
    let files = media.values.map { folder.appendingPathComponent($0) }
      .filter { FileManager.default.fileExists(atPath: $0.path) }
    for file in files { try Self.require(file, .typeRegular) }
    for file in files + [folder.appendingPathComponent(".bilisail-task")] {
      guard unlink(file.path) == 0 else { throw DownloadFileError.storage }
    }
    // rmdir never removes user-added children.
    _ = rmdir(folder.path)
  }
}
