import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../domain/app_failure.dart';

const _desktopPicker = MethodChannel('bilisail/image_picker');
const _iosPicker = MethodChannel('dev.bilisail/download_storage');

/// Desktop browsing and app-owned download staging; Android selects shared folders separately.
final class FileAccessService {
  const FileAccessService();
  bool get canOpenDirectory => Platform.isWindows || Platform.isMacOS;
  bool get canChooseDownloadDirectory =>
      Platform.isWindows ||
      Platform.isMacOS ||
      Platform.isLinux ||
      Platform.isIOS;

  // An ungranted host path can be writable on a private, transient tmpfs.
  bool get requiresDownloadDirectoryPicker =>
      Platform.isIOS ||
      Platform.isLinux && Platform.environment.containsKey('FLATPAK_ID');

  MethodChannel get _picker => Platform.isIOS ? _iosPicker : _desktopPicker;

  Future<String?> Function(int, String?)? get downloadDirectoryPicker =>
      canChooseDownloadDirectory ? _pickDownloadDirectory : null;

  Future<void> discardDownloadDirectory(String selected) async {
    try {
      await _picker.invokeMethod<void>('discardDownloadDirectory', selected);
    } on MissingPluginException {
      // The runner releases outstanding permissions when its engine shuts down.
    }
  }

  Future<String?> _pickDownloadDirectory(
    int viewId,
    String? initialDirectory,
  ) async {
    try {
      if (Platform.isWindows || Platform.isMacOS || Platform.isIOS) {
        final paths = await _picker.invokeListMethod<String>(
          'pickDownloadDirectory',
          {'viewId': viewId, 'initialDirectory': initialDirectory},
        );
        if (paths != null && paths.isEmpty) return null;
        if (paths == null ||
            paths.length != 1 ||
            !path.isAbsolute(paths.single)) {
          throw const AppFailure(AppFailureKind.storage, '无法读取所选目录');
        }
        return paths.single;
      }
      // GtkFileChooserNative can grant access through the Flatpak portal.
      final selected = await getDirectoryPath(
        initialDirectory: requiresDownloadDirectoryPicker
            ? null
            : initialDirectory,
        confirmButtonText: '选择目录',
        canCreateDirectories: true,
      );
      if (selected == null || !requiresDownloadDirectoryPicker) return selected;
      return await resolveFlatpakDirectory(
        selected,
        Platform.environment['XDG_RUNTIME_DIR'],
      );
    } on PlatformException catch (error) {
      if (error.code == 'picker_busy') {
        throw const AppFailure(AppFailureKind.storage, '请先关闭已打开的文件选择器');
      }
      if (error.code == 'permission') {
        throw const AppFailure(AppFailureKind.permission, '无法访问所选文件夹，请重新选择');
      }
      throw const AppFailure(AppFailureKind.storage, '无法打开目录选择器，请重试');
    } on MissingPluginException {
      throw const AppFailure(AppFailureKind.storage, '系统目录选择器不可用');
    }
  }

  // Flatpak may alias the portal mount to /run/flatpak/doc. Keep every child
  // intact for DownloadFileStore's no-link checks.
  @visibleForTesting
  static Future<String> resolveFlatpakDirectory(
    String selected,
    String? runtime,
  ) async {
    const unavailable = AppFailure(AppFailureKind.storage, '无法访问所选目录，请重新选择');
    if (!path.isAbsolute(selected) ||
        path.split(selected).contains('..') ||
        !await Directory(selected).exists()) {
      throw unavailable;
    }
    if (runtime == null) return selected;
    final portal = path.join(runtime, 'doc');
    if (!path.isWithin(portal, selected)) return selected;
    try {
      final mount = await Directory(portal).resolveSymbolicLinks();
      return path.join(mount, path.relative(selected, from: portal));
    } on FileSystemException {
      throw unavailable;
    }
  }

  /// Mobile document containers can have system aliases above the app's root.
  /// Download children must still be checked without links.
  Future<String?> trustedDownloadDocumentsDirectory() async =>
      Platform.isAndroid || Platform.isIOS
      ? (await getApplicationDocumentsDirectory()).path
      : null;

  Future<String> defaultDownloadDirectory() async {
    // Flatpak exposes XDG_DATA_HOME as persistent app-owned storage. The host's
    // Documents path may be outside the sandbox, even when it can be discovered.
    final root = Platform.isLinux
        ? await getApplicationSupportDirectory()
        : await getApplicationDocumentsDirectory();
    return Platform.isLinux
        ? path.join(root.path, 'offline')
        : path.join(root.path, 'BiliSail', 'offline');
  }

  Future<void> openDirectory(String directory) async {
    if (!canOpenDirectory) return;
    try {
      final folder = Directory(directory);
      if (!await folder.exists()) {
        throw const AppFailure(AppFailureKind.storage, '下载目录已不存在');
      }
      final absolute = folder.absolute.path;
      if (Platform.isWindows) {
        await Process.start('explorer.exe', [
          absolute,
        ], mode: ProcessStartMode.detached);
      } else {
        final result = await Process.run('open', [absolute]);
        if (result.exitCode != 0) {
          throw const AppFailure(AppFailureKind.storage, '无法打开下载目录');
        }
      }
    } on ProcessException {
      throw const AppFailure(AppFailureKind.storage, '无法打开下载目录');
    } on FileSystemException {
      throw const AppFailure(AppFailureKind.storage, '无法访问下载目录');
    }
  }
}

/// Reopen saved grants lazily, including folders used only by older tasks.
final class MacOSDownloadDirectoryAccess {
  final _restored = <String, Future<void>>{};

  Future<void> restore(String root) => _restored.putIfAbsent(root, () async {
    try {
      await _desktopPicker.invokeMethod<void>('restoreDownloadDirectory', root);
    } on PlatformException {
      _restored.remove(root);
      throw const AppFailure(AppFailureKind.storage, '无法恢复目录授权，请重新选择文件夹');
    }
  });

  Future<void> remember(String root) async {
    try {
      await _desktopPicker.invokeMethod<void>(
        'rememberDownloadDirectory',
        root,
      );
    } on PlatformException {
      throw const AppFailure(AppFailureKind.storage, '无法保存目录授权，请重新选择文件夹');
    }
  }
}
