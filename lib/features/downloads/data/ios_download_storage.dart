import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/download_models.dart';
import '../domain/public_download_storage.dart';

/// Native code resolves the bookmark and coordinates Files provider I/O.
/// Never pass a caller-supplied source path or deletion target to the runner.
final class IosDownloadStorage implements PickedDownloadStorage {
  const IosDownloadStorage();

  static const _channel = MethodChannel('dev.bilisail/download_storage');

  static Map<String, String> taskArguments(DownloadTask task) => {
    'scopeDirectory': p.basename(p.dirname(task.directory)),
    'taskId': task.id,
    'taskDirectory': p.basename(task.directory),
    'output': task.selection.output.name,
    'fileStem': ?task.fileNames.stem,
    'destination': ?task.publicDestination,
  };

  Future<T?> _call<T>(String method, Object args) async {
    try {
      return await _channel
          .invokeMethod<T>(method, args)
          .timeout(
            method == 'publish'
                ? const Duration(minutes: 30)
                : const Duration(seconds: 30),
          );
    } on TimeoutException {
      throw const AppFailure(AppFailureKind.timeout, '文件夹未响应，请检查存储设备后重试');
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'permission' => const AppFailure(
          AppFailureKind.permission,
          '下载目录未授权或不可写，请在下载设置中重新选择文件夹',
        ),
        'cancelled' => const AppFailure(AppFailureKind.cancelled, '保存已取消'),
        'missing' => const AppFailure(AppFailureKind.notFound, '下载文件不存在或无法读取'),
        _ => const AppFailure(AppFailureKind.storage, '无法访问下载目录，请检查可用空间和文件夹权限'),
      };
    } on MissingPluginException {
      throw const AppFailure(AppFailureKind.storage, '系统文件夹服务不可用');
    }
  }

  @override
  Future<void> rememberDirectory(String directory) =>
      _call<void>('rememberDownloadDirectory', directory);

  @override
  Future<void> checkDirectory(String directory) =>
      _call<void>('checkDownloadDirectory', directory);

  Future<Map<String, String>> _media(String method, DownloadTask task) async {
    final result = await _call<Map<Object?, Object?>>(
      method,
      taskArguments(task),
    );
    final keys = task.selection.output.isMerged
        ? [task.mergedFileName]
        : [for (final kind in DownloadTrackKind.values) kind.fileName];
    if (result == null ||
        result.length != keys.length ||
        !keys.every(
          (key) =>
              result[key] is String &&
              Uri.tryParse(result[key] as String)?.scheme == 'file',
        )) {
      throw const AppFailure(AppFailureKind.storage, '下载文件位置无效');
    }
    return result.cast<String, String>();
  }

  @override
  Future<Map<String, String>> publish(
    DownloadTask task,
    Map<String, String> files,
    RequestCancellation cancellation,
  ) async {
    if (cancellation.isCancelled) {
      throw const AppFailure(AppFailureKind.cancelled, '保存已取消');
    }
    void cancel() => unawaited(
      _call<void>('cancel', task.id).onError<AppFailure>((_, _) {}),
    );
    final detach = cancellation.onCancel(cancel);
    try {
      return await _media('publish', task);
    } on AppFailure catch (error) {
      if (error.kind == AppFailureKind.timeout) cancel();
      rethrow;
    } finally {
      detach();
    }
  }

  @override
  Future<void> verify(DownloadTask task) async {
    if (!mapEquals(await _media('verify', task), task.publicFiles)) {
      throw const AppFailure(AppFailureKind.storage, '下载文件位置已变更，请检查原文件夹');
    }
  }

  @override
  Future<void> delete(DownloadTask task) =>
      _call<void>('delete', taskArguments(task));
}
