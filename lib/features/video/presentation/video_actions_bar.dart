import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/input/input_stroke.dart';
import '../../../core/input/shortcut_dispatcher.dart';
import '../../../core/network/api_requests.dart';
import '../../../core/platform/passport_captcha.dart';
import '../../../core/presentation/input_scope.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../domain/shortcut_command.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../core/platform/external_links.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/interaction_icon.dart';
import '../../../shared/ui/player_controls_menu_scope.dart';
import '../../../shared/ui/video_card.dart';
import '../application/video_actions_controller.dart';
import '../domain/video_actions_repository.dart';

typedef VideoCoinCaptchaPresenter = Future<PassportCaptchaProof?> Function(
  BuildContext context,
  String gt,
  String challenge,
  RequestCancellation cancellation,
);

final videoCoinCaptchaPresenterProvider = Provider<VideoCoinCaptchaPresenter>(
  (ref) =>
      (context, gt, challenge, cancellation) => showPassportCaptcha(
        context,
        gt,
        challenge,
        cancellation: cancellation,
      ),
);

class VideoActionsScope extends ConsumerStatefulWidget {
  const VideoActionsScope({
    super.key,
    required this.detail,
    required this.onLogin,
    required this.child,
    this.active = true,
  });
  final VideoDetail detail;
  final VoidCallback onLogin;
  final Widget child;
  final bool active;
  @override
  ConsumerState<VideoActionsScope> createState() => _VideoActionsScopeState();
}

class _VideoActionsScopeState extends ConsumerState<VideoActionsScope> {
  bool _active = false;
  // Keep the popup button mounted when featured actions change orientation.
  late final _featuredMenuKey = GlobalKey();
  ValueChanged<bool>? _onMenuChanged;
  Object? _interaction;
  RequestCancellation? _coinLifetime;
  int _revision = 0;

  VideoActionTarget? get _target {
    final aid = widget.detail.aid;
    return aid == null ? null : (id: widget.detail.summary.id, aid: aid);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateActivity();
  }

  @override
  void didUpdateWidget(VideoActionsScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.detail.summary.id != widget.detail.summary.id ||
        oldWidget.detail.aid != widget.detail.aid) {
      _invalidateInteraction();
    }
    _updateActivity();
  }

  void _updateActivity() {
    final active = WorkspaceActivity.isActive(context) && widget.active;
    if (!active && _active) _invalidateInteraction();
    _active = active;
  }

  void _invalidateInteraction() {
    _revision++;
    _interaction = null;
    _coinLifetime?.cancel();
    _coinLifetime = null;
  }

  @override
  void dispose() {
    _closeMenu();
    _coinLifetime?.cancel();
    super.dispose();
  }

  void _openMenu() {
    _onMenuChanged = PlayerControlsMenuScope.maybeOf(context);
    _onMenuChanged?.call(true);
  }

  void _closeMenu() {
    _onMenuChanged?.call(false);
    _onMenuChanged = null;
  }

  bool Function() _currentOperation() {
    final revision = _revision;
    final scope = ref.read(videoActionsRepositoryProvider).accountScope;
    final epoch = ref.read(sessionEpochProvider);
    final startedAt = epoch();
    return () =>
        mounted &&
        _active &&
        revision == _revision &&
        epoch() == startedAt &&
        ref.read(videoActionsRepositoryProvider).accountScope == scope;
  }

  void _notice(String message) {
    if (mounted) {
      showAppNotice(context, message);
    }
  }

  Future<void> _run(
    Future<bool> Function(VideoActionsController) action,
  ) async {
    if (!_active) return;
    final target = _target;
    if (target == null) return;
    final provider = videoActionsControllerProvider(target);
    if (!ref.read(provider).signedIn) {
      widget.onLogin();
      return;
    }
    final controller = ref.read(provider.notifier);
    final current = _currentOperation();
    await action(controller);
    if (current()) {
      final message = ref.read(provider).message;
      if (message != null) _notice(message);
    }
  }

  Future<void> _coin() async {
    final target = _target;
    if (target == null) return;
    final provider = videoActionsControllerProvider(target);
    final state = ref.read(provider);
    if (!state.signedIn) {
      widget.onLogin();
      return;
    }
    final current = _currentOperation();
    if (state.uncertain.contains('coin')) {
      await ref.read(provider.notifier).refresh();
      if (current()) {
        final refreshed = ref.read(provider);
        _notice(
          refreshed.uncertain.contains('coin')
              ? refreshed.message ?? '暂时无法核对投币状态，请重试'
              : '已刷新投币状态，请核对后再投币',
        );
      }
      return;
    }
    final available = state.remainingCoins(widget.detail.coinLimit);
    if (available == 0) {
      _notice('已为这个视频投币');
      return;
    }
    final count = await showAppDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('为视频投币'),
        content: TelevisionScope.active(context)
            ? Text('选择本次为“${widget.detail.summary.title}”投入的硬币数量。确认后将直接投币。')
            : const Text('选择本次投入的硬币数量'),
        scrollable: TelevisionScope.active(context),
        actions: [
          TextButton(
            autofocus: TelevisionScope.active(context),
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          for (var count = 1; count <= available; count++)
            FilledButton(
              onPressed: () => Navigator.pop(context, count),
              child: Text('$count 枚'),
            ),
        ],
      ),
    );
    if (count != null && current()) {
      final lifetime = _coinLifetime = RequestCancellation();
      try {
        await _run(
          (controller) => controller.coin(
            count,
            limit: widget.detail.coinLimit,
            lifetime: lifetime,
            solveCaptcha: (gt, challenge, cancellation) async {
              if (!current()) return null;
              try {
                final proof = await ref.read(videoCoinCaptchaPresenterProvider)(
                  context,
                  gt,
                  challenge,
                  cancellation,
                );
                if (proof == null || !current()) return null;
                return (
                  challenge: proof.challenge,
                  validate: proof.validate,
                  seccode: proof.seccode,
                );
              } on PassportCaptchaException {
                throw const AppFailure(
                  AppFailureKind.unknown,
                  '无法加载投币安全验证，请稍后重试',
                );
              }
            },
          ),
        );
      } finally {
        if (identical(_coinLifetime, lifetime)) _coinLifetime = null;
      }
    }
  }

  Future<void> _favorite() async {
    final target = _target;
    if (target == null) return;
    final provider = videoActionsControllerProvider(target);
    if (!ref.read(provider).signedIn) {
      widget.onLogin();
      return;
    }
    final current = _currentOperation();
    try {
      final folders = await ref.read(provider.notifier).folders();
      if (!mounted ||
          !current() ||
          InputScope.of<Object>(context)?.routes.modal == true) {
        return;
      }
      final selected = await showAppDialog<Set<String>>(
        context: context,
        builder: (_) => _FavoriteDialog(folders: folders),
      );
      if (selected != null && current()) {
        await _run((c) => c.favorite(folders, selected));
      }
    } catch (e) {
      if (current() &&
          (e is! AppFailure || e.kind != AppFailureKind.cancelled)) {
        _notice(e is AppFailure ? e.message : '收藏夹加载失败，请重试');
      }
    }
  }

  Future<CommandOutcome> _share() async {
    final revision = _revision;
    try {
      await Clipboard.setData(
        ClipboardData(
          text:
              'https://www.bilibili.com/video/${widget.detail.summary.id.value}',
        ),
      );
    } on PlatformException {
      if (revision == _revision) _notice('无法复制视频链接');
      return CommandOutcome.failed;
    }
    if (revision == _revision) _notice('视频链接已复制');
    return CommandOutcome.completed;
  }

  Future<CommandOutcome> _invoke(ShortcutAction action) async {
    if (!_active) return CommandOutcome.stale;
    if (action == ShortcutAction.shareVideo) return _share();
    final target = _target;
    if (target == null) return CommandOutcome.noOp;
    final state = ref.read(videoActionsControllerProvider(target));
    if (_interaction != null || state.busy) return CommandOutcome.busy;
    final allowed = switch (action) {
      ShortcutAction.likeVideo ||
      ShortcutAction.coinVideo => _enabled(state, needsState: true),
      ShortcutAction.favoriteVideo => _enabled(state),
      _ => false,
    };
    if (!allowed) return CommandOutcome.noOp;
    final interaction = Object();
    setState(() => _interaction = interaction);
    try {
      await switch (action) {
        ShortcutAction.likeVideo => _run((c) => c.toggleLike()),
        ShortcutAction.coinVideo => _coin(),
        _ => _favorite(),
      };
      return CommandOutcome.completed;
    } finally {
      if (mounted && identical(_interaction, interaction)) {
        setState(() => _interaction = null);
      }
    }
  }

  bool _enabled(VideoActionsState state, {bool needsState = false}) =>
      _target != null &&
      _interaction == null &&
      !state.busy &&
      (!state.signedIn || !needsState || state.loaded && !state.loading);

  void _refresh() {
    if (_target case final target?) {
      ref.read(videoActionsControllerProvider(target).notifier).refresh();
    }
  }

  Future<void> _openOfficial() async {
    try {
      final opened = await ref.read(externalLinkOpenerProvider)(
        Uri.https(
          'www.bilibili.com',
          '/video/${widget.detail.summary.id.value}',
        ),
      );
      if (!opened) _notice('无法打开官方页面');
    } on PlatformException {
      _notice('无法打开官方页面');
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = _target;
    final state = target == null
        ? const VideoActionsState()
        : ref.watch(videoActionsControllerProvider(target));
    return CommandTargetScope<Object>(
      scope: CommandScope.page,
      active: _active,
      revision: () => _revision,
      commands: {
        for (final action in [
          if (target != null) ...[
            ShortcutAction.likeVideo,
            ShortcutAction.coinVideo,
            ShortcutAction.favoriteVideo,
          ],
          ShortcutAction.shareVideo,
        ])
          action: (stroke) => stroke.phase == InputPhase.down
              ? _invoke(action)
              : CommandOutcome.noOp,
      },
      child: _VideoActionsView(
        owner: this,
        detail: widget.detail,
        state: state,
        pending: _interaction != null,
        child: widget.child,
      ),
    );
  }
}

class _VideoActionsView extends InheritedWidget {
  const _VideoActionsView({
    required this.owner,
    required this.detail,
    required this.state,
    required this.pending,
    required super.child,
  });
  final _VideoActionsScopeState owner;
  final VideoDetail detail;
  final VideoActionsState state;
  final bool pending;

  @override
  bool updateShouldNotify(_VideoActionsView oldWidget) =>
      owner != oldWidget.owner ||
      detail != oldWidget.detail ||
      state != oldWidget.state ||
      pending != oldWidget.pending;
}

class VideoActionsBar extends StatelessWidget {
  const VideoActionsBar({
    super.key,
    this.menuOnly = false,
    this.onReload,
    this.onOpenStory,
    this.menuIconColor,
    this.onDownload,
  });
  static const _captionStyle = TextStyle(fontSize: 12, height: 1.15);

  static double heightFor(BuildContext context) =>
      (32 + MediaQuery.textScalerOf(context).scale(12) * 1.15).clamp(
        48,
        double.infinity,
      );
  final bool menuOnly;
  final Color? menuIconColor;
  final VoidCallback? onOpenStory;
  final VoidCallback? onReload;
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) {
    final view = context
        .dependOnInheritedWidgetOfExactType<_VideoActionsView>();
    if (view == null) return const SizedBox.shrink();
    final owner = view.owner;
    final state = view.state;
    bool enabled({bool needsState = false}) =>
        owner._enabled(state, needsState: needsState);
    if (menuOnly) {
      return PopupMenuButton<String>(
        tooltip: '更多',
        iconColor: menuIconColor,
        onOpened: owner._openMenu,
        onCanceled: owner._closeMenu,
        onSelected: (value) {
          owner._closeMenu();
          if (value == 'story') onOpenStory?.call();
          if (value == 'download') onDownload?.call();
          if (value == 'watchLater') {
            owner._run((c) => c.watchLater());
          }
          if (value == 'reload') {
            owner._refresh();
            onReload?.call();
          }
        },
        itemBuilder: (_) => [
          if (onOpenStory != null)
            const PopupMenuItem(value: 'story', child: Text('上下滑观看')),
          if (onDownload != null)
            const PopupMenuItem(value: 'download', child: Text('下载视频')),
          PopupMenuItem(
            value: 'watchLater',
            enabled: enabled() && !state.watchLaterAdded,
            child: Text(state.watchLaterAdded ? '已加入稍后再看' : '稍后再看'),
          ),
          const PopupMenuItem(value: 'reload', child: Text('重新加载')),
        ],
      );
    }
    Widget action(
      Widget icon,
      String label,
      String caption,
      VoidCallback? onTap, {
      bool selected = false,
    }) {
      final colors = Theme.of(context).colorScheme;
      return Tooltip(
        message: label,
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: selected
                ? colors.primary
                : colors.onSurfaceVariant,
            iconSize: 22,
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              icon,
              const SizedBox(height: 2),
              Text(caption, style: _captionStyle, maxLines: 1, softWrap: false),
            ],
          ),
        ),
      );
    }

    final detail = view.detail;
    final selectionKey = ValueKey((detail.summary.id, state.loaded));
    final likes = compactCount(detail.likeCount ?? detail.summary.likeCount);
    final coins = compactCount(detail.coinCount);
    final coinUncertain = state.uncertain.contains('coin');
    final favorites = compactCount(detail.favoriteCount);
    return SizedBox(
      height: heightFor(context),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            action(
              InteractionIcon(
                InteractionGlyph.like,
                key: selectionKey,
                selected: state.interaction.liked,
              ),
              state.interaction.liked ? '已点赞' : '点赞 $likes',
              likes,
              enabled(needsState: true)
                  ? () => owner._invoke(ShortcutAction.likeVideo)
                  : null,
              selected: state.interaction.liked,
            ),
            action(
              InteractionIcon(
                InteractionGlyph.coin,
                key: selectionKey,
                selected: state.interaction.coins > 0,
              ),
              coinUncertain
                  ? '核对投币状态'
                  : state.interaction.coins > 0
                  ? '已投 ${state.interaction.coins} 枚'
                  : '投币 $coins',
              coinUncertain ? '核对' : coins,
              enabled(needsState: true)
                  ? () => owner._invoke(ShortcutAction.coinVideo)
                  : null,
              selected: state.interaction.coins > 0,
            ),
            action(
              InteractionIcon(
                InteractionGlyph.favorite,
                key: selectionKey,
                selected: state.interaction.favorited,
              ),
              state.interaction.favorited ? '已收藏' : '收藏 $favorites',
              favorites,
              enabled()
                  ? () => owner._invoke(ShortcutAction.favoriteVideo)
                  : null,
              selected: state.interaction.favorited,
            ),
            action(
              const InteractionIcon(InteractionGlyph.share),
              '分享',
              compactCount(detail.shareCount),
              () => owner._invoke(ShortcutAction.shareVideo),
            ),
            action(
              const InteractionIcon(InteractionGlyph.external),
              '官方页面',
              '官网',
              owner._openOfficial,
            ),
            if (onDownload != null)
              action(
                const InteractionIcon(InteractionGlyph.download),
                '下载视频',
                '下载',
                onDownload,
              ),
            if (state.message case final String message when !state.busy)
              Tooltip(
                message: message,
                child: Icon(
                  state.uncertain.isNotEmpty
                      ? Icons.warning_amber_rounded
                      : Icons.info_outline,
                  size: 18,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class FeaturedVideoActions extends StatelessWidget {
  const FeaturedVideoActions({
    super.key,
    required this.backgroundColor,
    required this.onShowComments,
    required this.horizontal,
  });

  final Color backgroundColor;
  final VoidCallback onShowComments;
  final bool horizontal;

  static const width = 56.0;
  static const _horizontalButtonWidth = 48.0;
  static const _countedActions = 5;
  static const horizontalWidth = _horizontalButtonWidth * (_countedActions + 1);
  static const _menuHeight = 44.0;

  static double verticalHeight(BuildContext context) =>
      actionHeight(context) * _countedActions + _menuHeight;

  static double actionHeight(BuildContext context) =>
      (34 + MediaQuery.textScalerOf(context).scale(11)).clamp(
        48,
        double.infinity,
      );

  @override
  Widget build(BuildContext context) {
    final view = context
        .dependOnInheritedWidgetOfExactType<_VideoActionsView>();
    if (view == null) return const SizedBox.shrink();
    final interaction = view.state.interaction;
    final coinUncertain = view.state.uncertain.contains('coin');
    final detail = view.detail;
    final selectionKey = ValueKey((detail.summary.id, view.state.loaded));
    final owner = view.owner;
    final height = actionHeight(context);
    final buttonWidth = horizontal ? _horizontalButtonWidth : width;

    VoidCallback? onAction(ShortcutAction action, {bool needsState = false}) =>
        owner._enabled(view.state, needsState: needsState)
        ? () => owner._invoke(action)
        : null;

    Widget action({
      required Widget icon,
      required String label,
      required int? count,
      required VoidCallback? onPressed,
      String? caption,
      bool selected = false,
    }) => SizedBox(
      width: buttonWidth,
      height: height,
      child: Semantics(
        label: label,
        selected: selected ? true : null,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              foregroundColor: selected
                  ? const Color(0xffff81a9)
                  : Colors.white,
              disabledForegroundColor: Colors.white60,
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconTheme.merge(
                  data: const IconThemeData(size: 24),
                  child: icon,
                ),
                const SizedBox(height: 2),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      caption ?? compactCount(count),
                      style: const TextStyle(fontSize: 11, height: 1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final buttons = Flex(
      direction: horizontal ? Axis.horizontal : Axis.vertical,
      mainAxisSize: MainAxisSize.min,
      children: [
        action(
          icon: InteractionIcon(
            InteractionGlyph.like,
            key: selectionKey,
            selected: interaction.liked,
          ),
          label: interaction.liked ? '已点赞' : '点赞',
          count: detail.likeCount ?? detail.summary.likeCount,
          onPressed: onAction(ShortcutAction.likeVideo, needsState: true),
          selected: interaction.liked,
        ),
        action(
          icon: InteractionIcon(
            InteractionGlyph.coin,
            key: selectionKey,
            selected: interaction.coins > 0,
          ),
          label: coinUncertain
              ? '核对投币状态'
              : interaction.coins > 0
              ? '已投 ${interaction.coins} 枚'
              : '投币',
          count: detail.coinCount,
          caption: coinUncertain ? '核对' : null,
          onPressed: onAction(ShortcutAction.coinVideo, needsState: true),
          selected: interaction.coins > 0,
        ),
        action(
          icon: InteractionIcon(
            InteractionGlyph.favorite,
            key: selectionKey,
            selected: interaction.favorited,
          ),
          label: interaction.favorited ? '已收藏' : '收藏',
          count: detail.favoriteCount,
          onPressed: onAction(ShortcutAction.favoriteVideo),
          selected: interaction.favorited,
        ),
        action(
          icon: const InteractionIcon(InteractionGlyph.comment),
          label: '评论',
          count: detail.replyCount,
          onPressed: onShowComments,
        ),
        action(
          icon: const InteractionIcon(InteractionGlyph.share),
          label: '分享',
          count: detail.shareCount,
          onPressed: () => owner._invoke(ShortcutAction.shareVideo),
        ),
        SizedBox(
          key: owner._featuredMenuKey,
          width: buttonWidth,
          height: horizontal ? height : _menuHeight,
          child: const VideoActionsBar(
            menuOnly: true,
            menuIconColor: Colors.white,
          ),
        ),
      ],
    );
    return Material(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(18),
      child: horizontal
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: buttons,
            )
          : buttons,
    );
  }
}

class _FavoriteDialog extends StatefulWidget {
  const _FavoriteDialog({required this.folders});
  final List<FavoriteFolder> folders;
  @override
  State<_FavoriteDialog> createState() => _FavoriteDialogState();
}

class _FavoriteDialogState extends State<_FavoriteDialog> {
  late final Set<String> _selected;

  @override
  void initState() {
    super.initState();
    final alreadySaved = widget.folders.any((folder) => folder.containsVideo);
    _selected = {
      for (final folder in widget.folders)
        if (alreadySaved ? folder.containsVideo : folder.isDefault) folder.id,
    };
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('收藏到'),
    content: SizedBox(
      width: 360,
      child: widget.folders.isEmpty
          ? const Text('还没有收藏夹，请先在哔哩哔哩创建收藏夹。')
          : ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final folder in widget.folders)
                    CheckboxListTile(
                      title: Text(folder.title),
                      value: _selected.contains(folder.id),
                      onChanged: (value) => setState(
                        () => value == true
                            ? _selected.add(folder.id)
                            : _selected.remove(folder.id),
                      ),
                    ),
                ],
              ),
            ),
    ),
    actions: [
      TextButton(
        autofocus: TelevisionScope.active(context),
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: widget.folders.isEmpty
            ? null
            : () => Navigator.pop(context, _selected),
        child: const Text('保存'),
      ),
    ],
  );
}
