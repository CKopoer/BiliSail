import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/bilibili_webview.dart';
import '../../domain/dynamic_post.dart';
import 'dynamic_share_dialog.dart';
import 'workspace_link.dart';

/// Keep the detail route open underneath the lottery. A forward refers to
/// the post that actually owns the draw, not the item at the top of the feed.
bool openDynamicLottery(
  BuildContext context,
  Uri url, {
  required DynamicPost? post,
  VoidCallback? onLogin,
}) {
  if (!isLotteryPage(url)) return false;
  if (WorkspaceLinkScope.openingInBackground) return true;
  final query = url.queryParameters;
  final id = query['business_id'];
  VoidCallback? repost;
  if (id != null && query.length == 1) {
    var owner = post;
    while (owner != null && owner.id != id) {
      owner = owner.original;
    }
    final target = owner;
    if (target != null && !target.unavailable && !target.repostForbidden) {
      repost = () =>
          unawaited(showDynamicShareDialog(context, target, onLogin: onLogin));
    }
  }
  final open = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(lotteryPageOpenerProvider);
  unawaited(open(context, url, onRepost: repost));
  return true;
}
