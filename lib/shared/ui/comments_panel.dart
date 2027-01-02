import '../../core/presentation/motion_preferences.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_dialog.dart';
import '../../core/presentation/television_scope.dart';
import 'television_send_confirmation.dart';
import 'television_text_field.dart';
import 'workspace_link.dart';
import 'content_link_scope.dart';
import '../../domain/content_link.dart';
import '../../core/presentation/workspace_activity.dart';
import '../../core/presentation/page_back_scope.dart';
import '../../domain/app_failure.dart';
import '../../domain/request_cancellation.dart';
import '../../domain/user.dart';
import '../../domain/comment_target.dart';
import '../../domain/content_filter.dart';
import '../../features/settings/application/settings_controller.dart';
import 'app_network_image.dart';
import 'app_notice.dart';
import 'app_transitions.dart';
import 'emoticon_picker_dialog.dart';
import 'scroll_collapsing_header.dart';
import 'measured_list_view.dart';
import 'bili_icons.dart';
import 'comment_rich_content.dart';
import 'comment_text_styles.dart';
import 'comment_actions.dart';
import 'comment_more_menu.dart';
import 'comment_mention_dialog.dart';
import '../../features/comments/domain/comment_composer.dart';
import '../../features/comments/application/comments_controller.dart';
import '../../features/comments/domain/comments_repository.dart';

/// Reading positions for one comment target and account. Keep the main list
/// and only the current reply thread when the panel leaves the widget tree.
final class CommentsPanelStorage {
  late var _main = PageStorageBucket();
  var _replies = PageStorageBucket();
  double _topOffset = 0;
  ({String root, String? focus, CommentSort? sort})? _thread;

  void _reset() {
    _topOffset = 0;
    _thread = null;
    _main = PageStorageBucket();
    _replies = PageStorageBucket();
  }
}

class CommentsPanel extends ConsumerStatefulWidget {
  const CommentsPanel({
    super.key,
    required this.target,
    this.storage,
    this.replyCount,
    this.onSeek,
    this.onLogin,
    this.onOpenUser,
    this.playbackPosition,
    this.composerOnly = false,
    this.scrollToTopRequest = 0,
    this.onSent,
  });
  final CommentTarget target;
  final CommentsPanelStorage? storage;
  final int? replyCount;
  final ValueChanged<Duration>? onSeek;
  final VoidCallback? onLogin;
  final ValueChanged<UserId>? onOpenUser;
  final Duration? Function()? playbackPosition;
  final bool composerOnly;
  final int scrollToTopRequest;
  final VoidCallback? onSent;
  @override
  ConsumerState<CommentsPanel> createState() => _CommentsPanelState();
}

class _CommentsPanelState extends ConsumerState<CommentsPanel> {
  NotifierProvider<CommentsController, CommentsState> get _provider =>
      commentsProviderFor(widget.target);
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _composerFocus = FocusNode(skipTraversal: true);
  FocusNode? _replyOrigin;
  final _emotePickerOpen = ValueNotifier(false);
  final _draftVersion = ValueNotifier(0);
  final _images = <CommentLocalImage>[];
  final _mentions = <String, UserId>{};
  bool _syncToDynamic = false, _pickingImages = false;
  int _draftGeneration = 0;
  final _topScroll = HeaderScrollController();
  final _topHeights = MeasuredRowHeights();
  late final _replyScroll = HeaderScrollController(
    keepScrollOffset: widget.storage != null,
    coordinateWithHeader: true,
  );
  late final _storage = widget.storage ?? CommentsPanelStorage();
  String? get _shownRoot => _storage._thread?.root;
  String? _returningRoot;
  bool _loadMoreScheduled = false;
  RequestCancellation? _linkCancellation;
  ContentLink? _consumedLink;
  @override
  void initState() {
    super.initState();
    _topScroll.addListener(() => _storage._topOffset = _topScroll.offset);
    // The main list is unmounted while a reply thread is open.
    PaintingBinding.instance.systemFonts.addListener(_topHeights.clear);
  }

  @override
  void didUpdateWidget(covariant CommentsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scrollToTopRequest != oldWidget.scrollToTopRequest) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final scroll = _shownRoot == null ? _topScroll : _replyScroll;
        if (scroll.hasClients && scroll.offset != 0) scroll.jumpTo(0);
      });
    }
    if (oldWidget.target != widget.target) {
      _topHeights.clear();
      _linkCancellation?.cancel();
      _resetDraft();
      _storage._reset();
      final target = widget.target;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.target == target && _topScroll.hasClients) {
          _topScroll.jumpTo(0);
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!WorkspaceActivity.isActive(context)) _linkCancellation?.cancel();
    final link = ContentLinkScope.of(context);
    final location = link.comment;
    if (!widget.composerOnly && location != null && link != _consumedLink) {
      _consumedLink = link;
      final target = widget.target;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.target == target && _consumedLink == link) {
          unawaited(ref.read(_provider.notifier).locate(location));
        }
      });
    }
  }

  @override
  void dispose() {
    _linkCancellation?.cancel();
    _text.dispose();
    _focus.dispose();
    _composerFocus.dispose();
    _emotePickerOpen.dispose();
    _draftVersion.dispose();
    PaintingBinding.instance.systemFonts.removeListener(_topHeights.clear);
    _topScroll.dispose();
    _replyScroll.dispose();
    super.dispose();
  }

  void _login() {
    final action = widget.onLogin;
    if (action != null) {
      action();
    } else {
      showAppNotice(context, '请先登录后操作');
    }
  }

  Future<void> _openLink(Uri uri) async {
    _linkCancellation?.cancel();
    final cancellation = RequestCancellation();
    _linkCancellation = cancellation;
    final target = widget.target;
    final controller = ref.read(_provider.notifier);
    final state = ref.read(_provider);
    try {
      await context.openBilibiliLink(
        uri,
        cancellation: cancellation,
        dismissPopup: true,
        isCurrent: () =>
            widget.target == target &&
            controller.isCurrentAccount(state.accountScope, state.sessionEpoch),
        failureMessage: '无法打开浏览器，请稍后重试',
      );
    } finally {
      if (identical(_linkCancellation, cancellation)) _linkCancellation = null;
    }
  }

  void _handleOpenLink(Uri uri) => unawaited(_openLink(uri));

  void _resetDraft() {
    _replyOrigin = null;
    ++_draftGeneration;
    _text.clear();
    _images.clear();
    _mentions.clear();
    _syncToDynamic = false;
    _pickingImages = false;
    _emotePickerOpen.value = false;
    _draftVersion.value++;
  }

  Future<void> _pickImages() async {
    if (_pickingImages) return;
    final generation = _draftGeneration;
    final target = widget.target;
    final provider = _provider;
    final controller = ref.read(provider.notifier);
    final state = ref.read(provider);
    _pickingImages = true;
    _emotePickerOpen.value = true;
    _draftVersion.value++;
    try {
      final images = await ref.read(commentImagePickerProvider)(
        CommentLocalImage.maxCount - _images.length,
        viewId: View.of(context).viewId,
      );
      if (!mounted ||
          generation != _draftGeneration ||
          widget.target != target ||
          !controller.isCurrentAccount(
            state.accountScope,
            state.sessionEpoch,
          )) {
        return;
      }
      _images.addAll(images.take(CommentLocalImage.maxCount - _images.length));
      _draftVersion.value++;
    } catch (error) {
      if (mounted &&
          generation == _draftGeneration &&
          controller.isCurrentAccount(state.accountScope, state.sessionEpoch)) {
        showAppNotice(
          context,
          error is AppFailure ? error.message : '无法读取图片，请重新选择 JPG、PNG 或 GIF 图片',
        );
      }
    } finally {
      if (mounted && generation == _draftGeneration) {
        _pickingImages = false;
        _emotePickerOpen.value = false;
        _draftVersion.value++;
        _focus.requestFocus();
      }
    }
  }

  Future<void> _mention() async {
    final generation = _draftGeneration;
    final target = widget.target;
    final controller = ref.read(_provider.notifier);
    final state = ref.read(_provider);
    _emotePickerOpen.value = true;
    CommentMention? user;
    try {
      user = await showAppDialog<CommentMention>(
        context: context,
        builder: (_) => CommentMentionDialog(search: controller.searchMentions),
      );
    } finally {
      if (mounted) _emotePickerOpen.value = false;
    }
    if (!mounted ||
        generation != _draftGeneration ||
        target != widget.target ||
        !controller.isCurrentAccount(state.accountScope, state.sessionEpoch)) {
      return;
    }
    if (user != null) {
      _mentions[user.name] = user.id;
      _text.value = insertCommentEmote(_text.value, '@${user.name} ');
    }
    _focus.requestFocus();
  }

  void _insertPosition() {
    final position = widget.playbackPosition?.call();
    if (position == null) {
      showAppNotice(context, '播放器尚未就绪');
      return;
    }
    final seconds = position.inSeconds;
    final time = seconds >= 3600
        ? '${seconds ~/ 3600}:${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}'
        : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    _text.value = insertCommentEmote(_text.value, '$time ');
    _focus.requestFocus();
  }

  void _focusReply() {
    if (TelevisionScope.active(context)) {
      _replyOrigin = FocusManager.instance.primaryFocus;
    }
    _focus.requestFocus();
  }

  void _restoreReplyOrigin() {
    final origin = _replyOrigin;
    _replyOrigin = null;
    if (origin != null &&
        origin.context?.mounted == true &&
        origin.canRequestFocus) {
      origin.requestFocus();
    }
  }

  void _cancelReply() {
    ref.read(_provider.notifier).cancelTarget();
    _restoreReplyOrigin();
  }

  Future<void> _send() async {
    final state = ref.read(_provider);
    if (!state.access.canPost) return;
    if (widget.composerOnly && state.replyTarget == null) return;
    if (!state.signedIn) {
      _login();
      return;
    }
    final text = _text.text, target = widget.target;
    final root = state.openRoot?.id;
    final version = _draftVersion.value;
    final generation = _draftGeneration;
    if (TelevisionScope.active(context)) {
      final recipient = state.replyTarget?.author;
      final summary = [
        if (recipient != null) '回复 @$recipient',
        if (state.postingNotice case final notice?)
          notice
        else if (recipient == null)
          '将公开发布这条评论。',
        if (_images.isNotEmpty) '将上传 ${_images.length} 张图片。',
        if (_syncToDynamic) '同时分享到动态。',
      ];
      if (!await confirmTelevisionSend(
            context,
            title: recipient == null ? '发送评论？' : '发送回复？',
            summary: summary.join('\n'),
          ) ||
          !mounted ||
          target != widget.target ||
          generation != _draftGeneration ||
          version != _draftVersion.value ||
          text != _text.text) {
        return;
      }
      final current = ref.read(_provider);
      if (current.busy ||
          current.openRoot?.id != root ||
          current.replyTarget?.id != state.replyTarget?.id ||
          !ref
              .read(_provider.notifier)
              .isCurrentAccount(state.accountScope, state.sessionEpoch)) {
        return;
      }
    }
    final ok = await ref
        .read(_provider.notifier)
        .send(
          text,
          images: List.of(_images),
          mentions: Map.of(_mentions),
          syncToDynamic: _syncToDynamic,
        );
    if (ok &&
        mounted &&
        target == widget.target &&
        generation == _draftGeneration &&
        version == _draftVersion.value &&
        text == _text.text) {
      final current = ref.read(_provider);
      if (current.openRoot?.id == root && current.replyTarget == null) {
        _restoreReplyOrigin();
        _resetDraft();
      }
      widget.onSent?.call();
    }
  }

  Future<void> _emotes() async {
    final target = widget.target;
    final provider = _provider;
    final controller = ref.read(provider.notifier);
    final snapshot = ref.read(provider);
    final scope = snapshot.accountScope, epoch = snapshot.sessionEpoch;
    final container = ProviderScope.containerOf(context);
    unawaited(controller.loadEmotes());
    _emotePickerOpen.value = true;
    CommentEmote? emote;
    try {
      emote = await showAppDialog<CommentEmote>(
        context: context,
        builder: (_) => UncontrolledProviderScope(
          container: container,
          child: _CommentEmoteDialog(target: target),
        ),
      );
    } finally {
      if (mounted) _emotePickerOpen.value = false;
    }
    if (!mounted ||
        widget.target != target ||
        !controller.isCurrentAccount(scope, epoch) ||
        !ref.read(provider).signedIn) {
      return;
    }
    if (emote != null) {
      _text.value = insertCommentEmote(_text.value, emote.text);
    }
    _focus.requestFocus();
  }

  List<CommentEntry>? _indexedComments;
  Map<String, int> _commentIndices = const {};

  bool _closeDetail() {
    if (ref.read(_provider).openRoot == null) return false;
    ref.read(_provider.notifier).closeReplies();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.target.oid.isEmpty) {
      return const Center(child: Text('暂无评论信息'));
    }
    final rootId = ref.watch(_provider.select((state) => state.openRoot?.id));
    ref.listen(
      _provider.select((value) => (value.accountScope, value.sessionEpoch)),
      (_, _) {
        _topHeights.clear();
        _linkCancellation?.cancel();
        _resetDraft();
        _storage._reset();
      },
    );
    if (widget.composerOnly) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Consumer(
            builder: (context, ref, _) {
              final message = ref.watch(
                _provider.select((state) => state.message),
              );
              return message == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(message),
                    );
            },
          ),
          Flexible(child: _composer()),
        ],
      );
    }
    // A message jump or a change of rules can target a hidden thread.
    if (rootId != null) {
      final filter = ref.watch(savedCommentFilterProvider);
      if (filter.enabled &&
          ref.watch(
            _provider.select((s) => s.openRoot?.blockedBy(filter) == true),
          )) {
        return PageBackHandler(
          enabled: true,
          onBack: _closeDetail,
          child: Center(
            child: TextButton(
              onPressed: _closeDetail,
              child: const Text('该评论已被过滤，返回评论区'),
            ),
          ),
        );
      }
    }
    final focusId = ref.watch(
      _provider.select((state) => state.focusedCommentId),
    );
    final replySort = ref.watch(_provider.select((state) => state.replySort));
    final thread = rootId == null
        ? null
        : (root: rootId, focus: focusId, sort: replySort);
    if (_storage._thread != thread) {
      _returningRoot = rootId == null ? _shownRoot : null;
      _storage._thread = thread;
      _storage._replies = PageStorageBucket();
      final offset = rootId == null ? _storage._topOffset : 0.0;
      final scroll = rootId == null ? _topScroll : _replyScroll;
      final target = widget.target;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Only flash a row laid out on return, never when recycled later.
        if (mounted && _shownRoot == rootId) _returningRoot = null;
        if (mounted &&
            widget.target == target &&
            _shownRoot == rootId &&
            scroll.hasClients) {
          final targetOffset = offset.clamp(
            0.0,
            scroll.position.maxScrollExtent,
          );
          // A nested jump also moves the player. A newly opened reply list is
          // already at zero, so leave the current player height alone.
          if (scroll.offset != targetOffset) scroll.jumpTo(targetOffset);
        }
      });
    }
    final replying =
        TelevisionScope.active(context) &&
        ref.watch(_provider.select((state) => state.replyTarget != null));
    return PageBackHandler(
      enabled: rootId != null || replying,
      onBack: () {
        if (!replying) return _closeDetail();
        if (!ref.read(_provider).busy) _cancelReply();
        return true;
      },
      child: CustomMultiChildLayout(
        delegate: _CommentsLayoutDelegate(),
        children: [
          LayoutId(
            id: _CommentsSlot.header,
            child: ClipRect(
              child: OverflowBox(
                minHeight: 0,
                maxHeight: double.infinity,
                fit: OverflowBoxFit.deferToChild,
                alignment: Alignment.topCenter,
                child: ContentTransition(
                  identity: rootId,
                  motion: ContentMotion.label,
                  child: _header(),
                ),
              ),
            ),
          ),
          LayoutId(
            id: _CommentsSlot.list,
            child: ContentTransition(
              identity: rootId,
              motion: rootId == null
                  ? ContentMotion.back
                  : ContentMotion.forward,
              child: _list(),
            ),
          ),
          LayoutId(
            id: _CommentsSlot.composer,
            child: SafeArea(top: false, child: _composer()),
          ),
        ],
      ),
    );
  }

  Widget _header() => Consumer(
    builder: (context, ref, _) {
      ref.watch(
        _provider.select(
          (state) => (
            state.activeSort,
            state.totalCount,
            state.access,
            state.busy,
            state.message,
            state.openRoot?.id,
          ),
        ),
      );
      final state = ref.read(_provider);
      final controller = ref.read(_provider.notifier);
      final theme = Theme.of(context);
      final styles = CommentTextStyles(theme);
      final root = state.openRoot;
      Future<void> selectSort(CommentSort sort) {
        if (root == null) return controller.load(sort: sort);
        if (sort == CommentSort.hot) return controller.sortReplies(sort);
        return controller.toggleReplyTimeSort();
      }

      Widget sortButton(CommentSort sort, String label) => Semantics(
        selected: state.activeSort == sort,
        child: TextButton(
          onPressed: state.busy ? null : () => selectSort(sort),
          child: Text(
            label,
            style: styles.sort.copyWith(
              color: state.activeSort == sort
                  ? styles.sort.color
                  : styles.metadata.color,
            ),
          ),
        ),
      );
      final sortButtons = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: sortButton(CommentSort.hot, '最热')),
          Text('|', style: theme.textTheme.bodySmall),
          Flexible(
            child: root == null || state.replySort == CommentSort.latest
                ? sortButton(CommentSort.latest, '最新')
                : sortButton(CommentSort.earliest, '最早'),
          ),
        ],
      );

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (root == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 8, 2),
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  if (state.access.closed)
                    const SizedBox.shrink()
                  else if (state.access.selected)
                    Text('精选评论', style: styles.sectionTitle)
                  else
                    sortButtons,
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (state.totalCount != null)
                        Flexible(
                          child: Text(
                            '${state.totalCount} 条',
                            style: styles.metadata,
                          ),
                        ),
                      IconButton(
                        tooltip: '刷新评论',
                        onPressed: state.busy
                            ? null
                            : () => controller.load(refresh: true),
                        icon: const Icon(Icons.refresh, size: 18),
                      ),
                    ],
                  ),
                ],
              ),
            )
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: OverflowBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    overflowAlignment: OverflowBarAlignment.end,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: '返回评论',
                            onPressed: _closeDetail,
                            icon: const Icon(Icons.arrow_back),
                          ),
                          Flexible(
                            child: Text('评论详情', style: styles.detailTitle),
                          ),
                        ],
                      ),
                      sortButtons,
                    ],
                  ),
                ),
                const Divider(height: 1),
              ],
            ),
          if (state.message != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(state.message!, style: theme.textTheme.bodySmall),
            ),
        ],
      );
    },
  );

  Widget _composer() => Focus(
    focusNode: _composerFocus,
    child: TextFieldTapRegion(
      child: ListenableBuilder(
        listenable: Listenable.merge([
          _composerFocus,
          _emotePickerOpen,
          _draftVersion,
          _text,
        ]),
        builder: (context, _) => _composerContent(
          expanded:
              widget.composerOnly ||
              TelevisionScope.active(context) ||
              _composerFocus.hasFocus ||
              _emotePickerOpen.value,
          duration: shouldReduceMotion(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
        ),
      ),
    ),
  );

  Widget _composerContent({
    required bool expanded,
    required Duration duration,
  }) => Consumer(
    builder: (context, ref, _) {
      ref.watch(
        _provider.select(
          (state) => (
            state.busy,
            state.loading,
            state.replyLoading,
            state.signedIn,
            state.access,
            state.uncertain.contains('send'),
            state.replyTarget,
            state.openRoot?.id,
          ),
        ),
      );
      final state = ref.read(_provider);
      final controller = ref.read(_provider.notifier);
      final theme = Theme.of(context);
      final root = state.openRoot;
      final target = widget.target;
      final styles = CommentTextStyles(theme);
      if (state.access.closed && !widget.composerOnly) {
        return const SizedBox.shrink();
      }
      final notice = state.postingNotice;
      if (!state.access.canPost) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Text(
            notice ?? '暂时无法发表评论',
            textAlign: TextAlign.center,
            style: styles.empty,
          ),
        );
      }
      final iconStyle = IconButton.styleFrom(
        minimumSize: const Size.square(32),
        padding: const EdgeInsets.all(6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state.uncertain.contains('send'))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextButton(
                  onPressed: controller.acknowledgeSend,
                  child: const Text('我已核对结果，允许再次发送'),
                ),
              ),
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: theme.dividerColor.withValues(alpha: .3),
                  ),
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (notice != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        notice,
                        style: styles.footer,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  if (state.replyTarget != null)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '回复 @${state.replyTarget!.author}',
                            style: styles.metadata,
                          ),
                        ),
                        if (!widget.composerOnly)
                          IconButton(
                            tooltip: '取消回复',
                            style: iconStyle,
                            onPressed: state.busy ? null : _cancelReply,
                            icon: const Icon(Icons.close, size: 16),
                          ),
                      ],
                    ),
                  AnimatedSize(
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: TelevisionScope.active(context)
                        ? state.signedIn
                              ? TelevisionTextField(
                                  controller: _text,
                                  focusNode: _focus,
                                  autofocus: widget.composerOnly,
                                  label:
                                      root == null && state.replyTarget == null
                                      ? '发一条友善的评论'
                                      : '发一条友善的回复',
                                  maxLength: 1000,
                                  multiline: true,
                                  enabled: !state.busy && !_pickingImages,
                                  stillCurrent: () {
                                    if (!mounted || widget.target != target) {
                                      return false;
                                    }
                                    final current = ref.read(_provider);
                                    return current.openRoot?.id == root?.id &&
                                        current.replyTarget?.id ==
                                            state.replyTarget?.id &&
                                        controller.isCurrentAccount(
                                          state.accountScope,
                                          state.sessionEpoch,
                                        );
                                  },
                                )
                              : OutlinedButton(
                                  focusNode: _focus,
                                  onPressed: _login,
                                  child: const Text('登录后参与评论'),
                                )
                        : TextField(
                            controller: _text,
                            focusNode: _focus,
                            // Keep native Enter behavior stable while collapsed.
                            keyboardType: TextInputType.multiline,
                            textInputAction: TextInputAction.newline,
                            style: styles.input,
                            readOnly: !state.signedIn,
                            onTap: state.signedIn ? null : _login,
                            onTapOutside: (_) => _composerFocus.unfocus(),
                            minLines: 1,
                            maxLines: expanded ? 4 : 1,
                            maxLength: 1000,
                            decoration: InputDecoration(
                              hintStyle: state.signedIn
                                  ? styles.inputHint
                                  : styles.disabledInput,
                              hintText: state.signedIn
                                  ? root == null
                                        ? '发一条友善的评论'
                                        : '发一条友善的回复'
                                  : '登录后参与评论',
                              counterText: '',
                              isDense: true,
                              filled: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                  ),
                  if (_images.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 76,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _images.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) => SizedBox.square(
                          dimension: 76,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.memory(
                                  _images[index].bytes,
                                  fit: BoxFit.cover,
                                  cacheWidth: 160,
                                  errorBuilder: (_, _, _) =>
                                      const Icon(Icons.broken_image_outlined),
                                ),
                              ),
                              Positioned(
                                top: 0,
                                right: 0,
                                child: IconButton.filledTonal(
                                  tooltip: '移除图片 ${index + 1}',
                                  style: iconStyle,
                                  onPressed: state.busy
                                      ? null
                                      : () {
                                          _images.removeAt(index);
                                          _draftVersion.value++;
                                        },
                                  icon: const Icon(Icons.close, size: 16),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (state.openRoot != null || state.replyTarget != null)
                      Text(
                        '图片仅支持主评论，请取消回复后发布',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                  ],
                  ExcludeFocus(
                    excluding: !expanded,
                    child: IgnorePointer(
                      ignoring: !expanded,
                      child: AnimatedSwitcher(
                        duration: duration,
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) => SizeTransition(
                          sizeFactor: animation,
                          alignment: Alignment.topCenter,
                          child: FadeTransition(
                            opacity: animation,
                            child: child,
                          ),
                        ),
                        child: expanded
                            ? _composerToolbar(state, iconStyle)
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _composerToolbar(CommentsState state, ButtonStyle iconStyle) {
    final theme = Theme.of(context);
    final styles = CommentTextStyles(theme);
    final toolStyle = iconStyle.copyWith(
      minimumSize: const WidgetStatePropertyAll(Size.square(40)),
    );
    final canEdit = state.signedIn && !state.busy && !_pickingImages;
    final replying = state.openRoot != null || state.replyTarget != null;
    final length = _text.text.runes.length;
    final canSend =
        canEdit &&
        (!widget.composerOnly || state.replyTarget != null) &&
        !state.loading &&
        !state.replyLoading &&
        !state.uncertain.contains('send') &&
        length <= 1000 &&
        (_text.text.trim().isNotEmpty || _images.isNotEmpty) &&
        !(replying && _images.isNotEmpty);
    final tools = Wrap(
      spacing: 2,
      children: [
        IconButton(
          tooltip: '选择表情',
          style: toolStyle,
          iconSize: 18,
          onPressed: canEdit ? _emotes : null,
          icon: const Icon(BiliIcons.emoji),
        ),
        if (!replying)
          IconButton(
            tooltip: '添加图片（最多9张，每张10MB）',
            style: toolStyle,
            iconSize: 18,
            onPressed: canEdit && _images.length < CommentLocalImage.maxCount
                ? _pickImages
                : null,
            icon: const Icon(Icons.add_photo_alternate_outlined),
          ),
        IconButton(
          tooltip: '@用户',
          style: toolStyle,
          iconSize: 18,
          onPressed: canEdit ? _mention : null,
          icon: const Icon(Icons.alternate_email),
        ),
        if (widget.playbackPosition != null)
          IconButton(
            tooltip: '插入当前播放时间',
            style: toolStyle,
            iconSize: 18,
            onPressed: canEdit ? _insertPosition : null,
            icon: const Icon(Icons.schedule_outlined),
          ),
        IconButton(
          tooltip: '同步到动态',
          style: toolStyle,
          iconSize: 18,
          isSelected: _syncToDynamic,
          onPressed: canEdit
              ? () {
                  _syncToDynamic = !_syncToDynamic;
                  _draftVersion.value++;
                }
              : null,
          icon: const Icon(Icons.repeat),
          selectedIcon: Icon(Icons.repeat, color: theme.colorScheme.primary),
        ),
      ],
    );
    final submit = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            '$length/1000',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: styles.counter.copyWith(
              color: length > 1000
                  ? theme.colorScheme.error
                  : styles.counter.color,
            ),
          ),
        ),
        const SizedBox(width: 10),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(56, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            textStyle: styles.submit,
            foregroundColor: Colors.white,
            disabledForegroundColor: styles.metadata.color,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: canSend ? _send : null,
          child: state.busy
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('发布'),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_syncToDynamic)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '发布时同步到动态',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          // Measure the current tools and scaled text before deciding to wrap.
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            spacing: 8,
            overflowAlignment: OverflowBarAlignment.end,
            overflowSpacing: 4,
            children: [tools, submit],
          ),
        ],
      ),
    );
  }

  void _more(BuildContext anchor, CommentEntry comment) {
    final target = widget.target;
    unawaited(
      showCommentMoreMenu(
        context: context,
        anchor: anchor,
        ref: ref,
        provider: _provider,
        id: comment.id,
        isCurrent: () =>
            mounted &&
            widget.target == target &&
            WorkspaceActivity.isActive(context),
      ),
    );
  }

  Widget _entry(
    CommentEntry comment, {
    required bool preview,
    bool root = false,
    bool layoutOnly = false,
    ContentFilter filter = const ContentFilter.disabled(),
  }) {
    final tile = _CommentTile(
      provider: _provider,
      comment: comment,
      filter: filter,
      preview: preview,
      layoutOnly: layoutOnly,
      onOpenUser: widget.onOpenUser,
      onOpenLink: _handleOpenLink,
      onSeek: widget.onSeek,
      onLogin: _login,
      onReplyFocus: _focusReply,
      onMore: _more,
    );
    final returning = preview && !layoutOnly && _returningRoot == comment.id;
    return DecoratedBox(
      key: ValueKey((root ? 'comment-root' : 'comment', comment.id)),
      decoration: BoxDecoration(
        color:
            ref.watch(_provider.select((state) => state.focusedCommentId)) ==
                comment.id
            ? Theme.of(context).colorScheme.primaryContainer
                  .withValues(alpha: 0.4)
            : null,
        borderRadius: BorderRadius.circular(8),
      ),
      child: returning && AppTransitionScope.enabledOf(context)
          ? TweenAnimationBuilder<double>(
              duration: const Duration(milliseconds: 270),
              tween: Tween(begin: .35, end: 0),
              child: tile,
              builder: (context, alpha, child) => ColoredBox(
                color: Theme.of(context).colorScheme.primaryContainer
                    .withValues(alpha: alpha),
                child: child,
              ),
            )
          : tile,
    );
  }

  static const _loadMoreExtent = 240.0;

  void _scheduleLoadMore(BuildContext context, {ScrollMetrics? metrics}) {
    if (_loadMoreScheduled ||
        (metrics != null && metrics.extentAfter > _loadMoreExtent) ||
        widget.composerOnly ||
        widget.target.oid.isEmpty ||
        !WorkspaceActivity.isActive(context)) {
      return;
    }
    final current = ref.read(_provider);
    final inReplies = current.openRoot != null;
    if (current.busy ||
        (inReplies ? current.replyLoading : current.loading) ||
        (inReplies ? current.replyLoadFailed : current.loadFailed) ||
        !(inReplies ? current.replyHasMore : current.hasMore) ||
        (inReplies ? current.replyPage : current.page) == 0) {
      return;
    }
    _loadMoreScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadMoreScheduled = false;
      if (!mounted ||
          !context.mounted ||
          widget.composerOnly ||
          widget.target.oid.isEmpty ||
          !WorkspaceActivity.isActive(context)) {
        return;
      }
      // Read the current branch after layout: a target/account/detail switch
      // may have replaced the list since the notification was dispatched.
      final state = ref.read(_provider);
      final replies = state.openRoot != null;
      if (state.busy ||
          (replies ? state.replyLoading : state.loading) ||
          (replies ? state.replyLoadFailed : state.loadFailed) ||
          !(replies ? state.replyHasMore : state.hasMore) ||
          (replies ? state.replyPage : state.page) == 0) {
        return;
      }
      final scroll = replies ? _replyScroll : _topScroll;
      if (!scroll.hasClients ||
          !scroll.position.hasContentDimensions ||
          scroll.position.extentAfter > _loadMoreExtent) {
        return;
      }
      final controller = ref.read(_provider.notifier);
      if (controller.autoPagingPaused) return;
      unawaited(replies ? controller.loadReplies() : controller.load());
    }, debugLabel: 'CommentsPanel.loadMore');
    // Metrics can arrive after layout. Request one check, without polling.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Widget _list() => Consumer(
    builder: (context, ref, _) {
      ref.watch(
        _provider.select(
          (state) => (
            state.openRoot == null ? state.items : state.replyItems,
            state.openRoot,
            state.activeSort,
            state.openRoot == null ? state.loading : state.replyLoading,
            state.openRoot == null ? state.hasMore : state.replyHasMore,
            state.openRoot == null ? state.loadFailed : state.replyLoadFailed,
            state.access,
            state.openRoot == null ? state.totalCount : null,
            state.focusedCommentId,
          ),
        ),
      );
      final state = ref.read(_provider);
      final root = state.openRoot;
      ref.listen(_provider.select((state) => state.busy), (previous, busy) {
        if (previous == true && !busy) _scheduleLoadMore(context);
      });
      final active = WorkspaceActivity.isActive(context);
      _topScroll.configure(context, active: active && root == null);
      _replyScroll.configure(context, active: active && root != null);
      _scheduleLoadMore(context);
      final filter = ref.watch(savedCommentFilterProvider);
      final rows = root == null ? state.items : state.replyItems;
      final visible = filter.enabled
          ? rows
                .where((entry) => !entry.blockedBy(filter))
                .toList(growable: false)
          : rows;
      final focused = root == null || root.id == state.focusedCommentId
          ? null
          : visible
                .where((entry) => entry.id == state.focusedCommentId)
                .firstOrNull;
      final comments = focused == null
          ? visible
          : visible.where((entry) => entry.id != focused.id).toList();
      final loading = root == null ? state.loading : state.replyLoading;
      final more = root == null ? state.hasMore : state.replyHasMore;
      // Put the addressed reply first, so even a long root cannot hide it.
      final prefix = root == null
          ? 0
          : focused == null
          ? 2
          : 4;
      if (!identical(_indexedComments, comments)) {
        _indexedComments = comments;
        _commentIndices = {
          for (var index = 0; index < comments.length; index++)
            comments[index].id: index,
        };
      }
      String emptyMessage() {
        if (root == null ? state.loadFailed : state.replyLoadFailed) {
          return '暂时无法加载评论';
        }
        if (state.access.closed) return CommentAccess.closedNotice;
        if (rows.isNotEmpty && visible.isEmpty) return '已过滤当前列表中的全部评论';
        if (root == null && state.access.selected) return '暂无精选评论';
        if (state.access.notice(replying: root != null) != null) {
          return root == null ? '暂无评论' : '暂无回复';
        }
        if ((root?.replyCount ?? state.totalCount ?? 0) > 0 ||
            (root == null && (widget.replyCount ?? 0) > 0)) {
          return '当前会话未返回可展示的评论';
        }
        return '还没有评论，来聊聊吧';
      }

      Widget footer(BuildContext context) {
        if (loading) {
          return const Padding(
            padding: EdgeInsets.all(20),
            child: Center(
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        if (comments.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(
              children: [
                Text(
                  emptyMessage(),
                  style: CommentTextStyles(Theme.of(context)).empty,
                  textAlign: TextAlign.center,
                ),
                if (more) _loadMore(root),
              ],
            ),
          );
        }
        if (more) return _loadMore(root);
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              comments.length >= 500 ? '已显示 500 条评论' : '没有更多了',
              style: CommentTextStyles(Theme.of(context)).footer,
            ),
          ),
        );
      }

      Widget row(BuildContext context, int index, {bool layoutOnly = false}) {
        if (root != null && index < prefix) {
          if (focused != null && index < 2) {
            return index == 0
                ? _entry(focused, preview: false, layoutOnly: layoutOnly)
                : Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      '原评论',
                      style: CommentTextStyles(Theme.of(context)).sectionTitle,
                    ),
                  );
          }
          return index == (focused == null ? 0 : 2)
              ? _entry(root, preview: false, root: true, layoutOnly: layoutOnly)
              : Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '全部回复 ${root.replyCount}',
                    style: CommentTextStyles(Theme.of(context)).sectionTitle,
                  ),
                );
        }
        final commentIndex = index - prefix;
        if (commentIndex < comments.length) {
          return _entry(
            comments[commentIndex],
            preview: root == null,
            filter: filter,
            layoutOnly: layoutOnly,
          );
        }
        return footer(context);
      }

      final list = MeasuredListView(
        key: ValueKey((widget.target, root?.id, state.activeSort)),
        heights: root == null ? _topHeights : null,
        controller: root == null ? _topScroll : _replyScroll,
        storageKey: PageStorageKey(
          'comments:${widget.target.type.name}:${widget.target.oid}:${root?.id ?? state.sort.name}',
        ),
        // The first comment already has 12px above its author header.
        padding: EdgeInsets.fromLTRB(
          16,
          root == null && comments.isNotEmpty ? 0 : 8,
          16,
          12,
        ),
        identities: [
          if (root != null) ...[
            if (focused != null) ...[(focused, false), ('original',)],
            (root, false),
            ('replies', root.replyCount),
          ],
          for (final comment in comments)
            (
              comment,
              root == null,
              root == null && comment.replies.isNotEmpty ? filter : null,
            ),
          (
            'footer',
            loading,
            more,
            comments.isEmpty ? emptyMessage() : null,
            comments.length,
          ),
        ],
        findChildIndexCallback: (key) {
          if (key is! ValueKey<(String, String)>) return null;
          if (key.value.$1 == 'comment-root') {
            return root?.id == key.value.$2 ? (focused == null ? 0 : 2) : null;
          }
          if (focused?.id == key.value.$2) return 0;
          final index = _commentIndices[key.value.$2];
          return index == null ? null : prefix + index;
        },
        itemBuilder: (context, index) => row(context, index),
        layoutBuilder: (context, index) => UncontrolledProviderScope(
          container: ProviderScope.containerOf(context, listen: false),
          child: Material(
            type: MaterialType.transparency,
            child: row(context, index, layoutOnly: true),
          ),
        ),
      );
      // Ordinary panels use the route's storage for the main list. Replies
      // always have a separate bucket, discarded when leaving that thread.
      final bucket = root == null ? widget.storage?._main : _storage._replies;
      return NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth == 0 &&
              notification.metrics.axis == Axis.vertical) {
            _scheduleLoadMore(context, metrics: notification.metrics);
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.depth == 0 &&
                notification.metrics.axis == Axis.vertical &&
                switch (notification) {
                  ScrollUpdateNotification(:final scrollDelta) =>
                    (scrollDelta ?? 0) > 0,
                  OverscrollNotification(:final overscroll) => overscroll > 0,
                  _ => false,
                }) {
              _scheduleLoadMore(context, metrics: notification.metrics);
            }
            return false;
          },
          child: bucket == null
              ? list
              : PageStorage(bucket: bucket, child: list),
        ),
      );
    },
  );

  Widget _loadMore(CommentEntry? root) => Consumer(
    builder: (context, ref, _) {
      final busy = ref.watch(_provider.select((state) => state.busy));
      final state = ref.read(_provider);
      final controller = ref.read(_provider.notifier);
      return Center(
        child: TextButton(
          onPressed: busy
              ? null
              : () =>
                    root == null ? controller.load() : controller.loadReplies(),
          child: Text(
            (root == null ? state.loadFailed : state.replyLoadFailed)
                ? '重试加载'
                : '加载更多',
            style: CommentTextStyles(Theme.of(context)).footer,
          ),
        ),
      );
    },
  );
}

final class _CommentEmoteDialog extends ConsumerWidget {
  const _CommentEmoteDialog({required this.target});
  final CommentTarget target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = target.type == CommentTargetType.video
        ? videoCommentsControllerProvider(target.oid)
        : commentsControllerProvider(target);
    final state = ref.watch(provider);
    return EmoticonPickerDialog(
      title: '评论表情包',
      loading: state.emotesLoading,
      message: state.emotesMessage,
      emptyMessage: '暂无可用表情',
      onRetry: ref.read(provider.notifier).loadEmotes,
      packageNames: [for (final package in state.emotePackages) package.name],
      packageBuilder: (context, packageIndex) {
        final package = state.emotePackages[packageIndex];
        return GridView.builder(
          key: PageStorageKey('comment-emoticon-package-$packageIndex'),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 72,
            mainAxisExtent: 56,
          ),
          itemCount: package.items.length,
          itemBuilder: (context, index) {
            final emote = package.items[index];
            return Tooltip(
              message: emote.text,
              child: TextButton(
                onPressed: !state.signedIn || state.busy
                    ? null
                    : () => Navigator.pop(context, emote),
                child: emote.imageUrl == null
                    ? Text(
                        emote.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    : AppNetworkImage(
                        url: emote.imageUrl.toString(),
                        width: 32,
                        height: 32,
                        fit: BoxFit.contain,
                        cacheWidth: 96,
                        cacheHeight: 96,
                        errorBuilder: (_, _, _) => Text(
                          emote.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
              ),
            );
          },
        );
      },
    );
  }
}

class _CommentTile extends ConsumerStatefulWidget {
  const _CommentTile({
    required this.provider,
    required this.comment,
    required this.filter,
    required this.onLogin,
    required this.onReplyFocus,
    required this.onMore,
    this.preview = true,
    this.layoutOnly = false,
    this.onOpenUser,
    required this.onOpenLink,
    this.onSeek,
  });
  final NotifierProvider<CommentsController, CommentsState> provider;
  final CommentEntry comment;
  final ContentFilter filter;
  final ValueChanged<UserId>? onOpenUser;
  final ValueChanged<Uri> onOpenLink;
  final ValueChanged<Duration>? onSeek;
  final bool preview;
  final bool layoutOnly;
  final VoidCallback onLogin, onReplyFocus;
  final void Function(BuildContext, CommentEntry) onMore;

  @override
  ConsumerState<_CommentTile> createState() => _CommentTileState();
}

class _CommentTileState extends ConsumerState<_CommentTile> {
  Widget? _content;

  @override
  void didUpdateWidget(covariant _CommentTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.provider != widget.provider ||
        !identical(oldWidget.comment, widget.comment) ||
        oldWidget.preview != widget.preview ||
        oldWidget.filter != widget.filter ||
        oldWidget.layoutOnly != widget.layoutOnly ||
        oldWidget.onOpenUser != widget.onOpenUser ||
        oldWidget.onOpenLink != widget.onOpenLink ||
        oldWidget.onSeek != widget.onSeek) {
      _content = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _content = null;
  }

  bool _busy(WidgetRef ref) => ref.watch(
    widget.provider.select(
      (state) => state.busy || state.loading || state.replyLoading,
    ),
  );

  void _like() {
    if (ref.read(widget.provider).signedIn) {
      unawaited(ref.read(widget.provider.notifier).toggleLike(widget.comment));
    } else {
      widget.onLogin();
    }
  }

  void _reply() {
    if (!ref.read(widget.provider).signedIn) {
      widget.onLogin();
      return;
    }
    ref.read(widget.provider.notifier).target(widget.comment);
    widget.onReplyFocus();
  }

  void _open() =>
      unawaited(ref.read(widget.provider.notifier).openReplies(widget.comment));

  @override
  Widget build(BuildContext context) => _content ??= _buildContent(context);

  Widget _preview({
    required Widget Function(BuildContext, WidgetRef, Widget?) builder,
    required Widget child,
  }) => widget.layoutOnly ? child : Consumer(builder: builder, child: child);

  // Only mounted rows retain content. Busy/loading changes rebuild controls,
  // while pagination can reuse the rich text, images and author header.
  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context), c = widget.comment;
    final hasReplyPreview =
        widget.preview && (c.replyCount > 0 || c.replies.isNotEmpty);
    final onOpenUser = widget.onOpenUser;
    final onOpenLink = widget.onOpenLink;
    final onSeek = widget.onSeek;
    final styles = CommentTextStyles(theme);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CommentAuthorHeader(
            comment: c,
            onOpenUser: onOpenUser,
            layoutOnly: widget.layoutOnly,
          ),
          Padding(
            padding: const EdgeInsets.only(
              left: CommentAuthorHeader.contentIndent,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 8),
                CommentRichContent(
                  comment: c,
                  onOpenUser: onOpenUser,
                  onOpenLink: onOpenLink,
                  onSeek: onSeek,
                  layoutOnly: widget.layoutOnly,
                ),
                if (c.visibility == CommentVisibility.restricted)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('暂未公开', style: styles.metadata),
                  ),
                if (widget.layoutOnly)
                  CommentActions(
                    comment: c,
                    busy: true,
                    hasReplyPreview: hasReplyPreview,
                    onLike: _like,
                    onReply: _reply,
                    onMore: null,
                  )
                else
                  Consumer(
                    builder: (context, ref, _) {
                      final busy = _busy(ref);
                      final canPost = ref.watch(
                        widget.provider.select((state) => state.access.canPost),
                      );
                      return CommentActions(
                        comment: c,
                        busy: busy,
                        hasReplyPreview: hasReplyPreview,
                        onLike: _like,
                        onReply: canPost ? _reply : null,
                        onMore: (anchor) => widget.onMore(anchor, c),
                      );
                    },
                  ),
                if (hasReplyPreview)
                  _preview(
                    builder: (context, ref, child) => InkWell(
                      onTap: _busy(ref) ? null : _open,
                      borderRadius: BorderRadius.circular(5),
                      child: child,
                    ),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest
                            .withValues(alpha: .55),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ...c.replies
                              .where((reply) => !reply.blockedBy(widget.filter))
                              .take(2)
                              .map(
                                (r) => Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            CommentRichContent(
                                              comment: r,
                                              onOpenUser: onOpenUser,
                                              compact: true,
                                              onOpenLink: onOpenLink,
                                              onSeek: onSeek,
                                              layoutOnly: widget.layoutOnly,
                                            ),
                                            if (r.visibility ==
                                                CommentVisibility.restricted)
                                              Text(
                                                '暂未公开',
                                                style: styles.metadata,
                                              ),
                                          ],
                                        ),
                                      ),
                                      CommentMoreButton(
                                        compact: true,
                                        onMore: widget.layoutOnly
                                            ? null
                                            : (anchor) =>
                                                  widget.onMore(anchor, r),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          Text(
                            '共 ${c.replyCount} 条回复 ›',
                            style: styles.link.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                SizedBox(height: widget.preview ? 14 : 4),
                Divider(
                  height: 1,
                  color: theme.dividerColor.withValues(alpha: .35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum _CommentsSlot { header, list, composer }

/// Reserve the draft before the header/list. A landscape keyboard may leave
/// room only for editing; the reading controls must yield that space first.
class _CommentsLayoutDelegate extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final composer = layoutChild(
      _CommentsSlot.composer,
      BoxConstraints.tightFor(width: size.width)
          .copyWith(maxHeight: size.height),
    );
    final available = (size.height - composer.height).clamp(0.0, size.height);
    final header = layoutChild(
      _CommentsSlot.header,
      BoxConstraints.tightFor(width: size.width).copyWith(maxHeight: available),
    );
    positionChild(_CommentsSlot.header, Offset.zero);
    final listHeight = (available - header.height).clamp(0.0, available);
    layoutChild(
      _CommentsSlot.list,
      BoxConstraints.tight(Size(size.width, listHeight)),
    );
    positionChild(_CommentsSlot.list, Offset(0, header.height));
    positionChild(
      _CommentsSlot.composer,
      Offset(0, size.height - composer.height),
    );
  }

  @override
  bool shouldRelayout(_CommentsLayoutDelegate oldDelegate) => false;
}
