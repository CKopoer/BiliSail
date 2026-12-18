import 'dart:async';

import 'package:flutter/services.dart';

import '../../../core/logging/core_diagnostic_log.dart';
import '../../../domain/app_failure.dart';
import '../domain/download_models.dart';
import 'ios_download_storage.dart';

final class IosDownloadPhotosExporter {
  IosDownloadPhotosExporter(this.diagnostics);

  static const _channel = MethodChannel('dev.bilisail/download_photos');
  final CoreDiagnosticLog? diagnostics;
  Future<void>? _permissionRequest;

  Future<void> requestAccess() => _permissionRequest ??= _requestAccess()
      .whenComplete(() => _permissionRequest = null);

  Future<void> _requestAccess() async {
    try {
      await _channel
          .invokeMethod<void>('requestAccess')
          .timeout(const Duration(minutes: 1));
    } on PlatformException {
      // The download can proceed. Import records the resulting access state.
    } on TimeoutException {
      // Do not hold the queue if the system prompt never completes.
    } on MissingPluginException {
      // Photos access is optional for offline downloads.
    }
  }

  Future<void> save(DownloadTask task) async {
    final media = task.mergedMedia;
    if (media == null) return;
    AppFailure? failure;
    try {
      await _channel
          .invokeMethod<void>('saveVideo', {
            ...IosDownloadStorage.taskArguments(task),
            'fileName': task.mergedFileName,
          })
          .timeout(const Duration(minutes: 2));
    } on PlatformException catch (error) {
      failure = switch (error.code) {
        'photosDenied' => const AppFailure(
          AppFailureKind.permission,
          '未保存到相册。可在系统设置中允许 BiliSail 添加照片，后续下载将自动导入兼容的视频',
        ),
        'unsupported' => const AppFailure(
          AppFailureKind.playback,
          '相册不支持此视频，建议选择 H.264 和 AAC 的合并 MP4',
        ),
        'permission' || 'missing' => const AppFailure(
          AppFailureKind.notFound,
          '无法读取视频，请检查下载目录和权限',
        ),
        _ => const AppFailure(
          AppFailureKind.storage,
          '保存到相册失败，下载文件已保留，请检查可用空间',
        ),
      };
    } on TimeoutException {
      failure = const AppFailure(AppFailureKind.timeout, '相册未及时响应，请先检查视频是否已保存');
    } on MissingPluginException {
      failure = const AppFailure(AppFailureKind.storage, '系统相册服务不可用');
    }
    diagnostics?.record(
      CoreDiagnosticEvent.downloadPhotosExport,
      mediaFormat: media.output.name,
      outcome: failure == null
          ? CoreDiagnosticOutcome.success
          : CoreDiagnosticOutcome.failed,
      error: failure,
    );
    if (failure != null) throw failure;
  }
}
