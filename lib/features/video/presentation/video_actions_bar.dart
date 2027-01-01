import 'dart:async';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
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
import '../../../shared/application/clipboard_link_controller.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/favorite_folder_edit_dialog.dart';
import '../../../shared/ui/recommendation_playback_scope.dart';
import '../../../shared/ui/interaction_icon.dart';
import '../../../shared/ui/player_controls_menu_scope.dart';
import '../../../shared/ui/video_card.dart';
import '../../settings/application/settings_controller.dart';
import '../../playback/application/playback_session.dart';
import '../application/video_actions_controller.dart';
import '../domain/video_actions_repository.dart';
import '../domain/video_share.dart';
import 'video_feedback_dialog.dart';
import 'video_share_dialog.dart';

typedef FeaturedVideoFeedback = ({
  VideoSummary item,
  RecommendationFeedback? card,
  String fromSpmid,
  VoidCallback onRejected,
});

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
    this.part,
    this.active = true,
    this.featuredFeedback,
  });
  final VideoDetail detail;
  final VideoPart? part;
  final VoidCallback onLogin;
  final Widget child;
  final bool active;
  final FeaturedVideoFeedback? featuredFeedback;

  static ({String label, VoidCallback? onTap})? feedbackActionOf(
    BuildContext context,
  ) {
    final view = context
        .dependOnInheritedWidgetOfExactType<_VideoActionsView>();
    if (view == null || view.owner._target == null) return null;
    final rejected = view.state.rejected;
    return (
      label: rejected == null ? '不感兴趣' : '撤销不感兴趣',
      onTap: view.owner._enabled(view.state)
          ? view.owner._feedbackAction(rejected)
          : null,
    );
  }

  @override
  ConsumerState<VideoActionsScope> createState() => _VideoActionsScopeState();
}

class _VideoActionsScopeState extends ConsumerState<VideoActionsScope>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  // A pointer and a shortcut must never complete each other's hold.
  ({Object source, VideoActionsState state, bool Function() current})? _hold;
  Timer? _keyDelay;
  late final _tripleProgress = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
    // Reduced motion must never shorten a gesture that spends coins.
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _active = false;
  // Keep the popup button mounted when featured actions change orientation.
  late final _featuredMenuKey = GlobalKey();
  ValueChanged<bool>? _onMenuChanged;
  Object? _interaction;
  RequestCancellation? _coinLifetime;
  RequestCancellation? _feedbackLifetime;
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
        oldWidget.part?.playbackKey != widget.part?.playbackKey ||
        oldWidget.detail.aid != widget.detail.aid ||
        !identical(
          oldWidget.featuredFeedback?.item,
          widget.featuredFeedback?.item,
        )) {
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
    _cancelHold();
    _revision++;
    _interaction = null;
    _coinLifetime?.cancel();
    _coinLifetime = null;
    _feedbackLifetime?.cancel();
    _feedbackLifetime = null;
  }

  @override
  void dispose() {
    _cancelHold();
    _closeMenu();
    _coinLifetime?.cancel();
    _feedbackLifetime?.cancel();
    _tripleProgress.dispose();
    super.dispose();
  }

  void _openMenu() {
    _cancelHold();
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

  VoidCallback _feedbackAction(RecommendationFeedback? rejected) {
    final revision = _revision;
    final epoch = ref.read(sessionEpochProvider);
    final startedAt = epoch();
    final attribution = RecommendationPlaybackScope.of(context);
    return () async {
      if (!mounted ||
          !_active ||
          revision != _revision ||
          epoch() != startedAt) {
        return;
      }
      final target = _target;
      if (target == null) return;
      final provider = videoActionsControllerProvider(target);
      final state = ref.read(provider);
      if (!_enabled(state) || state.rejected != rejected) return;
      if (!state.signedIn) {
        widget.onLogin();
        return;
      }
      final controller = ref.read(provider.notifier);
      final current = _currentOperation();
      final lifetime = _feedbackLifetime = RequestCancellation();
      try {
        await _withInteraction(() async {
          final featured = widget.featuredFeedback;
          final detail = widget.detail;
          final origin =
              attribution?.matches(target.id.value, startedAt) == true
              ? attribution
              : null;
          final undo = rejected != null;
          final feedback =
              rejected ??
              await showAppDialog<RecommendationFeedback>(
                context: context,
                builder: (_) => VideoFeedbackDialog(
                  author: detail.summary.author,
                  load: () async {
                    if (!current() || lifetime.isCancelled) {
                      throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
                    }
                    return controller.feedbackOptions(
                      ownerMid:
                          detail.authorMid ??
                          detail.summary.authorId?.value ??
                          '0',
                      trackId: origin?.trackId ?? '',
                      card: featured?.card,
                      story: featured != null,
                      fromSpmid: featured?.fromSpmid ?? origin?.fromSpmid ?? '',
                      cancellation: lifetime,
                    );
                  },
                ),
              );
          if (feedback == null || !current() || lifetime.isCancelled) return;
          final done = await controller.submitFeedback(
            feedback,
            undo: undo,
            lifetime: lifetime,
          );
          if (!current()) return;
          if (done) {
            if (undo) {
              _notice('已撤销反馈');
            } else {
              final reason = feedback.selectedReason;
              final message =
                  reason?.kind == RecommendationFeedbackReasonKind.feedback
                  ? '已提交内容反馈'
                  : '已反馈，${VideoCardFeedback.messageFor(feedback.target)}';
              _notice(reason?.toast ?? message);
              featured?.onRejected();
            }
          } else if (ref.read(provider).message case final message?) {
            _notice(message);
          }
        });
      } finally {
        lifetime.cancel();
        if (identical(_feedbackLifetime, lifetime)) _feedbackLifetime = null;
      }
    };
  }

  Future<void> _run(
    Future<bool> Function(VideoActionsController) action, {
    VoidCallback? onSuccess,
  }) async {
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
    final success = await action(controller);
    if (current()) {
      if (success && onSuccess != null) {
        onSuccess();
        return;
      }
      final message = ref.read(provider).message;
      if (message != null) _notice(message);
    }
  }

  Future<void> _coin({bool triple = false, bool confirm = false}) async {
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
    if (triple && state.interaction.hasTriple) {
      _notice('已完成三连');
      return;
    }
    if (!triple && available == 0) {
      _notice('已为这个视频投币');
      return;
    }
    if (confirm) {
      final accepted = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('一键三连'),
          content: Text(
            '为“${widget.detail.summary.title}”点赞、投币并收藏。${available > 0 ? '本次最多投入 $available 枚硬币。' : '已达到投币上限。'}',
          ),
          scrollable: true,
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认三连'),
            ),
          ],
        ),
      );
      if (accepted != true || !current()) return;
    }
    final count = triple ? null : await _chooseCoins(available);
    if (!current() || (!triple && count == null)) return;
    final lifetime = _coinLifetime = RequestCancellation();
    Future<VideoCoinCaptchaProof?> solveCaptcha(
      String gt,
      String challenge,
      RequestCancellation cancellation,
    ) async {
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
        throw const AppFailure(AppFailureKind.unknown, '无法加载投币安全验证，请稍后重试');
      }
    }

    try {
      await _run(
        (controller) => count == null
            ? controller.triple(
                limit: widget.detail.coinLimit,
                lifetime: lifetime,
                solveCaptcha: solveCaptcha,
              )
            : controller.coin(
                count,
                limit: widget.detail.coinLimit,
                lifetime: lifetime,
                solveCaptcha: solveCaptcha,
              ),
      );
    } finally {
      if (identical(_coinLifetime, lifetime)) _coinLifetime = null;
    }
  }

  Future<int?> _chooseCoins(int available) {
    return showAppDialog<int>(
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
  }

  Future<void> _favorite({required bool quick}) async {
    final target = _target;
    if (target == null) return;
    final provider = videoActionsControllerProvider(target);
    if (!ref.read(provider).signedIn) {
      widget.onLogin();
      return;
    }
    final current = _currentOperation();
    final List<FavoriteFolder> folders;
    try {
      folders = await ref.read(provider.notifier).folders();
    } catch (e) {
      if (current() &&
          (e is! AppFailure || e.kind != AppFailureKind.cancelled)) {
        _notice(e is AppFailure ? e.message : '收藏夹加载失败，请重试');
      }
      return;
    }
    if (!mounted ||
        !current() ||
        InputScope.of<Object>(context)?.routes.modal == true) {
      return;
    }
    final folder = folders.where((f) => f.isDefault).firstOrNull;
    if (!quick ||
        folder == null ||
        ref.read(provider).interaction.favorited ||
        folders.any((f) => f.containsVideo)) {
      return _chooseFavoriteFolders(folders);
    }

    void modify() {
      if (!current() ||
          !_enabled(ref.read(provider)) ||
          InputScope.of<Object>(context)?.routes.modal == true) {
        return;
      }
      // A fresh read may not yet reflect the acknowledged write.
      final saved = [
        for (final f in folders) f.id == folder.id ? f.withVideo() : f,
      ];
      _withInteraction(() => _chooseFavoriteFolders(saved));
    }

    await _run(
      (c) => c.favorite(folders, {folder.id}),
      onSuccess: () => showAppNotice(
        context,
        '已收藏到默认收藏夹',
        action: (label: '修改', onPressed: modify),
      ),
    );
  }

  Future<void> _chooseFavoriteFolders(List<FavoriteFolder> folders) async {
    final current = _currentOperation();
    final scope = ref.read(videoActionsRepositoryProvider).accountScope;
    final selected = await showAppDialog<Set<String>>(
      context: context,
      builder: (context) => _FavoriteDialog(
        folders: folders,
        onCreate: () async {
          if (!current()) return null;
          final created = await showFavoriteFolderEditor(context, scope: scope);
          if (created == null || !current()) return null;
          return FavoriteFolder(
            id: created.id,
            title: created.title,
            containsVideo: false,
          );
        },
      ),
    );
    if (selected != null && current()) {
      await _run((c) => c.favorite(folders, selected));
    }
  }

  VideoShare _shareTarget() {
    final session = ref.exists(playbackSessionProvider)
        ? ref.read(playbackSessionProvider)
        : null;
    final matches =
        session != null &&
        session.detail?.summary.id == widget.detail.summary.id &&
        (widget.part == null ||
            session.part?.playbackKey == widget.part?.playbackKey);
    return VideoShare(
      widget.detail,
      page: widget.part?.page ?? (matches ? session.part?.page : null) ?? 1,
      position: matches && !session.isResolving
          ? session.snapshots.value.position
          : Duration.zero,
    );
  }

  Future<void> _showShareOptions() async {
    if (!_active || _interaction != null) return;
    await _withInteraction(
      () => showVideoShareDialog(
        context,
        ref,
        _shareTarget(),
        onLogin: widget.onLogin,
        current: _currentOperation(),
      ),
    );
  }

  Future<CommandOutcome> _share() async {
    final revision = _revision;
    try {
      await ref
          .read(clipboardLinkControllerProvider)
          .copy(_shareTarget().link().toString());
    } on PlatformException {
      if (revision == _revision) _notice('无法复制视频链接');
      return CommandOutcome.failed;
    }
    if (revision == _revision) _notice('视频链接已复制');
    return CommandOutcome.completed;
  }

  Future<CommandOutcome> _invoke(
    ShortcutAction action, {
    bool quickFavorite = false,
  }) async {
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
    return _withInteraction(
      () => switch (action) {
        ShortcutAction.likeVideo => _run((c) => c.toggleLike()),
        ShortcutAction.coinVideo => _coin(),
        _ => _favorite(quick: quickFavorite),
      },
    );
  }

  bool _beginHold(Object source) {
    final target = _target;
    if (!_active || target == null || _hold != null) return false;
    final state = ref.read(videoActionsControllerProvider(target));
    if (!_enabled(state, needsState: true)) return false;
    _hold = (source: source, state: state, current: _currentOperation());
    WidgetsBinding.instance.addObserver(this);
    return true;
  }

  void _cancelHold([Object? source]) {
    if (_hold == null || (source != null && source != _hold?.source)) return;
    _hold = null;
    _keyDelay?.cancel();
    _keyDelay = null;
    WidgetsBinding.instance.removeObserver(this);
    if (!_tripleProgress.isDismissed) _tripleProgress.reset();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancelHold();
  }

  void _charge(Object source) {
    final hold = _hold;
    if (hold == null || hold.source != source || !hold.current()) return;
    final state = hold.state;
    if (!state.signedIn ||
        state.interaction.hasTriple ||
        state.uncertain.contains('coin')) {
      _triple();
      return;
    }
    if (_keyDelay != null) {
      // The action bar can be offscreen in fullscreen playback.
      _notice('继续按住一键三连，松开取消');
    } else {
      HapticFeedback.lightImpact();
    }
    _tripleProgress.forward(from: 0).then((_) {
      if (_hold == hold && hold.current()) _triple();
    });
  }

  FutureOr<CommandOutcome> _likeShortcut(InputStroke stroke) {
    if (stroke.device != InputDevice.keyboard) {
      return stroke.phase == InputPhase.down
          ? _invoke(ShortcutAction.likeVideo)
          : CommandOutcome.noOp;
    }
    final key = stroke.identity;
    if (stroke.phase == InputPhase.down) {
      if (!_beginHold(key)) return CommandOutcome.noOp;
      _keyDelay = Timer(kLongPressTimeout, () => _charge(key));
      return CommandOutcome.completed;
    }
    final hold = _hold;
    if (stroke.phase != InputPhase.up || hold == null || hold.source != key) {
      return CommandOutcome.noOp;
    }
    final tap = _keyDelay?.isActive == true && hold.current();
    _cancelHold(key);
    if (tap) return _invoke(ShortcutAction.likeVideo);
    if (hold.current()) _notice('已取消三连');
    return CommandOutcome.noOp;
  }

  void _triple({bool confirm = false}) {
    final target = _target;
    if (!_active || target == null) return;
    final state = ref.read(videoActionsControllerProvider(target));
    if (!_enabled(state, needsState: true)) return;
    _withInteraction(() => _coin(triple: true, confirm: confirm));
  }

  Future<CommandOutcome> _withInteraction(Future<void> Function() run) async {
    _cancelHold();
    final interaction = Object();
    setState(() => _interaction = interaction);
    try {
      await run();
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
    if (_hold != null && _hold?.state != state) _cancelHold();
    return CommandTargetScope<Object>(
      scope: CommandScope.page,
      onCancel: () {
        if (_keyDelay != null) _cancelHold();
      },
      active: _active,
      revision: () => _revision,
      commands: {
        if (target != null) ShortcutAction.likeVideo: _likeShortcut,
        for (final action in [
          if (target != null) ...[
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
        quickFavorite: ref.watch(
          settingsControllerProvider.select(
            (settings) => settings.value?.quickFavorite ?? false,
          ),
        ),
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
    required this.quickFavorite,
    required this.pending,
    required super.child,
  });
  final _VideoActionsScopeState owner;
  final VideoDetail detail;
  final VideoActionsState state;
  final bool quickFavorite;
  final bool pending;

  int? _adjust(int? total, int Function(VideoInteraction) count) {
    final initial = state.initialInteraction;
    if (total == null || initial == null) return total;
    final adjusted = total + count(state.interaction) - count(initial);
    return adjusted < 0 ? 0 : adjusted;
  }

  int? get likes => _adjust(
    detail.likeCount ?? detail.summary.likeCount,
    (s) => s.liked ? 1 : 0,
  );
  int? get coins => _adjust(detail.coinCount, (s) => s.coins);
  int? get favorites =>
      _adjust(detail.favoriteCount, (s) => s.favorited ? 1 : 0);

  VoidCallback? get onFavoriteTap => owner._enabled(state)
      ? () => owner._invoke(
          ShortcutAction.favoriteVideo,
          quickFavorite: quickFavorite,
        )
      : null;

  VoidCallback? get onFavoriteLongPress =>
      quickFavorite && owner._enabled(state)
      ? () => owner._invoke(ShortcutAction.favoriteVideo)
      : null;

  String likeLabel(String caption) {
    final label = state.interaction.liked ? '已点赞' : caption;
    return state.interaction.hasTriple ? label : '$label · 长按一键三连';
  }

  Widget icon(InteractionGlyph glyph, bool selected, {Color? progressColor}) {
    final progress = owner._tripleProgress;
    return AnimatedBuilder(
      animation: progress,
      child: InteractionIcon(
        glyph,
        key: ValueKey((detail.summary.id, state.loaded)),
        selected: selected,
      ),
      builder: (context, child) {
        final holding = progress.value > 0;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Transform.scale(scale: holding ? .88 : 1, child: child),
            if (holding)
              Positioned.fill(
                left: -1,
                top: -1,
                right: -1,
                bottom: -1,
                child: CircularProgressIndicator(
                  value: progress.value,
                  strokeWidth: 1.8,
                  strokeCap: StrokeCap.round,
                  color: progressColor ?? Theme.of(context).colorScheme.primary,
                  semanticsLabel: '一键三连',
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  bool updateShouldNotify(_VideoActionsView oldWidget) =>
      owner != oldWidget.owner ||
      detail != oldWidget.detail ||
      state != oldWidget.state ||
      quickFavorite != oldWidget.quickFavorite ||
      pending != oldWidget.pending;
}

/// Keep taps and focus activation on the button itself. Removing this button
/// during a layout change also ends the gesture that started on it.
class _TripleHold extends StatefulWidget {
  const _TripleHold({required this.owner, required this.child});
  final _VideoActionsScopeState owner;
  final Widget child;

  @override
  State<_TripleHold> createState() => _TripleHoldState();
}

class _TripleHoldState extends State<_TripleHold> {
  void _cancel() => widget.owner._cancelHold(this);

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    excludeFromSemantics: true,
    onLongPressDown: (_) => widget.owner._beginHold(this),
    onLongPress: () => widget.owner._charge(this),
    onLongPressMoveUpdate: (details) {
      final size = context.size;
      if (size == null || !size.contains(details.localPosition)) _cancel();
    },
    onLongPressEnd: (_) => _cancel(),
    onLongPressCancel: _cancel,
    child: widget.child,
  );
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
      final feedback = VideoActionsScope.feedbackActionOf(context);
      return PopupMenuButton<String>(
        tooltip: '更多',
        iconColor: menuIconColor,
        onOpened: owner._openMenu,
        onCanceled: owner._closeMenu,
        onSelected: (value) {
          owner._closeMenu();
          if (value == 'triple' &&
              owner._target?.id == view.detail.summary.id) {
            owner._triple(confirm: true);
          }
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
          PopupMenuItem(
            value: 'triple',
            enabled: enabled(needsState: true) && !state.interaction.hasTriple,
            child: Text(state.interaction.hasTriple ? '已完成三连' : '一键三连'),
          ),
          if (onOpenStory != null)
            const PopupMenuItem(value: 'story', child: Text('上下滑观看')),
          if (onDownload != null)
            const PopupMenuItem(value: 'download', child: Text('下载视频')),
          PopupMenuItem(
            value: 'watchLater',
            enabled: enabled() && !state.watchLaterAdded,
            child: Text(state.watchLaterAdded ? '已加入稍后再看' : '稍后再看'),
          ),
          if (feedback != null)
            PopupMenuItem(
              value: 'notInterested',
              enabled: feedback.onTap != null,
              onTap: feedback.onTap,
              child: Text(feedback.label),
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
      VoidCallback? onLongPress,
      bool selected = false,
      bool isLike = false,
    }) {
      final colors = Theme.of(context).colorScheme;
      return Tooltip(
        message: label,
        triggerMode: isLike || onLongPress != null
            ? TooltipTriggerMode.manual
            : null,
        child: TextButton(
          onPressed: onTap,
          onLongPress: onLongPress,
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
    final likes = compactCount(view.likes);
    final coins = compactCount(view.coins);
    final coinUncertain = state.uncertain.contains('coin');
    final favorites = compactCount(view.favorites);
    return SizedBox(
      height: heightFor(context),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _TripleHold(
              owner: owner,
              child: action(
                view.icon(InteractionGlyph.like, state.interaction.liked),
                view.likeLabel('点赞 $likes'),
                likes,
                enabled(needsState: true)
                    ? () => owner._invoke(ShortcutAction.likeVideo)
                    : null,
                selected: state.interaction.liked,
                isLike: true,
              ),
            ),
            action(
              view.icon(InteractionGlyph.coin, state.interaction.coins > 0),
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
              view.icon(InteractionGlyph.favorite, state.interaction.favorited),
              state.interaction.favorited ? '已收藏' : '收藏 $favorites',
              favorites,
              view.onFavoriteTap,
              onLongPress: view.onFavoriteLongPress,
              selected: state.interaction.favorited,
            ),
            action(
              const InteractionIcon(InteractionGlyph.share),
              '分享',
              compactCount(detail.shareCount),
              owner._showShareOptions,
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
      VoidCallback? onLongPress,
      String? caption,
      bool selected = false,
      bool isLike = false,
    }) => SizedBox(
      width: buttonWidth,
      height: height,
      child: Semantics(
        label: label,
        selected: selected ? true : null,
        child: Tooltip(
          message: label,
          triggerMode: isLike || onLongPress != null
              ? TooltipTriggerMode.manual
              : null,
          excludeFromSemantics: true,
          child: TextButton(
            onPressed: onPressed,
            onLongPress: onLongPress,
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
        _TripleHold(
          owner: owner,
          child: action(
            icon: view.icon(
              InteractionGlyph.like,
              interaction.liked,
              progressColor: const Color(0xffff81a9),
            ),
            label: view.likeLabel('点赞'),
            count: view.likes,
            onPressed: onAction(ShortcutAction.likeVideo, needsState: true),
            selected: interaction.liked,
            isLike: true,
          ),
        ),
        action(
          icon: view.icon(
            InteractionGlyph.coin,
            interaction.coins > 0,
            progressColor: const Color(0xffff81a9),
          ),
          label: coinUncertain
              ? '核对投币状态'
              : interaction.coins > 0
              ? '已投 ${interaction.coins} 枚'
              : '投币',
          count: view.coins,
          caption: coinUncertain ? '核对' : null,
          onPressed: onAction(ShortcutAction.coinVideo, needsState: true),
          selected: interaction.coins > 0,
        ),
        action(
          icon: view.icon(
            InteractionGlyph.favorite,
            interaction.favorited,
            progressColor: const Color(0xffff81a9),
          ),
          label: interaction.favorited ? '已收藏' : '收藏',
          count: view.favorites,
          onPressed: view.onFavoriteTap,
          onLongPress: view.onFavoriteLongPress,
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
          onPressed: owner._showShareOptions,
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
  const _FavoriteDialog({required this.folders, required this.onCreate});
  final List<FavoriteFolder> folders;
  final Future<FavoriteFolder?> Function() onCreate;
  @override
  State<_FavoriteDialog> createState() => _FavoriteDialogState();
}

class _FavoriteDialogState extends State<_FavoriteDialog> {
  static const _minColumnWidth = 280.0;
  static const _preferredColumnWidth = 360.0;

  final _scroll = ScrollController();
  late final List<FavoriteFolder> _folders;
  late final Set<String> _selected;

  @override
  void initState() {
    super.initState();
    _folders = widget.folders.toList();
    final alreadySaved = _folders.any((folder) => folder.containsVideo);
    _selected = {
      for (final folder in _folders)
        if (alreadySaved ? folder.containsVideo : folder.isDefault) folder.id,
    };
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _createFolder() async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final folder = await widget.onCreate();
    if (!mounted || folder == null) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _folders.insert(0, folder);
      _selected.add(folder.id);
    });
  }

  Widget _folderTile(FavoriteFolder folder) => CheckboxListTile(
    key: ValueKey(folder.id),
    title: Text(folder.title),
    value: _selected.contains(folder.id),
    onChanged: (value) => setState(
      () => value == true
          ? _selected.add(folder.id)
          : _selected.remove(folder.id),
    ),
  );

  Widget _folderList(BuildContext context, BoxConstraints constraints) {
    final twoColumns = constraints.maxWidth >= 2 * _minColumnWidth;
    final rows = twoColumns ? (_folders.length + 1) ~/ 2 : _folders.length;
    return ListView.builder(
      controller: _scroll,
      shrinkWrap: true,
      itemCount: rows,
      itemBuilder: (context, index) {
        if (!twoColumns) return _folderTile(_folders[index]);
        // Fill the left column first and scroll both columns as one list.
        final right = index + rows;
        return Row(
          children: [
            Expanded(child: _folderTile(_folders[index])),
            if (right < _folders.length)
              Expanded(child: _folderTile(_folders[right]))
            else
              const Spacer(),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('收藏到'),
        TextButton.icon(
          onPressed: _createFolder,
          icon: const Icon(Icons.add),
          label: const Text('新建收藏夹'),
        ),
      ],
    ),
    content: SizedBox(
      width: _preferredColumnWidth * (_folders.length > 1 ? 2 : 1),
      child: _folders.isEmpty
          ? const Text('还没有收藏夹，请先新建收藏夹。')
          : ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: LayoutBuilder(builder: _folderList),
            ),
    ),
    actions: [
      TextButton(
        autofocus: TelevisionScope.active(context),
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _folders.isEmpty
            ? null
            : () => Navigator.pop(context, _selected),
        child: const Text('保存'),
      ),
    ],
  );
}
