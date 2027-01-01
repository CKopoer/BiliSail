import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/app_failure.dart';
import '../../domain/clipboard_playback_link.dart';
import '../../domain/request_cancellation.dart';
import 'bilibili_link_resolver.dart';

final clipboardLinkControllerProvider = Provider(
  (ref) => ClipboardLinkController(ref.watch(bilibiliLinkResolverProvider)),
);

/// Shared by the browser and detached player. Only remember the last
/// normalized target, including an explicit part or seek, for this process.
final class ClipboardLinkController {
  ClipboardLinkController(this._resolver);
  final BilibiliLinkResolver _resolver;
  Uri? _handled;
  int _revision = 0;

  Future<void> copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    _revision++;
    _handled = ClipboardPlaybackLink.parse(text)?.target;
  }

  Future<ClipboardPlaybackLink?> read(RequestCancellation request) async {
    final revision = _revision;
    final ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain)
          .timeout(const Duration(seconds: 10));
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on TimeoutException {
      return null;
    }
    if (request.isCancelled || _revision != revision) return null;
    final link = ClipboardPlaybackLink.parse(data?.text ?? '');
    if (link?.target == _handled) return null;
    _handled = null;
    return link;
  }

  void markHandled(ClipboardPlaybackLink link) => _handled = link.target;

  Future<Uri> resolve(
    ClipboardPlaybackLink link,
    RequestCancellation request,
  ) async {
    final lookup = link.lookup;
    if (lookup == null) return link.target;
    final location = await _resolver.resolve(lookup, request);
    if (request.isCancelled) {
      throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
    }
    final target = link.resolvedTarget(location);
    if (target == null) {
      throw const AppFailure(AppFailureKind.protocol, '没有找到支持的站内播放内容');
    }
    return target;
  }
}
