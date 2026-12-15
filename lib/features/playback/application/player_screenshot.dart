import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final playerScreenshotProvider = Provider<PlayerScreenshot?>((ref) => null);

enum ScreenshotResult { saved, busy, unavailable, denied, failed, cancelled }

/// Shared by the direct action and both menus. Never start another native
/// readback while a timed-out one is still completing.
final class PlayerScreenshot {
  PlayerScreenshot(this._save);
  final Future<void> Function(Uint8List bytes) _save;
  bool _busy = false;

  Future<ScreenshotResult> capture(
    VideoFrameExporter output, {
    required bool Function() isCurrent,
  }) async {
    if (_busy) return ScreenshotResult.busy;
    if (!isCurrent()) return ScreenshotResult.cancelled;
    if (!output.canExportFrame.value) return ScreenshotResult.unavailable;
    _busy = true;
    final result = Completer<ScreenshotResult>();
    final deadline = Timer(const Duration(seconds: 3), () {
      result.complete(ScreenshotResult.unavailable);
    });
    Future<ScreenshotResult> run() async {
      try {
        final bytes = await output.exportFrame();
        deadline.cancel();
        if (result.isCompleted || !isCurrent()) {
          return ScreenshotResult.cancelled;
        }
        if (bytes == null || bytes.isEmpty || !output.canExportFrame.value) {
          return ScreenshotResult.unavailable;
        }
        await _save(bytes);
        return ScreenshotResult.saved;
      } on PlatformException catch (error) {
        return switch (error.code) {
          'permission' || 'permission_denied' => ScreenshotResult.denied,
          'busy' => ScreenshotResult.busy,
          'cancelled' => ScreenshotResult.cancelled,
          _ => ScreenshotResult.failed,
        };
      } on Object {
        return ScreenshotResult.failed;
      } finally {
        deadline.cancel();
        _busy = false;
      }
    }

    unawaited(
      run().then((value) {
        if (!result.isCompleted) result.complete(value);
      }),
    );
    return result.future;
  }
}
