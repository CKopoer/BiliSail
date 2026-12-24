import '../../core/presentation/television_scope.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_dialog.dart';
import 'television_browse_card.dart';
import '../../core/platform/external_links.dart';
import '../../core/presentation/history_back_region.dart';
import '../../domain/dynamic_post.dart';
import '../../domain/user.dart';
import '../../domain/video.dart';
import 'app_notice.dart';
import 'content_detail_page.dart';
import 'dynamic_post_card.dart';
import 'comments_panel.dart';
import 'dynamic_detail_layout.dart';
import '../../features/article/presentation/article_screen.dart';
import '../../features/dynamic/application/dynamic_actions_controller.dart';
import '../../features/dynamic/application/dynamic_content_state.dart';
import '../../features/dynamic/application/dynamic_management_controller.dart';
import '../../features/dynamic/domain/dynamic_link.dart';
import 'dynamic_post_menu.dart';
import 'dynamic_lottery.dart';
import 'dynamic_poll_dialog.dart';
import 'dynamic_share_dialog.dart';
import 'dynamic_reservation_card.dart';
import 'workspace_link.dart';

class InteractiveDynamicPostCard extends ConsumerWidget {
  const InteractiveDynamicPostCard({
    super.key,
    required this.post,
    this.onOpenUser,
    this.onOpenVideo,
    this.onOpenLink,
    this.onLogin,
    this.expansionState,
    this.inDetail = false,
    this.autofocusPictures = false,
  });
  final DynamicPost post;
  final ValueChanged<UserId>? onOpenUser;
  final ValueChanged<VideoSummary>? onOpenVideo;
  final ValueChanged<Uri>? onOpenLink;
  final VoidCallback? onLogin;
  final DynamicPostExpansionState? expansionState;
  final bool inDetail;
  final bool autofocusPictures;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = dynamicActionsProvider(post.id);
    final state = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    final content = ref.watch(dynamicContentProvider);
    final management = ref.watch(dynamicManagementProvider(post.id));
    final current = content.posts[post.id] ?? state.detail ?? post;
    if (content.hidden(current)) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          content.removed.contains(current.id) ? '动态已删除' : '该UP主已临时屏蔽',
        ),
      );
    }
    void share() =>
        unawaited(showDynamicShareDialog(context, current, onLogin: onLogin));

    void login() =>
        onLogin != null ? onLogin!() : showAppNotice(context, '请先登录后操作');
    void link(Uri url) {
      if (openDynamicLottery(context, url, post: current, onLogin: login)) {
        return;
      }
      final poll = dynamicPollId(url);
      if (poll != null) {
        if (WorkspaceLinkScope.openingInBackground) return;
        unawaited(
          showDynamicPollDialog(
            context,
            poll,
            dynamicId:
                url.queryParameters['dynamic_id'] ??
                _pollDynamicId(current, poll),
            onLogin: login,
            onOpenUser: onOpenUser,
          ),
        );
      } else {
        onOpenLink?.call(url);
      }
    }

    void message() {
      if (!context.mounted) return;
      final message = ref.read(provider).message;
      if (message != null) showAppNotice(context, message);
    }

    Future<void> details({bool focusComments = false}) async {
      var value = current;
      if (value.commentTarget == null &&
          !value.commentForbidden &&
          !value.unavailable) {
        final refreshed = await controller.refresh();
        if (!context.mounted) return;
        if (!refreshed) message();
        value = ref.read(provider).detail ?? current;
      }
      if (!context.mounted) return;
      final container = ProviderScope.containerOf(context);
      await showAppDialog<void>(
        context: context,
        builder: (context) {
          final detail = UncontrolledProviderScope(
            container: container,
            child: DynamicDetailPage(
              post: value,
              inDialog: true,
              focusComments: focusComments,
              onOpenUser: onOpenUser,
              onOpenVideo: onOpenVideo,
              onOpenLink: onOpenLink,
              onLogin: onLogin,
            ),
          );
          if (Theme.of(context).platform != TargetPlatform.iOS) return detail;
          return HistoryBackRegion(
            enabled: true,
            identity: value.id,
            onBack: () => unawaited(Navigator.of(context).maybePop()),
            child: detail,
          );
        },
      );
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DynamicPostCard(
          post: current,
          contentCardBuilder: (owner, card) => card.reservation == null
              ? null
              : DynamicReservationCard(
                  post: owner,
                  card: card,
                  onOpenLink: link,
                  onLogin: login,
                ),
          inDetail: inDetail,
          autofocusPictures: autofocusPictures,
          expansionState: expansionState,
          onOpenUser: onOpenUser,
          onOpenVideo: onOpenVideo,
          onOpenLink: link,
          liked: state.liked,
          likeCount: state.likeCount,
          repostCount: state.repostCount,
          busy: state.busy || management.busy,
          onMore: () => showDynamicPostMenu(
            context,
            current,
            onShare: share,
            onOpenLink: onOpenLink,
            onLogin: onLogin,
          ),
          onOpenDetail: inDetail ? null : () => unawaited(details()),
          onShare: share,
          onComment: inDetail || current.unavailable || current.commentForbidden
              ? null
              : () => unawaited(details(focusComments: true)),
          onLike:
              current.unavailable ||
                  current.likeForbidden ||
                  state.likeUncertain
              ? null
              : () async {
                  if (!state.signedIn) {
                    login();
                    return;
                  }
                  await controller.toggleLike(current);
                  message();
                },
        ),
        if (state.likeUncertain)
          TextButton.icon(
            onPressed: state.busy
                ? null
                : () async {
                    await controller.refresh();
                    message();
                  },
            icon: const Icon(Icons.refresh),
            label: const Text('点赞结果未确认，刷新状态'),
          ),
      ],
    );
    if (!TelevisionScope.active(context) || inDetail) return body;
    return TelevisionBrowseCard(
      identity: post.id,
      label: '${current.authorName}，${current.text}',
      onOpen: () => unawaited(details()),
      allowBackground: false,
      actions: {
        if (!current.commentForbidden && !current.unavailable)
          '评论': () => unawaited(details(focusComments: true)),
        '更多操作': () => showDynamicPostMenu(
          context,
          current,
          onShare: share,
          onOpenLink: onOpenLink,
          onLogin: onLogin,
        ),
      },
      child: body,
    );
  }
}

String? _pollDynamicId(DynamicPost post, String pollId) {
  if (post.contentCards.any(
        (card) => card.url != null && dynamicPollId(card.url!) == pollId,
      ) ||
      post.spans.any(
        (span) =>
            span.linkUrl != null && dynamicPollId(span.linkUrl!) == pollId,
      )) {
    return post.id;
  }
  final original = post.original;
  return original == null ? null : _pollDynamicId(original, pollId);
}

class DynamicDetailPage extends ConsumerWidget {
  const DynamicDetailPage({
    super.key,
    required this.post,
    required this.focusComments,
    this.inDialog = false,
    this.onOpenUser,
    this.onOpenVideo,
    this.onOpenLink,
    this.onLogin,
  });
  final DynamicPost post;
  final bool focusComments, inDialog;
  final ValueChanged<UserId>? onOpenUser;
  final ValueChanged<VideoSummary>? onOpenVideo;
  final ValueChanged<Uri>? onOpenLink;
  final VoidCallback? onLogin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void close() => Navigator.pop(context);
    ValueChanged<T>? navigate<T>(ValueChanged<T>? open) =>
        open == null || !inDialog
        ? open
        : (target) {
            close();
            open(target);
          };
    final openUser = navigate(onOpenUser);
    final openLink = navigate(onOpenLink);
    if (post.articleAddress case final address? when !post.unavailable) {
      final reader = ArticleScreen(
        key: ValueKey(address),
        address: address,
        focusComments: focusComments,
        onBack: inDialog ? close : null,
        onOpenUser: (id) => openUser?.call(id),
        onOpenLink: (url) => openLink?.call(url),
        onOpenWeb: (url) async {
          var opened = false;
          try {
            opened = await ref.read(webLinkOpenerProvider)(url);
          } on PlatformException {
            opened = false;
          }
          if (!opened && context.mounted) {
            showAppNotice(context, '无法打开链接，请稍后重试');
          }
        },
        onLogin: onLogin ?? () => showAppNotice(context, '请先登录后操作'),
      );
      return inDialog
          ? Dialog(
              insetPadding: const EdgeInsets.all(12),
              constraints: const BoxConstraints(
                maxWidth: 1280,
                maxHeight: 1000,
              ),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(width: 1280, child: reader),
            )
          : reader;
    }
    return ContentDetailPage(
      title: '动态详情',
      inDialog: inDialog,
      backButtonKey: const ValueKey('dynamic-detail-back'),
      body: DynamicDetailContent(
        post: post,
        focusComments: focusComments,
        onOpenUser: openUser,
        onOpenVideo: navigate(onOpenVideo),
        onOpenLink: openLink,
        onLogin: onLogin,
      ),
    );
  }
}

class DynamicDetailContent extends ConsumerStatefulWidget {
  const DynamicDetailContent({
    super.key,
    required this.post,
    this.focusComments = false,
    this.onOpenUser,
    this.onOpenVideo,
    this.onOpenLink,
    this.onLogin,
  });

  final DynamicPost post;
  final bool focusComments;
  final ValueChanged<UserId>? onOpenUser;
  final ValueChanged<VideoSummary>? onOpenVideo;
  final ValueChanged<Uri>? onOpenLink;
  final VoidCallback? onLogin;

  @override
  ConsumerState<DynamicDetailContent> createState() =>
      _DynamicDetailContentState();
}

class _DynamicDetailContentState extends ConsumerState<DynamicDetailContent> {
  final _expansion = DynamicPostExpansionState();

  @override
  void initState() {
    super.initState();
    _expansion.setExpanded(widget.post.id, true);
  }

  @override
  Widget build(BuildContext context) {
    final post =
        ref.watch(dynamicActionsProvider(widget.post.id)).detail ?? widget.post;
    final target = post.commentTarget;
    return DynamicDetailLayout(
      focusComments: widget.focusComments,
      content: InteractiveDynamicPostCard(
        post: post,
        inDetail: true,
        autofocusPictures:
            !widget.focusComments && TelevisionScope.active(context),
        expansionState: _expansion,
        onOpenUser: widget.onOpenUser,
        onOpenVideo: widget.onOpenVideo,
        onOpenLink: widget.onOpenLink,
        onLogin: widget.onLogin,
      ),
      comments: target == null || post.commentForbidden || post.unavailable
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  post.commentForbidden ? '该动态已关闭评论' : '该动态暂不支持评论，请在官方页面查看',
                ),
              ),
            )
          : CommentsPanel(
              target: target,
              replyCount: post.commentCount,
              onOpenUser: widget.onOpenUser,
              onLogin: widget.onLogin,
            ),
    );
  }
}
