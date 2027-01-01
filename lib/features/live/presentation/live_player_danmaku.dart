import 'dart:async';

import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/presentation/workspace_activity.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../domain/keyword_index.dart';
import '../../settings/domain/app_settings.dart';
import '../application/live_controller.dart';
import '../domain/live_chat_repository.dart';
import '../domain/live_room.dart';

/// Keeps the requested room ID's controller when the API resolves a short ID.
final class LiveDanmakuRoomScope extends InheritedWidget {
  const LiveDanmakuRoomScope({
    super.key,
    required this.requestedId,
    required super.child,
  });
  final RoomId requestedId;
  static RoomId? requestedIdOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<LiveDanmakuRoomScope>()
      ?.requestedId;
  @override
  bool updateShouldNotify(LiveDanmakuRoomScope oldWidget) =>
      requestedId != oldWidget.requestedId;
}

/// Subscribes only to newly received chat; HTTP history is never replayed.
final class LivePlayerDanmaku extends ConsumerStatefulWidget {
  const LivePlayerDanmaku({
    super.key,
    required this.roomId,
    required this.settings,
    this.streamGeneration = 0,
    required this.builder,
  });
  final RoomId roomId;
  final AppSettings settings;
  final int streamGeneration;

  /// Builds the player around a shared overlay. Keep this owner above the
  /// player's inline/fullscreen views so their replacement preserves arrivals.
  final Widget Function(BuildContext context, Widget overlay) builder;
  @override
  ConsumerState<LivePlayerDanmaku> createState() => _LivePlayerDanmakuState();
}

final class _LivePlayerDanmakuState extends ConsumerState<LivePlayerDanmaku>
    with WidgetsBindingObserver {
  final Stopwatch _clock = Stopwatch()..start();
  late final LiveDanmakuController _danmaku;
  KeywordIndex? _blockedWords;
  StreamSubscription<List<LiveChatMessage>>? _messages;
  LiveController? _liveController;
  bool _foreground = true;
  bool _economy = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = _isForeground(WidgetsBinding.instance.lifecycleState);
    _danmaku = LiveDanmakuController(monotonicNow: () => _clock.elapsed);
    _compileBlockedWords();
  }

  void _compileBlockedWords() {
    _blockedWords = KeywordIndex.compile(
      widget.settings.danmakuBlockedWords,
      caseSensitive: true,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _economy = TelevisionScope.maybeOf(context)?.economy == true;
    _configure();
  }

  void _configure() => _danmaku.configure(
    area: widget.settings.danmakuArea,
    speed: widget.settings.danmakuSpeed,
    maxPerSecond: widget.settings.danmakuMaxPerSecond,
    topInset: widget.settings.danmakuTopMargin,
    lineSpacing: widget.settings.danmakuLineSpacing,
    offset: widget.settings.danmakuOffset,
    mergeDuplicates: widget.settings.danmakuMergeDuplicates,
    maxOnScreen: _economy
        ? TelevisionScope.economyDanmakuLimit(
            widget.settings.danmakuMaxOnScreen,
          )
        : widget.settings.danmakuMaxOnScreen,
    textStyle: DanmakuTextStyle(
      fontFamily: widget.settings.danmakuFontFamily,
      bold: widget.settings.danmakuBold,
      effect: switch (widget.settings.danmakuStyle) {
        DanmakuStylePreference.shadow => DanmakuTextEffect.shadow,
        DanmakuStylePreference.stroke => DanmakuTextEffect.stroke,
        DanmakuStylePreference.plain => DanmakuTextEffect.plain,
      },
    ),
  );
  static bool _isForeground(AppLifecycleState? state) =>
      state != AppLifecycleState.hidden &&
      state != AppLifecycleState.paused &&
      state != AppLifecycleState.detached;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    setState(() => _foreground = _isForeground(state));
    if (!_foreground) _danmaku.setEnabled(false);
  }

  @override
  void didUpdateWidget(covariant LivePlayerDanmaku oldWidget) {
    super.didUpdateWidget(oldWidget);
    _configure();
    final wordsChanged = !listEquals(
      oldWidget.settings.danmakuBlockedWords,
      widget.settings.danmakuBlockedWords,
    );
    if (wordsChanged) _compileBlockedWords();
    if (oldWidget.streamGeneration != widget.streamGeneration ||
        oldWidget.settings.danmakuBlockColored !=
            widget.settings.danmakuBlockColored ||
        oldWidget.settings.danmakuScrollEnabled !=
            widget.settings.danmakuScrollEnabled ||
        oldWidget.settings.danmakuTopEnabled !=
            widget.settings.danmakuTopEnabled ||
        oldWidget.settings.danmakuBottomEnabled !=
            widget.settings.danmakuBottomEnabled ||
        oldWidget.settings.danmakuFontScale !=
            widget.settings.danmakuFontScale ||
        wordsChanged) {
      _danmaku.clear();
    }
    if (oldWidget.roomId != widget.roomId) {
      _danmaku.clear();
      _liveController = null;
    }
  }

  void _receive(List<LiveChatMessage> batch) {
    final settings = widget.settings;
    _danmaku.add(
      batch
          .where(
            (message) =>
                (!settings.danmakuBlockColored ||
                    (message.color & 0xffffff) == 0xffffff) &&
                _blockedWords?.matches(message.text) != true,
          )
          .map((message) {
            final mode = switch (message.mode) {
              4 => DanmakuMode.bottom,
              5 => DanmakuMode.top,
              _ => DanmakuMode.scroll,
            };
            return LiveDanmakuEvent(
              id: message.deduplicationKey,
              text: message.text,
              mode: mode,
              color: Color(message.color),
              fontSize: message.fontSize * settings.danmakuFontScale,
            );
          })
          .where(
            (event) => switch (event.mode) {
              DanmakuMode.scroll => settings.danmakuScrollEnabled,
              DanmakuMode.top => settings.danmakuTopEnabled,
              DanmakuMode.bottom => settings.danmakuBottomEnabled,
            },
          ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_messages?.cancel());
    _danmaku.dispose();
    _clock.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final providerId =
        LiveDanmakuRoomScope.requestedIdOf(context) ?? widget.roomId;
    ref.listen(liveControllerProvider(providerId), (previous, next) {
      if ((previous?.room != null && next.room == null) ||
          (next.loading && !(previous?.loading ?? false)) ||
          next.connectionPhase == LiveConnectionPhase.closed) {
        _danmaku.clear();
      }
    });
    final controller = ref.watch(liveControllerProvider(providerId).notifier);
    if (!identical(controller, _liveController)) {
      unawaited(_messages?.cancel());
      _liveController = controller;
      _messages = controller.receivedDanmaku.listen(_receive);
    }
    _danmaku.setEnabled(
      _foreground &&
          WorkspaceActivity.isActive(context) &&
          widget.settings.danmakuEnabled,
    );
    return widget.builder(context, LiveDanmakuOverlay(controller: _danmaku));
  }
}
