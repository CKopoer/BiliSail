import 'package:flutter/foundation.dart';
import 'package:webview_all/webview_all.dart';

/// Captcha and message pages must share the same Android store lock.
/// Each view gets a fresh session, including when switching between uses.
final class PrivateWebViewEnvironment {
  PrivateWebViewEnvironment._(this.session, this.platform);

  final WebViewSession session;
  final TargetPlatform platform;
  Future<void>? _disposal;
  static bool _androidInUse = false;

  static Future<PrivateWebViewEnvironment> create({
    TargetPlatform? platform,
  }) async {
    final target = platform ?? defaultTargetPlatform;
    final android = target == TargetPlatform.android;
    // Android's WebView has a shared store even in incognito mode. Reserve it
    // through cleanup so a closing view cannot clear a new one's data.
    if (android && _androidInUse) {
      throw StateError('A private WebView is already closing or active');
    }
    if (android) _androidInUse = true;
    WebViewSession? session;
    try {
      session = await WebViewSession.create(
        mode: android
            ? WebViewSessionMode.incognito
            : WebViewSessionMode.isolatedIncognito,
        onPermissionRequest: (request) => request.deny(),
      );
      if (session == null || !session.capabilities.scopedCookies) {
        throw UnsupportedError('A private website store is unavailable');
      }
      final environment = PrivateWebViewEnvironment._(session, target);
      if (android) await environment._clearAndroidStore();
      return environment;
    } catch (_) {
      try {
        await session?.close();
      } finally {
        if (android) _androidInUse = false;
      }
      rethrow;
    }
  }

  Future<void> _clearAndroidStore() async {
    final result = await session.dataManager.clearAllWebsiteData();
    const required = {
      WebViewDataType.cookies,
      WebViewDataType.localStorage,
      WebViewDataType.indexedDb,
      WebViewDataType.cache,
    };
    if (!result.clearedDataTypes.containsAll(required) ||
        result.failures.isNotEmpty) {
      throw StateError('Unable to clear the private WebView store');
    }
  }

  /// Remove the native widget before calling.
  Future<void> dispose() => _disposal ??= _dispose();

  Future<void> _dispose() async {
    try {
      if (platform == TargetPlatform.android) await _clearAndroidStore();
    } finally {
      try {
        await session.close();
      } finally {
        if (platform == TargetPlatform.android) _androidInUse = false;
      }
    }
  }
}
