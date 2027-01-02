import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final androidPlaybackLinksProvider = Provider<AndroidPlaybackLinks?>(
  (_) => null,
);

typedef AndroidLinkInput = ({String value, bool shared});

/// The main Flutter view is the only consumer. Notifications carry no data:
/// a startup poll and a concurrent notification can only take a link once.
final class AndroidPlaybackLinks {
  const AndroidPlaybackLinks();

  static const _channel = MethodChannel('bilisail/playback_links');

  void onAvailable(VoidCallback? callback) {
    _channel.setMethodCallHandler(
      callback == null
          ? null
          : (call) async {
              if (call.method == 'available') callback();
            },
    );
  }

  Future<AndroidLinkInput?> take() async {
    final event = await _invoke<Object>('take');
    return switch (event) {
      {'url': final String value} => (value: value, shared: false),
      {'text': final String value} => (value: value, shared: true),
      _ => null,
    };
  }

  Future<int?> associatedCount() => _invoke<int>('associatedCount');

  Future<bool> openSettings() async =>
      await _invoke<bool>('openSettings') ?? false;

  static Future<T?> _invoke<T>(String method) async {
    try {
      return await _channel
          .invokeMethod<T>(method)
          .timeout(const Duration(seconds: 2));
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }
}
