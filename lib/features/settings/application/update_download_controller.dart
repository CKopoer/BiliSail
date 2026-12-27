import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/app_update.dart';
import 'settings_controller.dart';

final updateFilesProvider = Provider<UpdateFiles?>((ref) => null);
final updateDownloadProvider =
    NotifierProvider<UpdateDownloadController, UpdateDownload?>(
      UpdateDownloadController.new,
    );

final class UpdateDownload {
  const UpdateDownload(
    this.release,
    this.asset, {
    this.bytes = 0,
    this.path,
    this.message,
    this.opening = false,
    this.speed = 0,
  });
  final AppRelease release;
  final UpdateAsset asset;
  final int bytes, speed;
  final String? path, message;
  final bool opening;
  bool get downloading => path == null && message == null;
}

/// Keep the transfer alive when the update dialog or settings page closes.
final class UpdateDownloadController extends Notifier<UpdateDownload?> {
  RequestCancellation? _active;

  @override
  UpdateDownload? build() {
    ref.onDispose(() => _active?.cancel());
    ref.listen(
      settingsControllerProvider.select((s) => s.value?.checkPrereleaseUpdates),
      (_, enabled) {
        if (enabled == false && state?.release.prerelease == true) cancel();
      },
    );
    return null;
  }

  void cancel() {
    if (state?.opening == true) return;
    _active?.cancel();
    _active = null;
    state = null;
  }

  void reconcile(AppRelease? release) {
    final current = state;
    if (current != null &&
        (release == null ||
            !release.assets.any(
              (a) =>
                  a.releaseId == current.asset.releaseId &&
                  a.id == current.asset.id &&
                  a.digest == current.asset.digest &&
                  a.name == current.asset.name,
            ))) {
      cancel();
    }
  }

  Future<void> start(AppRelease release, UpdateAsset asset) async {
    final files = ref.read(updateFilesProvider);
    final settings = ref.read(settingsControllerProvider).value;
    if (files == null ||
        _active != null ||
        state?.opening == true ||
        settings == null ||
        (release.prerelease && !settings.checkPrereleaseUpdates)) {
      return;
    }
    final token = _active = RequestCancellation();
    state = UpdateDownload(release, asset);
    final clock = Stopwatch()..start();
    var previous = 0;
    try {
      final path = await files
          .download(asset, settings.updateMirror, token, (bytes) {
            if (!ref.mounted || token.isCancelled) return;
            final elapsed = clock.elapsedMilliseconds;
            if (elapsed < 250 && bytes != asset.size) return;
            state = UpdateDownload(
              release,
              asset,
              bytes: bytes,
              speed: elapsed > 0 ? (bytes - previous) * 1000 ~/ elapsed : 0,
            );
            previous = bytes;
            clock.reset();
          })
          .timeout(const Duration(minutes: 30));
      if (ref.mounted && !token.isCancelled) {
        state = UpdateDownload(release, asset, path: path);
      }
    } on Exception catch (error) {
      if (!ref.mounted || token.isCancelled) return;
      token.cancel();
      state = UpdateDownload(
        release,
        asset,
        message: switch (error) {
          AppFailure() => error.message,
          TimeoutException() => '下载超时，请切换下载源后重试',
          FileSystemException() => '无法保存更新文件，请检查可用空间',
          _ => '下载失败，请检查网络或切换下载源',
        },
      );
    } finally {
      if (identical(token, _active)) _active = null;
    }
  }

  Future<void> open({bool save = false}) async {
    final current = state;
    final path = current?.path;
    final files = ref.read(updateFilesProvider);
    if (current == null || files == null || path == null || current.opening) {
      return;
    }
    final asset = current.asset;
    state = UpdateDownload(current.release, asset, path: path, opening: true);
    String? message;
    var valid = true;
    try {
      message = await files.open(asset, path, save: save);
    } on AppFailure catch (error) {
      valid = error.kind != AppFailureKind.protocol;
      message = error.message;
    } on FileSystemException {
      valid = false;
      message = '文件不可用，请重新下载';
    } on Exception {
      message = '无法打开安装包，请检查系统权限或前往 Release 手动安装';
    }
    if (ref.mounted) {
      state = UpdateDownload(
        current.release,
        asset,
        path: valid ? path : null,
        message: message,
      );
    }
  }
}
