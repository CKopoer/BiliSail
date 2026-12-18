// Run with the production DownloadFiles implementation, without UIKit.
let fm = FileManager.default
let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try fm.createDirectory(at: temp, withIntermediateDirectories: false)
defer { try? fm.removeItem(at: temp) }

let root = temp.appendingPathComponent("Provider")
try fm.createDirectory(at: root, withIntermediateDirectories: false)
let scope = String(repeating: "a", count: 16)
let base = temp.appendingPathComponent("BiliSail/offline/\(scope)")
let title = "标题 🎬"
let video = Data([1, 2, 3, 4])

func task(_ digit: String, _ output: String, picked: Bool, legacy: Bool = false) throws -> DownloadFiles {
  let id = String(repeating: digit, count: 32)
  let name = picked || legacy ? id : title + " (2)"
  let folder = base.appendingPathComponent(name)
  try fm.createDirectory(at: folder, withIntermediateDirectories: true)
  try JSONEncoder().encode(["id": id, "scope": "guest"])
    .write(to: folder.appendingPathComponent(".bilisail-task"))
  var args = ["scopeDirectory": scope, "taskDirectory": name, "taskId": id, "output": output]
  if !legacy { args["fileStem"] = title }
  if picked { args["destination"] = root.path }
  if output == "separate" {
    for track in ["video", "audio"] {
      try video.write(to: folder.appendingPathComponent(track + ".m4s"))
    }
  } else {
    let stem = picked || legacy ? "media" : title
    try video.write(to: folder.appendingPathComponent(stem + "." + output))
  }
  return try DownloadFiles(args, documents: temp)
}

func rejected(_ action: () throws -> Void) {
  do {
    try action()
    fatalError("unsafe path was accepted")
  } catch {}
}

let local = try task("a", "mp4", picked: false)
let localVideo = try local.photoVideo(in: nil)
precondition(localVideo.lastPathComponent == title + ".mp4")
let legacy = try task("b", "mp4", picked: false, legacy: true)
let oldVideo = try legacy.photoVideo(in: nil)
precondition(oldVideo.lastPathComponent == "media.mp4")
try fm.removeItem(at: oldVideo)
try fm.createSymbolicLink(at: oldVideo, withDestinationURL: localVideo)
rejected { _ = try legacy.photoVideo(in: nil) }
rejected {
  _ = try DownloadFiles(["taskId": legacy.id, "scopeDirectory": scope,
                         "taskDirectory": "../outside", "output": "mp4"], documents: temp)
}

let existing = root.appendingPathComponent(title)
try fm.createDirectory(at: existing, withIntermediateDirectories: false)
let picked = try task("c", "mp4", picked: true)
let published = try picked.publish(in: root) { false }
let media = try picked.photoVideo(in: root)
precondition(media.deletingLastPathComponent().lastPathComponent == title + " (2)")
precondition(media.lastPathComponent == title + ".mp4")
let bytes = try Data(contentsOf: media)
precondition(bytes == video)
try fm.removeItem(at: picked.directory.appendingPathComponent("media.mp4"))
let retried = try picked.publish(in: root) { false }
precondition(retried == published)
let unrelated = media.deletingLastPathComponent().appendingPathComponent("mine.txt")
try video.write(to: unrelated)
try fm.removeItem(at: media)
try fm.createSymbolicLink(at: media, withDestinationURL: localVideo)
rejected { _ = try picked.photoVideo(in: root) }
rejected { try picked.delete(in: root) }
try fm.removeItem(at: media)
try video.write(to: media)
try picked.delete(in: root)
precondition(!fm.fileExists(atPath: media.path))
for file in [localVideo, unrelated, existing] { precondition(fm.fileExists(atPath: file.path)) }

let split = try task("d", "separate", picked: true)
rejected { _ = try split.publish(in: root) { true } }
let children = try fm.contentsOfDirectory(atPath: root.path)
precondition(children.count == 2)
let tracks = try split.publish(in: root) { false }
precondition(tracks.count == 2 && tracks["audio.m4s"]?.lastPathComponent == title + ".audio.m4s")
rejected { _ = try split.photoVideo(in: root) }
try split.delete(in: root)
let mkv = try task("e", "mkv", picked: true)
let movie = try mkv.publish(in: root) { false }["media.mkv"]!
let marker = movie.deletingLastPathComponent().appendingPathComponent(".bilisail-task")
try Data(picked.id.utf8).write(to: marker)
rejected { try mkv.delete(in: root) }
precondition(fm.fileExists(atPath: movie.path))
