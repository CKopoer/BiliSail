import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../domain/app_failure.dart';

class SettingsFilePicker {
  const SettingsFilePicker();
  static const maxBytes = 2 * 1024 * 1024;
  static const _desktop = MethodChannel('bilisail/image_picker');
  static const _android = MethodChannel('bilisail/settings_file');
  static const _ios = MethodChannel('dev.bilisail/download_storage');
  static const _json = XTypeGroup(label: 'JSON', extensions: ['json']);
  static const _tooLarge = AppFailure(AppFailureKind.storage, '设置文件不能超过 2 MB');

  Future<Uint8List?> open(int viewId) async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS) {
        final channel = defaultTargetPlatform == TargetPlatform.android
            ? _android
            : _ios;
        return await channel.invokeMethod<Uint8List>('openSettings');
      }
      final selected = await _desktopPath(viewId, save: false);
      if (selected == null) return null;
      final file = await File(selected).open();
      try {
        if (await file.length() > maxBytes) throw _tooLarge;
        final bytes = await file.read(maxBytes + 1);
        if (bytes.length > maxBytes) throw _tooLarge;
        return bytes;
      } finally {
        await file.close();
      }
    } on PlatformException catch (error) {
      if (error.code == 'too_large') throw _tooLarge;
      rethrow;
    }
  }

  Future<bool> save(int viewId, Uint8List bytes) async {
    if (bytes.length > maxBytes) throw _tooLarge;
    if (defaultTargetPlatform == TargetPlatform.android) {
      return await _android.invokeMethod<bool>('saveSettings', bytes) ?? false;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      // The document picker exports a copy and never grants a destination path.
      final temp = await (await getTemporaryDirectory()).createTemp(
        'settings-',
      );
      final file = File(path.join(temp.path, 'BiliSail-settings.json'));
      try {
        await file.writeAsBytes(bytes, flush: true);
        return await _ios.invokeMethod<bool>('saveSettings', file.path) ??
            false;
      } finally {
        if (await file.exists()) await file.delete();
        await temp.delete();
      }
    }
    final selected = await _desktopPath(viewId, save: true);
    if (selected == null) return false;
    await File(selected).writeAsBytes(bytes, flush: true);
    return true;
  }

  Future<String?> _desktopPath(int viewId, {required bool save}) async {
    if (defaultTargetPlatform == TargetPlatform.linux) {
      if (save) {
        return (await getSaveLocation(
          suggestedName: 'BiliSail-settings.json',
          acceptedTypeGroups: const [_json],
        ))?.path;
      }
      return (await openFile(acceptedTypeGroups: const [_json]))?.path;
    }
    final paths = await _desktop.invokeListMethod<String>(
      save ? 'saveSettings' : 'openSettings',
      {'viewId': viewId},
    );
    if (paths != null && paths.isEmpty) return null;
    if (paths == null || paths.length != 1 || !path.isAbsolute(paths.single)) {
      throw const AppFailure(AppFailureKind.storage, '无法访问所选文件');
    }
    return paths.single;
  }
}
