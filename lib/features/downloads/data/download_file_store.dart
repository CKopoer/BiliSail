import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../playback/domain/playback_repository.dart'
    show SubtitleCue, TimedComment;
import '../domain/download_models.dart';

// Only send the JSON inputs. The cover, repository and platform directory
// callback must stay on the caller's isolate.
Future<void> _writeExtrasFile(
  String path,
  List<TimedComment> comments,
  List<DownloadedSubtitle> subtitles,
  List<String> warnings,
) {
  var remainingCues = 100000;
  final tracks = subtitles.take(16).map((subtitle) {
    final cues = _limited(subtitle.cues, remainingCues.clamp(0, 20000));
    remainingCues -= cues.length;
    return {
      'label': subtitle.label,
      if (subtitle.languageCode.isNotEmpty &&
          subtitle.languageCode.length <= 256)
        'languageCode': subtitle.languageCode,
      'type': ?subtitle.type,
      'aiType': ?subtitle.aiType,
      'cues': cues,
    };
  }).toList();
  final payload = {
    'version': 1,
    'comments': _limited(comments, 60000),
    'subtitles': tracks,
    'warnings': _limited(warnings, 100),
  };
  if (comments.isEmpty && subtitles.isEmpty && warnings.isEmpty) {
    return File(path).writeAsString(jsonEncode(payload), flush: true);
  }
  return Isolate.run(() {
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const AppFailure(AppFailureKind.storage, '下载文件不能是符号链接');
    }
    final handle = File(path).openSync(mode: FileMode.write);
    try {
      // Convert one comment/cue at a time, with backpressure from the file.
      JsonUtf8Encoder(
        null,
        _extrasEntry,
        64 * 1024,
      ).startChunkedConversion(_ExtrasSink(handle)).add(payload);
    } on JsonUnsupportedObjectError catch (error) {
      // The encoder wraps sink errors while converting a custom object.
      if (error.cause case final AppFailure failure) throw failure;
      rethrow;
    } finally {
      handle.closeSync();
    }
  }, debugName: 'download-extras');
}

List<T> _limited<T>(List<T> values, int max) =>
    values.length <= max ? values : values.sublist(0, max);

Object _extrasEntry(Object? value) => switch (value) {
  TimedComment comment => {
    'id': comment.id,
    'positionMs': comment.position.inMilliseconds,
    'text': comment.text,
    'mode': comment.mode,
    'color': comment.color,
    'fontSize': comment.fontSize,
    'weight': comment.weight,
    'colorful': comment.colorful,
  },
  SubtitleCue cue => {
    'startMs': cue.start.inMilliseconds,
    'endMs': cue.end.inMilliseconds,
    'text': cue.text,
  },
  _ => throw ArgumentError('Unexpected download extras value'),
};

final class _ExtrasSink implements Sink<List<int>> {
  _ExtrasSink(this.handle);
  final RandomAccessFile handle;
  var _bytes = 0;

  @override
  void add(List<int> data) {
    _bytes += data.length;
    if (_bytes > 32 * 1024 * 1024) {
      throw const AppFailure(AppFailureKind.storage, '离线附属内容超过容量限制');
    }
    handle.writeFromSync(data);
  }

  @override
  void close() => handle.flushSync();
}

final class DownloadFileStore {
  const DownloadFileStore({
    this.trustedDocumentsDirectory,
    this.restoreDirectoryAccess,
    this.rememberDirectoryAccess,
  });

  final Future<void> Function(String)? restoreDirectoryAccess;
  final Future<void> Function(String)? rememberDirectoryAccess;

  /// A mobile app's platform-provided documents directory, never a DB path.
  /// Desktop downloads retain the strict filesystem-root boundary.
  final Future<String?> Function()? trustedDocumentsDirectory;

  /// An iOS update can relocate the entire application container. Only the
  /// last two components come from the task, and ownership must still match.
  Future<DownloadTask> restoreDocumentTask(
    DownloadTask task,
    String root,
  ) async {
    final path = task.directory;
    final scope = p.dirname(path);
    final recordedRoot = p.dirname(scope);
    if (p.equals(root, recordedRoot) ||
        !p.isAbsolute(path) ||
        p.split(path).contains('..') ||
        p.basename(recordedRoot) != 'offline' ||
        p.basename(p.dirname(recordedRoot)) != 'BiliSail' ||
        p.basename(p.dirname(p.dirname(recordedRoot))) != 'Documents') {
      return task;
    }
    final restored = task.copyWith(
      directory: p.join(root, p.basename(scope), p.basename(path)),
    );
    await ownedDirectory(restored);
    return restored;
  }

  /// Check the same path boundary as enqueue before replacing a working setting.
  Future<void> checkWritableDirectory(String path) async {
    final root = await _rootDirectory(path, create: true);
    try {
      final probe = await root.createTemp('.bilisail-');
      await probe.delete();
    } on FileSystemException {
      throw const AppFailure(AppFailureKind.storage, '无法写入下载目录，请检查权限或更换目录');
    }
  }

  Future<String> createTaskDirectory(
    String rootPath,
    String scope,
    String id, {
    DownloadFileNames fileNames = DownloadFileNames.legacy,
  }) async {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) {
      throw const AppFailure(AppFailureKind.storage, '下载任务标识无效');
    }
    final root = await _rootDirectory(rootPath, create: true);
    final scopeName = sha256
        .convert(utf8.encode(scope))
        .toString()
        .substring(0, 16);
    final scopeDirectory = Directory(p.join(root.path, scopeName));
    await _requireDirectory(scopeDirectory.path, create: true);
    final stem = fileNames.stem;
    final base = stem ?? id;
    for (var index = 1; index <= _maxFolderIndex; index++) {
      final name = index == 1 ? base : '$base ($index)';
      final path = p.join(scopeDirectory.path, name);
      if (stem != null &&
          await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.notFound) {
        continue;
      }
      await _requireDirectory(path, create: true);
      final marker = File(p.join(path, '.bilisail-task'));
      // Directory.create also succeeds for an existing directory. Only one
      // concurrent enqueue may claim its marker, even for identical titles.
      try {
        await marker.create(exclusive: true);
      } on PathExistsException {
        if (stem != null) continue;
        throw const AppFailure(AppFailureKind.storage, '下载任务目录已存在');
      }
      // The task is not visible in SQLite until this write has been flushed.
      // Keep the exclusive marker in place for the entire claim.
      if (await FileSystemEntity.type(marker.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const AppFailure(AppFailureKind.storage, '下载目录归属标记无效');
      }
      await marker.writeAsString(
        jsonEncode({'id': id, 'scope': scope}),
        flush: true,
      );
      return path;
    }
    throw const AppFailure(AppFailureKind.storage, '同名文件夹过多，请更换下载目录');
  }

  static const _maxFolderIndex = 1000;

  static bool _matchesTaskDirectory(DownloadTask task, String name) {
    // Older downloads and Android's private staging use the opaque task ID.
    if (name == task.id) return true;
    final stem = task.fileNames.stem;
    if (stem == null || task.publicDestination != null) return false;
    if (name == stem) return true;
    if (!name.startsWith('$stem (') || !name.endsWith(')')) return false;
    final index = int.tryParse(
      name.substring(stem.length + 2, name.length - 1),
    );
    return index != null &&
        index >= 2 &&
        index <= _maxFolderIndex &&
        name == '$stem ($index)';
  }

  Future<Directory> ownedDirectory(DownloadTask task) async {
    final recorded = p.normalize(task.directory);
    final parent = p.dirname(recorded);
    final name = p.basename(recorded);
    final expectedScope = sha256
        .convert(utf8.encode(task.scope))
        .toString()
        .substring(0, 16);
    if (!p.isAbsolute(task.directory) ||
        p.split(task.directory).contains('..') ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(task.id) ||
        !_matchesTaskDirectory(task, name) ||
        p.basename(parent) != expectedScope) {
      throw const AppFailure(AppFailureKind.storage, '下载目录无效');
    }
    final root = await _rootDirectory(p.dirname(parent));
    final directory = Directory(p.join(root.path, expectedScope, name));
    await _requireDirectoryChain(directory.path, boundary: root.path);
    final marker = File(p.join(directory.path, '.bilisail-task'));
    if (await FileSystemEntity.type(marker.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const AppFailure(AppFailureKind.storage, '下载目录缺少归属标记');
    }
    final Object? decoded = jsonDecode(await marker.readAsString());
    if (decoded is! Map ||
        decoded['id'] != task.id ||
        decoded['scope'] != task.scope) {
      throw const AppFailure(AppFailureKind.storage, '下载目录归属不匹配');
    }
    return directory;
  }

  Future<File> taskFile(DownloadTask task, String name) async {
    if (!const {'extras.json', 'cover.img', 'manifest.json'}.contains(name) &&
        !_mediaFiles(task).contains(name)) {
      throw const AppFailure(AppFailureKind.storage, '下载文件名无效');
    }
    final directory = await ownedDirectory(task);
    final file = File(p.join(directory.path, name));
    if (await FileSystemEntity.type(file.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const AppFailure(AppFailureKind.storage, '下载文件不能是符号链接');
    }
    return file;
  }

  Future<DownloadTrackProgress> completeTrack(
    DownloadTask task,
    DownloadTrackProgress track,
  ) async {
    final part = await taskFile(task, '${track.fileName}.part');
    final finalFile = await taskFile(task, track.fileName);
    if (!await part.exists() ||
        track.totalBytes == null ||
        await part.length() != track.totalBytes) {
      throw const AppFailure(AppFailureKind.storage, '媒体文件长度不完整');
    }
    if (await finalFile.exists()) await finalFile.delete();
    await part.rename(finalFile.path);
    return track.copyWith(committed: true);
  }

  Future<bool> verifyTrack(
    DownloadTask task,
    DownloadTrackProgress track,
  ) async {
    if (!track.complete || track.fileName != task.trackFileName(track.kind)) {
      return false;
    }
    final file = await taskFile(task, track.fileName);
    return _canOpen(file);
  }

  Future<void> writeExtras(
    DownloadTask task,
    DownloadExtras extras, {
    RequestCancellation? cancellation,
  }) async {
    void checkCancelled() {
      if (cancellation?.isCancelled == true) {
        throw const AppFailure(AppFailureKind.cancelled, '下载已取消');
      }
    }

    checkCancelled();
    final file = await taskFile(task, 'extras.json');
    final temp = await _checkedTemp(file);
    try {
      checkCancelled();
      await _writeExtrasFile(
        temp.path,
        extras.comments,
        extras.subtitles,
        extras.warnings,
      );
      // Recheck the boundary after the worker closed its file. Never expose
      // partial or cancelled data to the offline reader or a resumed task.
      final target = await taskFile(task, 'extras.json');
      if (!p.equals(target.path, file.path)) {
        throw const AppFailure(AppFailureKind.storage, '下载目录已变更');
      }
      await _checkedTemp(target);
      checkCancelled();
      await temp.rename(target.path);
    } catch (_) {
      // Do not remove anything through a replaced task directory or link.
      final directory = await ownedDirectory(task);
      if (p.equals(directory.path, temp.parent.path) &&
          await FileSystemEntity.type(temp.path, followLinks: false) ==
              FileSystemEntityType.file) {
        await temp.delete();
      }
      rethrow;
    }
    if (extras.cover case final bytes?) {
      if (bytes.length <= 4 * 1024 * 1024) {
        await _atomicWrite(await taskFile(task, 'cover.img'), bytes);
      }
    }
  }

  Future<void> writeManifest(DownloadTask task) async {
    if (task.tracks.length != 2 ||
        !task.tracks.every((track) => track.complete)) {
      throw const AppFailure(AppFailureKind.storage, '媒体轨道尚未完成');
    }
    if (task.selection.output.isMerged && task.mergedMedia == null) {
      throw const AppFailure(AppFailureKind.storage, '合并文件尚未完成');
    }
    await _atomicWrite(
      await taskFile(task, 'manifest.json'),
      utf8.encode(
        jsonEncode({
          'version': task.selection.output.isMerged ? 2 : 1,
          'id': task.id,
          'scope': task.scope,
          'itemKey': task.item.key,
          'quality': task.video.quality,
          'codec': task.video.codec.name,
          if (task.selection.audioQuality case final audioQuality?)
            'audioQuality': audioQuality.name,
          if (task.selection.output.isMerged)
            'merged': {
              'fileName': task.mergedFileName,
              'bytes': task.mergedMedia?.bytes,
              'sha256': task.mergedMedia?.sha256,
            },
          'tracks': task.tracks
              .map(
                (track) => {
                  'kind': track.kind.name,
                  'identity': track.identity,
                  'fileName': track.fileName,
                  'bytes': track.bytes,
                  'sha256': track.sha256,
                  if (track.audioQuality case final audioQuality?)
                    'audioQuality': audioQuality.name,
                },
              )
              .toList(),
        }),
      ),
    );
  }

  Future<bool> verifyCompleted(DownloadTask task) async {
    await ownedDirectory(task);
    if (task.selection.output.isMerged) {
      if (!await verifyMerged(task)) {
        throw const AppFailure(AppFailureKind.storage, '离线视频文件不存在或无法读取');
      }
      return true;
    }
    for (final kind in DownloadTrackKind.values) {
      final track = task.tracks
          .where((track) => track.kind == kind)
          .firstOrNull;
      if (track == null || !await verifyTrack(task, track)) {
        throw AppFailure(
          AppFailureKind.storage,
          kind == DownloadTrackKind.audio ? '离线音频文件不存在或无法读取' : '离线视频文件不存在或无法读取',
        );
      }
    }
    return true;
  }

  // Check accessibility without reading media bytes or comparing old metadata.
  static Future<bool> _canOpen(File file) async {
    if (!await file.exists()) return false;
    final handle = await file.open();
    await handle.close();
    return true;
  }

  Future<DownloadMergedMedia> completeMerged(DownloadTask task) async {
    final part = await taskFile(task, '${task.selection.output.fileName}.part');
    final length = await part.length();
    if (length <= 0) {
      throw const AppFailure(AppFailureKind.storage, '合并文件为空');
    }
    final handle = await part.open(mode: FileMode.append);
    try {
      await handle.flush();
    } finally {
      await handle.close();
    }
    final output = await taskFile(task, task.mergedFileName);
    if (await output.exists()) await output.delete();
    await part.rename(output.path);
    return DownloadMergedMedia(bytes: length, output: task.selection.output);
  }

  Future<bool> verifyMerged(DownloadTask task) async {
    final media = task.mergedMedia;
    if (media == null ||
        !task.selection.output.isMerged ||
        media.output != task.selection.output) {
      return false;
    }
    return _canOpen(await taskFile(task, task.mergedFileName));
  }

  /// Call only after the merged file, manifest and SQLite commit succeeded.
  Future<void> removeSourceTracks(DownloadTask task) async {
    if (!task.selection.output.isMerged) return;
    final sources = [
      await taskFile(task, 'video.m4s'),
      await taskFile(task, 'audio.m4s'),
    ];
    if (!await sources[0].exists() && !await sources[1].exists()) return;
    if (!await verifyCompleted(task)) {
      return;
    }
    for (final file in sources) {
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> deleteOwned(DownloadTask task) async {
    final directory = await ownedDirectory(task);
    // Refuse recursion if a child has been replaced by a symlink.
    await for (final child in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (await FileSystemEntity.type(child.path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw const AppFailure(AppFailureKind.storage, '下载目录包含符号链接');
      }
    }
    await directory.delete(recursive: true);
  }

  // Allow only this task's exact file names, never an arbitrary media suffix.
  static Iterable<String> _mediaFiles(DownloadTask task) sync* {
    for (final kind in DownloadTrackKind.values) {
      final name = task.trackFileName(kind);
      yield name;
      yield '$name.part';
    }
    if (task.selection.output.isMerged) {
      yield task.mergedFileName;
      yield '${task.selection.output.fileName}.part';
    }
  }

  Future<void> resetMedia(DownloadTask task) async {
    for (final name in ['manifest.json', ..._mediaFiles(task)]) {
      final file = await taskFile(task, name);
      if (await file.exists()) await file.delete();
    }
  }

  static Future<File> _checkedTemp(File file) async {
    final temp = File('${file.path}.tmp');
    if (await FileSystemEntity.type(temp.path, followLinks: false) ==
            FileSystemEntityType.link ||
        await FileSystemEntity.type(file.path, followLinks: false) ==
            FileSystemEntityType.link) {
      throw const AppFailure(AppFailureKind.storage, '下载文件不能是符号链接');
    }
    return temp;
  }

  static Future<void> _atomicWrite(File file, List<int> bytes) async {
    final temp = await _checkedTemp(file);
    final handle = await temp.open(mode: FileMode.write);
    try {
      await handle.writeFrom(bytes);
      await handle.flush();
    } finally {
      await handle.close();
    }
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }

  Future<Directory> _rootDirectory(String path, {bool create = false}) async {
    if (!p.isAbsolute(path) || p.split(path).contains('..')) {
      throw const AppFailure(AppFailureKind.storage, '下载目录无效');
    }
    var root = p.normalize(path);
    await restoreDirectoryAccess?.call(root);
    final documents = await trustedDocumentsDirectory?.call();
    String? boundary;
    if (documents != null) {
      // Use the platform spelling directly: resolving it can itself require
      // inspecting system ancestors that Android does not allow us to inspect.
      // Only a DIFFERENT legacy spelling needs canonical identity verification.
      if (!p.isAbsolute(documents) ||
          p.basename(root) != 'offline' ||
          p.basename(p.dirname(root)) != 'BiliSail') {
        throw const AppFailure(AppFailureKind.storage, '下载目录不在应用离线目录内');
      }
      boundary = p.normalize(documents);
      final recordedAnchor = p.dirname(p.dirname(root));
      if (!p.equals(recordedAnchor, boundary)) {
        try {
          final expected = await Directory(boundary).resolveSymbolicLinks();
          final recorded = await Directory(recordedAnchor)
              .resolveSymbolicLinks();
          if (!p.equals(recorded, expected)) {
            throw const AppFailure(AppFailureKind.storage, '下载目录不在应用离线目录内');
          }
        } on FileSystemException {
          throw const AppFailure(AppFailureKind.storage, '无法验证旧下载目录归属');
        }
      }
      // This one platform-owned entry may be a system alias; its children may
      // not. Never use a DB path as the traversal boundary or the I/O prefix.
      if (await FileSystemEntity.type(boundary) !=
          FileSystemEntityType.directory) {
        throw const AppFailure(AppFailureKind.storage, '应用下载目录不存在或无法访问');
      }
      root = p.join(boundary, 'BiliSail', 'offline');
    }
    await _requireDirectoryChain(root, boundary: boundary, create: create);
    return Directory(root);
  }

  static Future<void> _requireDirectoryChain(
    String path, {
    String? boundary,
    bool create = false,
  }) async {
    final directories = <String>[];
    var current = p.normalize(path);
    if (boundary != null &&
        !p.equals(current, boundary) &&
        !p.isWithin(boundary, current)) {
      throw const AppFailure(AppFailureKind.storage, '下载目录超出安全边界');
    }
    while (current != boundary) {
      directories.add(current);
      final parent = p.dirname(current);
      if (parent == current) break;
      current = parent;
    }
    // Check each existing parent before creating anything below it.
    for (final directory in directories.reversed) {
      await _requireDirectory(directory, create: create);
    }
  }

  static Future<void> _requireDirectory(
    String path, {
    bool create = false,
  }) async {
    var type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound && create) {
      try {
        await Directory(path).create();
      } on FileSystemException {
        throw const AppFailure(AppFailureKind.storage, '无法访问或创建下载目录');
      }
      type = await FileSystemEntity.type(path, followLinks: false);
    }
    if (type == FileSystemEntityType.directory) return;
    if (type == FileSystemEntityType.link) {
      throw const AppFailure(AppFailureKind.storage, '下载路径不能穿过符号链接');
    }
    if (type == FileSystemEntityType.notFound) {
      // Dart also returns notFound for lookup errors (including access denial).
      throw const AppFailure(AppFailureKind.storage, '下载目录不存在或无法访问');
    }
    throw const AppFailure(AppFailureKind.storage, '下载路径包含非目录节点');
  }
}
