import 'dart:async';
import 'dart:math' as math;

import '../../domain/responsive_layout_settings.dart';
import '../../domain/user.dart';
import '../../features/comments/domain/comment_time.dart';
import 'bili_icons.dart';
import 'app_cover_image.dart';
import 'bili_badges.dart';
import 'card_cover_badge.dart';
import 'full_text_tooltip.dart';
import 'highlighted_text.dart';
import 'video_card_cover.dart';
import 'video_card_interaction_scope.dart';
import 'video_card_menu_sheet.dart';
import 'card_menu.dart';
import 'responsive_layout_scope.dart';
import 'scroll_aware_hover_region.dart';
import 'video_card_feedback.dart';
import 'text_measurement_cache.dart';
import 'workspace_link.dart';
export 'video_card_feedback.dart' show VideoCardFeedback;
import '../../features/video/domain/video_card_interactions.dart';
import '../../core/presentation/workspace_activity.dart';
import '../../core/presentation/motion_preferences.dart';
import '../../core/presentation/television_scope.dart';
import 'television_card_focus.dart';
import 'card_hover_preview.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../domain/video.dart';

String compactCount(int? count) {
  if (count == null) return '—';
  if (count >= 100000000) return '${(count / 100000000).toStringAsFixed(1)}亿';
  if (count >= 10000) return '${(count / 10000).toStringAsFixed(1)}万';
  return '$count';
}

String compactCountLabel(int? count, String text) {
  final value = text.trim();
  if (value.isEmpty) {
    return compactCount(count);
  }
  // Keep server-provided abbreviations; format decimal count text locally.
  final numericCount = int.tryParse(value, radix: 10);
  return numericCount == null ? text : compactCount(numericCount);
}

String durationLabel(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

Object videoCardIdentity(VideoSummary video) => (
  video.id,
  video.previewCid,
  video.recommendationTarget?.kind,
  video.recommendationTarget?.id,
  video.recommendationTarget?.url,
);

enum _OpenAction { current, background, author, preview }

enum VideoCardMenuAction {
  notInterested,
  notInterestedInUploader,
  watchLater,
  cancelWatchLater,
  removeWatchLater,
  removeHistory,
  removeFavorite,
}

final class VideoCardMenu {
  const VideoCardMenu({
    required this.actions,
    this.onSelected,
    this.busy = false,
  });
  final List<VideoCardMenuAction> actions;
  final ValueChanged<VideoCardMenuAction>? onSelected;
  final bool busy;
}

enum _VideoCardWidthTier {
  compact(10),
  medium(11),
  regular(13);

  const _VideoCardWidthTier(this.coverFontSize);

  final double coverFontSize;

  // Preserve the existing icon and gap sizes when increasing regular text.
  double get coverScale => switch (this) {
    compact => 10 / 12,
    medium => 11 / 12,
    regular => 1,
  };

  static _VideoCardWidthTier fromWidth(double cardWidth) => switch (cardWidth) {
    < 180 => compact,
    < 240 => medium,
    _ => regular,
  };
}

final class VideoCard extends StatefulWidget {
  const VideoCard({
    super.key,
    required this.video,
    required this.onTap,
    this.progress,
    ValueChanged<UserId>? onOpenUser,
    this.subtitle,
    this.showUpBadge = false,
    this.showRecommendationReason = false,
    this.highlightQuery = '',
    this.showCounts = true,
    this.playCountText = '',
    this.danmakuCountText = '',
    this.publishText = '',
    this.publishedAt,
    this.publishTooltip,
    this.menu,
    this.feedback,
    this.showWatchLaterButton = true,
  }) : onOpenUser = subtitle == null ? onOpenUser : null;

  final ValueChanged<UserId>? onOpenUser;

  /// Replaces the author link with non-interactive text.
  final String? subtitle;
  final VideoSummary video;
  final VoidCallback onTap;
  final double? progress;
  final bool showUpBadge;
  final bool showRecommendationReason;
  final String highlightQuery;
  final bool showCounts;
  // Counts may arrive as decimal text or server-provided abbreviations.
  final String playCountText;
  final String danmakuCountText;
  final String publishText;
  final DateTime? publishedAt;
  final String? publishTooltip;
  final VideoCardMenu? menu;
  final VideoCardFeedback? feedback;
  final bool showWatchLaterButton;

  bool get _isLiveRecommendation =>
      video.recommendationTarget?.kind == RecommendationTargetKind.live;

  // Home/history mappings may recreate a summary without changing its content.
  // Compare everything consumed by this card and its preview, not callbacks:
  // actions forward through State to the current page/query and queue.
  Object get _content => (
    video.id,
    video.title,
    video.coverUrl,
    video.cover43Url,
    video.author,
    subtitle,
    video.duration,
    video.playCount,
    video.danmakuCount,
    video.publishedAt,
    video.authorAvatarUrl,
    video.authorId,
    video.recommendationReason,
    _isLiveRecommendation,
    video.isFollowed,
    video.previewCid,
    video.access.kind,
    video.access.canWatch,
    video.access.canPreview,
    progress,
    onOpenUser != null,
    showUpBadge,
    showRecommendationReason,
    highlightQuery,
    showCounts,
    playCountText,
    danmakuCountText,
    publishText,
    publishedAt,
    publishTooltip,
    showWatchLaterButton,
    menu != null,
    menu?.busy,
    menu?.onSelected != null,
    feedback?.target,
    feedback?.busy,
    feedback?.onUndo != null,
  );

  @override
  State<VideoCard> createState() => _VideoCardState();
}

final class _VideoCardState extends State<VideoCard> {
  static const _titleFontSize = 15.0;
  static const _titleLineHeight = 22.0;

  bool _hovered = false;
  bool _focused = false;
  bool _authorHovered = false;
  bool _menuFocused = false;
  bool _menuOpen = false;
  bool _previewing = false;
  bool _addingWatchLater = false;
  int _addGeneration = 0;
  VideoCardInteractions? _interactions;
  Widget? _card;
  final _menuAnchor = GlobalKey();
  StreamSubscription<VideoId>? _watchLaterSubscription;

  VideoCardMenu? get _menu {
    final menu = widget.menu;
    final interactions = _interactions;
    if (interactions is! VideoCardWatchLaterToggle ||
        !widget.showWatchLaterButton ||
        !widget.video.id.isValid ||
        menu?.actions.contains(VideoCardMenuAction.removeWatchLater) == true) {
      return menu;
    }
    final action = interactions.isAdded(widget.video.id)
        ? VideoCardMenuAction.cancelWatchLater
        : VideoCardMenuAction.watchLater;
    return VideoCardMenu(
      actions: [
        for (final existing in menu?.actions ?? <VideoCardMenuAction>[])
          if (existing != VideoCardMenuAction.watchLater &&
              existing != VideoCardMenuAction.cancelWatchLater)
            existing,
        action,
      ],
      busy:
          menu?.busy == true || interactions.isWatchLaterBusy(widget.video.id),
      onSelected: menu?.onSelected,
    );
  }

  bool get _canShowMenu => switch (_menu) {
    final menu? =>
      widget.feedback == null &&
          !menu.busy &&
          menu.actions.isNotEmpty &&
          !_addingWatchLater,
    null => false,
  };

  void _update(VoidCallback change) => setState(() {
    _card = null;
    change();
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _card = null;
    if (!WorkspaceActivity.isActive(context)) _previewing = false;
    final interactions = VideoCardInteractionScope.maybeOf(context)
        ?.interactions;
    if (_interactions != interactions) {
      unawaited(_watchLaterSubscription?.cancel());
      _interactions = interactions;
      _previewing = false;
      _watchLaterSubscription = interactions is VideoCardWatchLaterToggle
          ? (interactions as VideoCardWatchLaterToggle).watchLaterChanges
                .listen((id) {
                  if (mounted && widget.video.id == id) _update(() {});
                })
          : null;
      _addGeneration++;
      _addingWatchLater = false;
    }
  }

  @override
  void dispose() {
    unawaited(_watchLaterSubscription?.cancel());
    super.dispose();
  }

  @override
  void didUpdateWidget(VideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget._content != oldWidget._content ||
        !listEquals(widget.menu?.actions, oldWidget.menu?.actions)) {
      _card = null;
    }
    if (widget.subtitle != null) _authorHovered = false;
    if (videoCardIdentity(widget.video) != videoCardIdentity(oldWidget.video)) {
      _card = null;
      _previewing = false;
      _addGeneration++;
      _addingWatchLater = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = _card ??= LayoutBuilder(
      builder: (context, constraints) =>
          _buildCard(context, constraints.maxWidth),
    );
    if (!TelevisionScope.active(context)) return card;
    final feedback = widget.feedback;
    return TelevisionCardFocus(
      identity: (
        videoCardIdentity(widget.video),
        feedback?.target,
        _interactions,
      ),
      label: [
        widget.video.title,
        widget.subtitle ?? widget.video.author,
        if (feedback != null) VideoCardFeedback.messageFor(feedback.target),
      ].join('，'),
      onOpen: feedback == null
          ? () => widget.onTap()
          : feedback.busy
          ? null
          : feedback.onUndo,
      onMenu: feedback == null ? _showMenu : null,
      onFocusChange: (value) {
        if (mounted && value != _focused) {
          _update(() {
            _focused = value;
            if (!value) _previewing = false;
          });
        }
      },
      child: card,
    );
  }

  Widget _buildCard(BuildContext context, double cardWidth) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final video = widget.video;
    final menu = _menu;
    final tv = TelevisionScope.active(context);
    final operations = tv
        ? VideoCardInteractionScope.maybeOf(context)?.interactions
        : null;
    final dense =
        tv && CardCoverScope.groupOf(context) == CardCoverGroup.videoDynamic;
    final titleSize = dense
        ? 17.0
        : tv
        ? 18.0
        : _titleFontSize;
    final lineHeight = dense
        ? 21.0
        : tv
        ? 24.0
        : _titleLineHeight;
    final coverRatio = CardCoverScope.ratioOf(context);
    final standardCover = coverRatio == CardCoverRatio.standard;
    final coverImage = _buildCoverImage(context, standardCover: standardCover);
    final menuButton =
        !tv && menu != null && (standardCover || widget.feedback == null)
        ? _menuButton(menu, cardWidth)
        : null;
    final playLabel = compactCountLabel(video.playCount, widget.playCountText);
    final danmakuLabel = compactCountLabel(
      video.danmakuCount,
      widget.danmakuCountText,
    );
    final textScaler = MediaQuery.textScalerOf(context);
    final titleStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: titleSize,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
      height: lineHeight / titleSize,
    );
    final highlighted = (_hovered || _focused) && !_authorHovered;
    final progress = widget.progress;
    return ScrollAwareHoverRegion(
      onHover: (hovered) => _update(() => _hovered = hovered),
      child: AnimatedContainer(
        duration:
            tv &&
                (shouldReduceMotion(context) ||
                    TelevisionScope.maybeOf(context)?.economy == true)
            ? Duration.zero
            : const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            width: tv ? 3 : 1,
            color: _focused ? scheme.primary : Colors.transparent,
          ),
        ),
        child: Material(
          color: tv && _focused ? scheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          clipBehavior: Clip.none,
          child: InkWell(
            onTap: widget.feedback == null ? () => widget.onTap() : null,
            onTertiaryTapUp: WorkspaceLinkScope.middleClick(
              context,
              widget.feedback == null ? () => widget.onTap() : null,
            ),
            onLongPress: widget.feedback == null ? _showMenu : null,
            hoverColor: Colors.transparent,
            hoverDuration: Duration.zero,
            onFocusChange: tv
                ? null
                : (value) => _update(() => _focused = value),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: coverRatio.aspectRatio,
                  child: switch (widget.feedback) {
                    final feedback? => VideoCardFeedbackCover(
                      feedback: VideoCardFeedback(
                        target: feedback.target,
                        busy: feedback.busy,
                        onUndo: feedback.onUndo == null
                            ? null
                            : () => widget.feedback?.onUndo?.call(),
                      ),
                      background: coverImage,
                    ),
                    null => VideoCardCover(
                      video: video,
                      progress: progress,
                      showWatchLaterButton: !tv && widget.showWatchLaterButton,
                      focused: !tv && _focused,
                      hovered: !tv && _hovered,
                      // VideoCardCover clips the complete cover and overlays.
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          coverImage,
                          if (_previewing && _focused && operations != null)
                            CardHoverPreview(
                              sourceKey: (
                                video.id,
                                video.previewCid,
                                operations,
                              ),
                              paintScale: 1,
                              load: (token) => operations.preview(
                                video.id,
                                token,
                                cid: video.previewCid,
                              ),
                            ),
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: SizedBox(
                              width: double.infinity,
                              height: textScaler.scale(36) + 20,
                              child: const DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Color(0xC4000000),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 7,
                            right: 7,
                            bottom: 7,
                            child: Semantics(
                              label: widget.showCounts
                                  ? '观看 $playLabel，弹幕 $danmakuLabel，时长 ${durationLabel(video.duration)}'
                                  : '时长 ${durationLabel(video.duration)}',
                              excludeSemantics: true,
                              child: _CoverMetadata(
                                video: video,
                                cardWidth: cardWidth,
                                showCounts: widget.showCounts,
                                playLabel: playLabel,
                                danmakuLabel: danmakuLabel,
                              ),
                            ),
                          ),
                          if (widget._isLiveRecommendation)
                            const CardCoverBadge(
                              label: '直播',
                              highlighted: true,
                            ),
                        ],
                      ),
                    ),
                  },
                ),
                Padding(
                  padding: EdgeInsets.only(top: dense ? 5 : 9, bottom: 1),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Reserve two scaled lines so author rows align across cards.
                      SizedBox(
                        width: double.infinity,
                        height:
                            textScaler.scale(titleSize) *
                                (lineHeight / titleSize) *
                                2 +
                            2,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: HighlightedText(
                                video.title,
                                query: widget.highlightQuery,
                                maxLines: 2,
                                showOverflowTooltip: true,
                                // Hover still reveals the full title. Cards
                                // with actions reserve touch long-press for
                                // their menu instead of the nested tooltip.
                                tooltipTriggerMode: !tv && menu == null
                                    ? TooltipTriggerMode.longPress
                                    : TooltipTriggerMode.manual,
                                style: titleStyle?.copyWith(
                                  color: highlighted
                                      ? scheme.primary
                                      : scheme.onSurface,
                                ),
                              ),
                            ),
                            if (!standardCover && menuButton != null)
                              menuButton,
                          ],
                        ),
                      ),
                      SizedBox(height: dense ? 2 : 6),
                      _AuthorMetadata(
                        video: video,
                        subtitle: widget.subtitle,
                        onOpenUser: widget.feedback == null
                            ? widget.onOpenUser == null
                                  ? null
                                  : (id) => widget.onOpenUser?.call(id)
                            : null,
                        hovered: _authorHovered,
                        onHover: (value) =>
                            _update(() => _authorHovered = value),
                        showUpBadge: widget.showUpBadge,
                        reason: widget.showRecommendationReason
                            ? video.recommendationReason
                            : null,
                        showFollowed:
                            widget.showRecommendationReason &&
                            video.isFollowed == true,
                        publishText: widget.publishText,
                        publishedAt: widget.publishedAt,
                        publishTooltip: widget.publishTooltip,
                        showPublishTime: !standardCover,
                        trailing: standardCover ? menuButton : null,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _menuButton(VideoCardMenu menu, double cardWidth) {
    final touchPlatform = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    return CardMenuButton(
      anchorKey: _menuAnchor,
      buttonKey: const ValueKey('video-card-title-menu'),
      cardWidth: cardWidth,
      // Keep the 4:3 metadata row in place while the cover offers undo.
      placeholder: widget.feedback != null,
      visible:
          _hovered || _focused || _menuFocused || _menuOpen || touchPlatform,
      busy: menu.busy || _addingWatchLater,
      onFocusChange: (focused) => _update(() => _menuFocused = focused),
      onPressed: _canShowMenu ? _showMenu : null,
    );
  }

  Future<void> _showMenu() async {
    final tv = TelevisionScope.active(context);
    if ((!tv && !_canShowMenu) ||
        widget.feedback != null ||
        _menuOpen ||
        !WorkspaceActivity.isActive(context)) {
      return;
    }
    final id = widget.video.id;
    final generation = _addGeneration;
    final interactions = _interactions;
    _update(() => _menuOpen = true);
    Object? selected;
    var membershipKnown = true;
    try {
      if (interactions is VideoCardWatchLaterToggle &&
          widget.showWatchLaterButton &&
          widget.video.id.isValid &&
          widget.menu?.actions.contains(VideoCardMenuAction.removeWatchLater) !=
              true) {
        final loaded = await interactions.refreshWatchLater();
        if (!mounted ||
            generation != _addGeneration ||
            interactions != _interactions ||
            widget.video.id != id ||
            !WorkspaceActivity.isActive(context)) {
          return;
        }
        if (!loaded) {
          VideoCardInteractionScope.maybeOf(context)
              ?.onNotice(context, '无法读取稍后再看状态，请稍后重试');
          if (!tv) return;
          membershipKnown = false;
        }
      }
      final menu = _menu;
      if (tv) {
        if (!TelevisionScope.active(context) ||
            ModalRoute.isCurrentOf(context) == false ||
            !_focused) {
          return;
        }
        selected = await _showTelevisionMenu(menu, membershipKnown);
      } else {
        if (menu == null || !_canShowMenu) return;
        selected = await showCardMenu<VideoCardMenuAction>(
          context,
          anchorKey: _menuAnchor,
          actions: [
            for (final action in menu.actions)
              (
                value: action,
                icon: _menuIcon(action),
                label: _menuLabel(action),
              ),
          ],
        );
      }
    } finally {
      if (mounted) _update(() => _menuOpen = false);
    }
    // The retained tile may now represent another account, video or action set.
    if (!mounted ||
        selected == null ||
        widget.video.id != id ||
        generation != _addGeneration ||
        interactions != _interactions ||
        !WorkspaceActivity.isActive(context) ||
        widget.feedback != null ||
        tv != TelevisionScope.active(context)) {
      return;
    }
    if (selected is _OpenAction) {
      switch (selected) {
        case _OpenAction.preview:
          _update(() => _previewing = true);
        case _OpenAction.current:
          widget.onTap();
        case _OpenAction.background:
          WorkspaceLinkScope.backgroundOpen(context, widget.onTap)?.call();
        case _OpenAction.author:
          final author = widget.video.authorId;
          if (author != null && author.isValid) widget.onOpenUser?.call(author);
      }
      return;
    }
    if (selected is! VideoCardMenuAction ||
        !_canShowMenu ||
        _menu?.actions.contains(selected) != true) {
      return;
    }
    if (selected == VideoCardMenuAction.watchLater) {
      await _addWatchLater();
    } else if (selected == VideoCardMenuAction.cancelWatchLater) {
      await _addWatchLater(remove: true);
    } else {
      widget.menu?.onSelected?.call(selected);
    }
  }

  Future<Object?> _showTelevisionMenu(
    VideoCardMenu? menu,
    bool membershipKnown,
  ) {
    final actions = <({Object value, IconData icon, String label})>[
      (value: _OpenAction.current, icon: Icons.open_in_new, label: '打开'),
      if (widget.video.id.isValid &&
          _interactions != null &&
          (widget.video.access.canWatch != false ||
              widget.video.access.canPreview))
        (
          value: _OpenAction.preview,
          icon: Icons.play_circle_outline,
          label: '预览',
        ),
      if (WorkspaceLinkScope.backgroundOpen(context, widget.onTap) != null)
        (value: _OpenAction.background, icon: Icons.tab, label: '后台打开'),
      if (widget.onOpenUser != null && widget.video.authorId?.isValid == true)
        (
          value: _OpenAction.author,
          icon: Icons.person_outline,
          label: '查看 UP 主',
        ),
      if (menu != null && _canShowMenu)
        for (final action in menu.actions)
          if (membershipKnown ||
              (action != VideoCardMenuAction.watchLater &&
                  action != VideoCardMenuAction.cancelWatchLater))
            (value: action, icon: _menuIcon(action), label: _menuLabel(action)),
    ];
    return showDialog<Object>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(
          widget.video.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        children: [
          for (final (i, action) in actions.indexed)
            ListTile(
              autofocus: i == 0,
              minTileHeight: 48,
              leading: Icon(action.icon),
              title: Text(action.label),
              onTap: () {
                if (ModalRoute.isCurrentOf(context) == true) {
                  Navigator.of(context).pop(action.value);
                }
              },
            ),
        ],
      ),
    );
  }

  static IconData _menuIcon(VideoCardMenuAction action) => switch (action) {
    VideoCardMenuAction.notInterested => Icons.not_interested_outlined,
    VideoCardMenuAction.notInterestedInUploader => Icons.person_off_outlined,
    VideoCardMenuAction.watchLater => Icons.watch_later_outlined,
    VideoCardMenuAction.cancelWatchLater => Icons.watch_later_outlined,
    VideoCardMenuAction.removeWatchLater ||
    VideoCardMenuAction.removeFavorite ||
    VideoCardMenuAction.removeHistory => Icons.delete_outline,
  };

  static String _menuLabel(VideoCardMenuAction action) => switch (action) {
    VideoCardMenuAction.notInterested => '不感兴趣',
    VideoCardMenuAction.notInterestedInUploader => '不想看此 UP 主',
    VideoCardMenuAction.watchLater => '稍后再看',
    VideoCardMenuAction.cancelWatchLater => '取消稍后再看',
    VideoCardMenuAction.removeWatchLater => '取消稍后再看',
    VideoCardMenuAction.removeHistory => '删除记录',
    VideoCardMenuAction.removeFavorite => '取消收藏',
  };

  Future<void> _addWatchLater({bool remove = false}) async {
    if (!WorkspaceActivity.isActive(context)) return;
    final scope = VideoCardInteractionScope.maybeOf(context);
    if (scope == null || _addingWatchLater) return;
    final id = widget.video.id;
    final generation = ++_addGeneration;
    _update(() => _addingWatchLater = true);
    final interactions = scope.interactions;
    final result = remove && interactions is VideoCardWatchLaterToggle
        ? await (interactions as VideoCardWatchLaterToggle).removeWatchLater(id)
        : await interactions.addWatchLater(id);
    if (!mounted ||
        generation != _addGeneration ||
        widget.video.id != id ||
        scope.interactions !=
            VideoCardInteractionScope.maybeOf(context)?.interactions) {
      return;
    }
    _update(() => _addingWatchLater = false);
    final message = watchLaterResultMessage(result, removing: remove);
    if (message != null && WorkspaceActivity.isActive(context)) {
      scope.onNotice(context, message);
    }
  }

  Widget _buildCoverImage(BuildContext context, {required bool standardCover}) {
    final video = widget.video;
    final url = standardCover
        ? video.cover43Url?.toString() ?? video.coverUrl
        : video.coverUrl;
    final placeholder = _coverFallback(context);
    if (url.isEmpty) return placeholder;
    final normalCard = widget.feedback == null;
    return AppCoverImage(
      url: url,
      excludeFromSemantics: normalCard,
      errorBuilder: (_, _, _) => placeholder,
      frameBuilder: normalCard
          ? (_, child, frame, _) => frame == null ? placeholder : child
          : null,
    );
  }

  Widget _coverFallback(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: Icon(
      Icons.image_outlined,
      size: 36,
      color: Theme.of(context).colorScheme.onSurfaceVariant
          .withValues(alpha: 0.6),
    ),
  );
}

final class _CoverMetadata extends StatefulWidget {
  const _CoverMetadata({
    required this.video,
    required this.cardWidth,
    required this.showCounts,
    required this.playLabel,
    required this.danmakuLabel,
  });

  final VideoSummary video;
  final double cardWidth;
  final bool showCounts;
  final String playLabel;
  final String danmakuLabel;

  @override
  State<_CoverMetadata> createState() => _CoverMetadataState();
}

typedef _CardTextMetricsKey = ({
  String label,
  TextStyle style,
  TextScaler textScaler,
  TextDirection direction,
  Locale? locale,
});

TextStyle _cardTextStyle(BuildContext context, TextStyle? style) {
  final effective = DefaultTextStyle.of(context).style.merge(style);
  return MediaQuery.boldTextOf(context)
      ? effective.copyWith(fontWeight: FontWeight.bold)
      : effective;
}

double _cardTextWidth(_CardTextMetricsKey key, TextMeasurementCache? cache) {
  double measure() => TextPainter.computeWidth(
    text: TextSpan(text: key.label, style: key.style),
    textDirection: key.direction,
    textScaler: key.textScaler,
    locale: key.locale,
    maxLines: 1,
  );
  return cache?.width(key, measure) ?? measure();
}

final class _CoverMetadataState extends State<_CoverMetadata> {
  // Three labels across three width tiers; changing data cannot grow the cache.
  static const _maximumCachedWidths = 9;
  final _textWidths = <_CardTextMetricsKey, double>{};
  TextMeasurementCache? _measurements;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _measurements = TextMeasurementCacheScope.maybeOf(context);
  }

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  void _fontsChanged() {
    setState(_textWidths.clear);
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    super.dispose();
  }

  double _textWidth(_CardTextMetricsKey key) {
    final cached = _textWidths.remove(key);
    if (cached != null) {
      _textWidths[key] = cached;
      return cached;
    }
    final width = _cardTextWidth(key, _measurements);
    if (_textWidths.length == _maximumCachedWidths) {
      _textWidths.remove(_textWidths.keys.first);
    }
    _textWidths[key] = width;
    return width;
  }

  static const _style = TextStyle(
    color: Colors.white,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    // The cover gradient supplies contrast. Blurred glyph shadows add raster
    // work for every label in dense rows even when the cards are unchanged.
    shadows: [],
  );
  static const _iconSize = 13.0;
  static const _iconGap = 3.0;
  static const _countGap = 8.0;
  static const _durationGap = 8.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Use the whole card width so padding does not shift typography tiers.
      final tier = _VideoCardWidthTier.fromWidth(widget.cardWidth);
      final fontSize = tier.coverFontSize;
      final sizeFactor = tier.coverScale;
      final style = _style.copyWith(fontSize: fontSize);
      final iconSize = _iconSize * sizeFactor;
      final iconGap = _iconGap * sizeFactor;
      final countGap = _countGap * sizeFactor;
      final durationGap = _durationGap * sizeFactor;
      final timeLabel = durationLabel(widget.video.duration);
      final duration = Text(
        timeLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
      if (!widget.showCounts) {
        return Align(alignment: Alignment.centerRight, child: duration);
      }
      final effectiveStyle = _cardTextStyle(context, style);
      final textScaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      final locale = Localizations.maybeLocaleOf(context);
      double textWidth(String label) => _textWidth((
        label: label,
        style: effectiveStyle,
        textScaler: textScaler,
        direction: direction,
        locale: locale,
      ));

      // Measure the actual labels, icons and gaps before moving time below counts.
      final countsWidth =
          textWidth(widget.playLabel) +
          textWidth(widget.danmakuLabel) +
          2 * (iconSize + iconGap) +
          countGap;
      final countsFit = countsWidth <= constraints.maxWidth;
      final stacked =
          countsWidth + durationGap + textWidth(timeLabel) >
          constraints.maxWidth;
      Widget count(IconData icon, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: iconSize),
          SizedBox(width: iconGap),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      );

      final play = count(BiliIcons.playCount, widget.playLabel);
      final danmaku = count(BiliIcons.danmaku, widget.danmakuLabel);
      final counts = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          countsFit ? play : Flexible(child: play),
          SizedBox(width: countGap),
          countsFit ? danmaku : Flexible(child: danmaku),
        ],
      );
      if (stacked) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            counts,
            SizedBox(height: 2 * sizeFactor),
            Align(alignment: Alignment.centerRight, child: duration),
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: counts),
          SizedBox(width: durationGap),
          duration,
        ],
      );
    },
  );
}

final class _AuthorMetadata extends StatelessWidget {
  const _AuthorMetadata({
    required this.video,
    required this.subtitle,
    required this.onOpenUser,
    required this.hovered,
    required this.onHover,
    required this.showUpBadge,
    required this.reason,
    required this.showFollowed,
    required this.publishText,
    required this.publishedAt,
    required this.publishTooltip,
    required this.showPublishTime,
    this.trailing,
  });
  final VideoSummary video;
  final String? subtitle;
  final ValueChanged<UserId>? onOpenUser;
  final bool hovered;
  final ValueChanged<bool> onHover;
  final bool showUpBadge;
  final String? reason;
  final bool showFollowed;
  final String publishText;
  final DateTime? publishedAt;
  final String? publishTooltip;
  final bool showPublishTime;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final id = video.authorId;
    final openUser = onOpenUser;
    final openAuthor = id != null && id.isValid && openUser != null
        ? () => openUser(id)
        : null;
    final timeLabel = showPublishTime
        ? commentTimeLabel(video.publishedAt ?? publishedAt)
        : '';
    final dateText = timeLabel.isEmpty ? publishText : timeLabel;
    final tv = TelevisionScope.active(context);
    final metadataStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: tv ? 16 : 13,
      height: tv ? 20 / 16 : 16 / 13,
    );
    final reasonText = reason?.trim() ?? '';
    final labels = [
      if (reasonText.isNotEmpty) reasonText,
      if (showFollowed && !const {'已关注', '新关注'}.contains(reasonText)) '已关注',
    ];
    const upSize = 16.0;
    const upGap = 4.0;
    Widget author() => ScrollAwareHoverRegion(
      onHover: onHover,
      child: InkWell(
        onTap: openAuthor,
        onTertiaryTapUp: WorkspaceLinkScope.middleClick(context, openAuthor),
        hoverColor: Colors.transparent,
        hoverDuration: Duration.zero,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showUpBadge) ...[
              const BiliUpBadge(size: upSize),
              const SizedBox(width: upGap),
            ],
            Flexible(
              child: Text(
                video.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: metadataStyle?.copyWith(
                  color: hovered ? theme.colorScheme.primary : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    Widget badge(String text) => FullTextTooltip(
      message: text,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(
            0xFFFF7F50,
          ).withValues(alpha: theme.brightness == Brightness.dark ? .18 : .1),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Color(0xFFFF7F50)),
          ),
        ),
      ),
    );
    final byline = switch (subtitle) {
      final text? => Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: metadataStyle,
      ),
      null => Align(alignment: Alignment.centerLeft, child: author()),
    };
    Widget withBadges() {
      final textWidth = _cardTextWidth((
        label: subtitle ?? video.author,
        style: _cardTextStyle(context, metadataStyle),
        textScaler: MediaQuery.textScalerOf(context),
        direction: Directionality.of(context),
        locale: Localizations.maybeLocaleOf(context),
      ), TextMeasurementCacheScope.maybeOf(context));
      final bylineWidth =
          textWidth + (subtitle == null && showUpBadge ? upSize + upGap : 0);
      return LayoutBuilder(
        builder: (context, constraints) {
          // The outer row has already reserved the date or menu. Let badges
          // use all spare space, but keep them visible for very long names.
          const gap = 6.0;
          final available = math.max(0.0, constraints.maxWidth - gap);
          final badgeWidth = math.max(available - bylineWidth, available * .35);
          return Row(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: badgeWidth),
                child: labels.length == 1
                    ? badge(labels.single)
                    : Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [for (final label in labels) badge(label)],
                      ),
              ),
              const SizedBox(width: gap),
              Expanded(child: byline),
            ],
          );
        },
      );
    }

    final published = Text(
      dateText,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: metadataStyle,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        return Row(
          children: [
            Expanded(child: labels.isEmpty ? byline : withBadges()),
            if (showPublishTime && dateText.isNotEmpty) ...[
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * .4,
                ),
                child: publishTooltip == null
                    ? published
                    : Tooltip(message: publishTooltip, child: published),
              ),
            ],
            ?trailing,
          ],
        );
      },
    );
  }
}
