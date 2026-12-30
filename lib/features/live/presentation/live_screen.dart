import '../../../core/presentation/motion_preferences.dart';

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../../../core/presentation/television_playback_scope.dart';
import '../../../shared/ui/app_transitions.dart';
import '../../../shared/ui/television_playback_layout.dart';
import '../../../shared/ui/user_follow_button.dart';

import 'package:material_ui/material_ui.dart';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/presentation/workspace_activity.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../../../domain/user.dart';
import '../../../shared/ui/playback_disclosure.dart';
import '../../../shared/ui/playback_navigation.dart';
import '../../../shared/ui/playback_sidebar_toggle.dart';
import '../../../shared/ui/playback_split_layout.dart';
import '../../../shared/ui/playback_layout_builder.dart';
import '../../../shared/ui/playback_info_tabs.dart';
import '../../../shared/ui/responsive_layout_scope.dart';
import '../../../shared/ui/smooth_scroll_behavior.dart';
import '../../../shared/ui/state_view.dart';
import '../../settings/application/settings_controller.dart';
import '../application/live_controller.dart';
import '../domain/live_chat_repository.dart';
import '../domain/live_room.dart';
import '../domain/live_chat_content.dart';
import 'live_super_chat_card.dart';
import 'live_player_danmaku.dart';
import 'live_chat_bubble.dart';
import 'live_room_header.dart';

typedef LivePlayerBuilder = Widget Function(
  BuildContext context,
  RoomId playbackId,
  LiveRoom? room,
);
typedef LiveComposerBuilder = Widget Function(
  BuildContext context,
  RoomId requestedId, {
  required bool compact,
});

class LiveScreen extends ConsumerStatefulWidget {
  const LiveScreen({
    super.key,
    required this.roomId,
    required this.playerBuilder,
    this.autoCollapseSidebar = false,
    this.onTitleAvailable,
    this.onOpenUser,
    this.onLogin,
    this.composerBuilder,
  });

  final String roomId;
  final bool autoCollapseSidebar;
  final LivePlayerBuilder playerBuilder;
  final LiveComposerBuilder? composerBuilder;
  final ValueChanged<String>? onTitleAvailable;
  final ValueChanged<UserId>? onOpenUser;
  final VoidCallback? onLogin;

  @override
  ConsumerState<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends ConsumerState<LiveScreen>
    with WidgetsBindingObserver {
  // Keep the same player element when the sidebar is resized or hidden.
  final GlobalKey _playerKey = GlobalKey(debugLabel: 'live-player');
  final _history = FocusNode(debugLabel: 'TV chat history');
  bool? _televisionInfo;
  late final _chatScroll = _listScroll(0);
  late final _scScroll = _listScroll(1);
  final _scBubbleScroll = ScrollController();
  List<LiveSuperChatMessage>? _scWindow;
  LiveController? _controller;
  bool? _lastActive;
  bool? _infoVisibilityOverride;
  bool _wide = false;
  int _tab = 0;
  String? _selectedSuperChatId;
  String? _chatStatusAfterMessageKey;
  String? _displayedChatStatusAfterMessageKey;
  LiveConnectionPhase _displayedChatConnectionPhase = LiveConnectionPhase.idle;
  LiveRoom? _playerRoom;
  String? _playerRequestedId;
  late RoomId _playbackId;
  LivePlayerBuilder? _playerBuilder;
  late Widget _playerWidget;
  final _chatContent = LiveChatContentCache();
  final _chatRows =
      <
        String,
        ({
          LiveChatMessage message,
          ValueChanged<UserId>? onOpenUser,
          Widget widget,
        })
      >{};
  List<LiveChatMessage>? _indexedMessages;
  final _messageIndices = <String, int>{};
  int _firstMessageIndex = 0;

  bool get _infoVisible =>
      _televisionInfo ?? _infoVisibilityOverride ?? !widget.autoCollapseSidebar;

  bool get _foreground => !const {
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.detached,
  }.contains(WidgetsBinding.instance.lifecycleState);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant LiveScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.roomId != widget.roomId) {
      _tab = 0;
      _selectedSuperChatId = null;
      _chatScroll.reset();
      _scScroll.reset();
      _scWindow = null;
      _chatStatusAfterMessageKey = null;
      _indexedMessages = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Closing a tab unmounts this view during the widget build. A retained
    // controller must stop after that build; disposed providers already cancel.
    final controller = _controller;
    Future<void>.microtask(() {
      if (controller?.isMounted ?? false) controller?.setActive(false);
    });
    _history.dispose();
    _chatScroll.controller.dispose();
    _scScroll.controller.dispose();
    _scBubbleScroll.dispose();
    super.dispose();
  }

  _LiveListScroll _listScroll(int tab) => _LiveListScroll(
    isVisible: () =>
        mounted && _tab == tab && _infoVisible && _lastActive == true,
    onResume: () => setState(() {}),
  );

  KeyEventResult _readHistory(FocusNode node, KeyEvent event) {
    if (!node.hasPrimaryFocus ||
        event is KeyUpEvent ||
        !_infoVisible ||
        _tab != 0 ||
        _lastActive != true ||
        !_chatScroll.controller.hasClients) {
      return KeyEventResult.ignored;
    }
    final position = _chatScroll.controller.position;
    final key = event.logicalKey;
    final up = key == LogicalKeyboardKey.arrowUp;
    final down = key == LogicalKeyboardKey.arrowDown;
    final latest =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.gameButtonA;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      if (event is KeyDownEvent) {
        node.focusInDirection(
          key == LogicalKeyboardKey.arrowLeft
              ? TraversalDirection.up
              : TraversalDirection.down,
        );
      }
      return KeyEventResult.handled;
    }
    if (!up && !down && !latest) return KeyEventResult.ignored;
    if ((up && position.extentBefore <= 1) ||
        (down && _chatScroll.following && position.extentAfter <= 1)) {
      return KeyEventResult.ignored;
    }
    final step = math.max(24.0, position.viewportDimension * .75);
    final target = (position.pixels + (up ? -step : step)).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    // Freeze the same bounded, keyed snapshot used for wheel and touch input.
    if (latest || (down && target >= position.maxScrollExtent - 1)) {
      _chatScroll.resume();
    } else {
      _chatScroll.pause();
      _chatScroll.jumpTo(target);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final id = RoomId(widget.roomId);
    if (!id.isValid) {
      return const StateView.empty(
        message: '直播间号无效',
        icon: Icons.live_tv_outlined,
        actionBuilder: PlaybackNavigation.placeholderActions,
      );
    }
    final page = ref.watch(
      liveControllerProvider(id)
          .select((state) => (room: state.room, message: state.roomMessage)),
    );
    ref.listen(liveControllerProvider(id), (previous, next) {
      if (next.room == null || next.superChats.isEmpty) {
        _scScroll.reset();
        _scWindow = null;
      }
      if (!identical(previous?.activeSuperChats, next.activeSuperChats) &&
          !next.activeSuperChats.any(
            (message) => message.id == _selectedSuperChatId,
          )) {
        _selectedSuperChatId = null;
      }
      if (next.room == null || next.messages.isEmpty) {
        _chatStatusAfterMessageKey = null;
        // Account/room reloads must also release the previous reading snapshot.
        _indexedMessages = null;
        _chatScroll.reset();
      } else if (previous?.connectionPhase != next.connectionPhase) {
        // Anchor before this update's new messages, including a batch that
        // contains both authentication success and the first live chats.
        _chatStatusAfterMessageKey =
            previous?.messages.lastOrNull?.deduplicationKey;
      }
    });
    final controller = ref.read(liveControllerProvider(id).notifier);
    final active = WorkspaceActivity.isActive(context) && _foreground;
    if (_controller != controller || _lastActive != active) {
      final previous = _controller;
      _controller = controller;
      _lastActive = active;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _controller != controller) return;
        if (previous != null && previous != controller && previous.isMounted) {
          previous.setActive(false);
        }
        controller.setActive(active);
      });
    }

    final room = page.room;
    if (room != null) widget.onTitleAvailable?.call(room.anchorName);

    // Keep the actual builder below the room scope so inherited dependencies
    // still rebuild it, while chat, audience and sidebar updates reuse its tree.
    if (!identical(_playerRoom, room) ||
        _playerRequestedId != widget.roomId ||
        _playerBuilder != widget.playerBuilder) {
      if (_playerRequestedId != widget.roomId) {
        _playbackId = room?.id ?? id;
      } else if (_playerRoom case final previous?
          when room != null && previous.id != room.id) {
        // A refresh can point the same short ID at a different canonical room.
        _playbackId = room.id;
      }
      _playerRoom = room;
      _playerRequestedId = widget.roomId;
      _playerBuilder = widget.playerBuilder;
      _playerWidget = _player(id, _playbackId, room);
    }
    final player = _playerWidget;
    final tv = TelevisionPlaybackScope.maybeOf(context);
    _televisionInfo = tv?.showingDetails;
    if (tv != null) {
      _wide = true;
      final anchor = room?.anchorId;
      final failure = page.message;
      void openChat() {
        if (!mounted || !WorkspaceActivity.isActive(context)) return;
        if (_tab != 0) setState(() => _tab = 0);
        if (!tv.showingDetails) tv.toggleDetails();
      }

      return TelevisionPlaybackLayout(
        scope: tv,
        detailsFocus: _tab == 0 ? _history : null,
        player: TelevisionPlaybackActions(
          blocked: tv.showingDetails,
          openChat: openChat,
          openAuthor:
              anchor != null && anchor.isValid && widget.onOpenUser != null
              ? () => widget.onOpenUser?.call(anchor)
              : null,
          // The player has its own URL resolver. A room metadata failure must
          // leave its surface mounted while the viewer retries from details.
          child: room?.isLive == false
              ? ColoredBox(
                  color: Colors.black,
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            page.message ?? '主播尚未开播',
                            style: const TextStyle(color: Colors.white),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            children: [
                              FilledButton(
                                autofocus: true,
                                onPressed: controller.load,
                                child: const Text('刷新直播间'),
                              ),
                              FilledButton(
                                onPressed: openChat,
                                child: const Text('房间资料与聊天'),
                              ),
                              FilledButton(
                                onPressed: tv.openPanel,
                                child: const Text('工作区'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : player,
        ),
        info: Builder(
          builder: (context) => room != null
              ? _sidebar(context, room, controller)
              : failure != null
              ? StateView.error(message: failure, onAction: controller.load)
              : const StateView.loading(message: '正在加载直播间…'),
        ),
      );
    }
    return PlaybackLayoutBuilder(
      builder: (context, constraints, listening) {
        final layout = ResponsiveLayoutScope.of(context);
        final wide = constraints.maxWidth >= layout.playbackSideBySideWidth;
        final sidebarWidth = PlaybackSplitLayout.sidebarWidthFor(
          constraints.maxWidth,
          layout.playbackSidebarWidth,
        );
        _wide = wide;
        return PlaybackLayoutSnapshot(
          builder: (context, dimensions, _) => PlaybackSplitLayout(
            page: PlaybackSplitPage.live,
            enabled: wide && !listening,
            showInfo: _infoVisible,
            dimensions: room?.isLive == false ? null : dimensions,
            contentKey: id,
            summaryIdentity: room ?? id,
            infoWidth: sidebarWidth,
            summaryBuilder: room == null
                ? null
                : (context, {required measuring}) => LiveRoomHeader(
                    room: room,
                    requestedId: id,
                    compact: false,
                    belowPlayer: true,
                    onOpenUser: widget.onOpenUser,
                  ),
            builder: (context, maxSummaryHeight, bottomSummary) {
              final showInfo = _infoVisible;
              final playerWidth = showInfo && wide
                  ? math.max(0.0, constraints.maxWidth - sidebarWidth)
                  : constraints.maxWidth;
              final compactAreaHeight = math.min(
                constraints.maxWidth * 9 / 16,
                constraints.maxHeight * 0.55,
              );
              final infoHeight = wide
                  ? constraints.maxHeight
                  : math.max(0.0, constraints.maxHeight - compactAreaHeight);
              final animateInfo =
                  !wide && active && !shouldReduceMotion(context);
              final target = showInfo ? 1.0 : 0.0;
              final playerColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: PlaybackInfoScope.player(
                      wide: wide,
                      showInfo: showInfo,
                      tooltip: showInfo ? '收起直播信息' : '展开直播信息',
                      onToggle: () => setState(
                        () => _infoVisibilityOverride = !_infoVisible,
                      ),
                      player: MediaQuery.removePadding(
                        context: context,
                        removeBottom:
                            showInfo && (!wide || bottomSummary != null),
                        child: player,
                      ),
                    ),
                  ),
                  if (bottomSummary != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxSummaryHeight),
                      child: bottomSummary,
                    ),
                ],
              );
              return TweenAnimationBuilder<double>(
                tween: Tween(end: target),
                duration: animateInfo
                    ? playbackDisclosureDuration
                    : Duration.zero,
                curve: playbackDisclosureCurve,
                child: ExcludeFocus(
                  excluding: !showInfo,
                  child: ExcludeSemantics(
                    excluding: !showInfo,
                    child: IgnorePointer(
                      ignoring: !showInfo,
                      child: Builder(
                        builder: (context) => room != null
                            ? _sidebar(context, room, controller)
                            : switch (page.message) {
                                final message? => StateView.error(
                                  message: message,
                                  onAction: controller.load,
                                  actionBuilder:
                                      PlaybackNavigation.placeholderActions,
                                ),
                                null => const StateView.loading(
                                  message: '正在加载直播间…',
                                ),
                              },
                      ),
                    ),
                  ),
                ),
                builder: (context, progress, info) {
                  final fraction = animateInfo ? progress : target;
                  final playerHeight = wide
                      ? constraints.maxHeight
                      : compactAreaHeight + infoHeight * (1 - fraction);
                  return Stack(
                    children: [
                      Positioned(
                        left: 0,
                        top: 0,
                        width: playerWidth,
                        height: playerHeight,
                        child: playerColumn,
                      ),
                      Positioned(
                        right: 0,
                        top: wide ? 0 : playerHeight,
                        width: wide ? sidebarWidth : constraints.maxWidth,
                        // The page clips the moving panel while its chat
                        // viewport keeps the same height and scroll extent.
                        height: infoHeight,
                        child: Offstage(
                          offstage: !showInfo && fraction == 0,
                          child: ContentTransition(
                            identity: showInfo,
                            animateChange: showInfo && wide,
                            motion: ContentMotion.sidebar,
                            child: Opacity(opacity: fraction, child: info),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        );
      },
    );
  }

  Widget _player(RoomId id, RoomId playbackId, LiveRoom? room) => ColoredBox(
    key: _playerKey,
    color: Colors.black,
    child: room?.isLive != false
        ? LiveDanmakuRoomScope(
            requestedId: id,
            child: Builder(
              builder: (context) =>
                  widget.playerBuilder(context, playbackId, room),
            ),
          )
        : Builder(
            builder: (context) => PlaybackInfoPlaceholder(
              child: PlaybackNavigation.maybeOf(context)?.mobilePlayback == true
                  ? const StateView.empty(
                      message: '主播尚未开播',
                      icon: Icons.live_tv_outlined,
                      actionBuilder: PlaybackNavigation.placeholderActions,
                    )
                  : Center(
                      child: Text(
                        '主播尚未开播',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: Colors.white),
                      ),
                    ),
            ),
          ),
  );

  Widget _sidebar(
    BuildContext context,
    LiveRoom room,
    LiveController controller,
  ) {
    final roomId = RoomId(widget.roomId);
    final provider = liveControllerProvider(roomId);
    final compact = !_wide;
    final tv = _televisionInfo != null;
    final anchor = room.anchorId;
    final below = PlaybackSplitLayout.infoBelowOf(context);
    final refresh = Consumer(
      builder: (context, ref, _) {
        final (phase, chatLoading, scLoading) = ref.watch(
          provider.select(
            (state) => (
              state.connectionPhase,
              state.chatLoading,
              state.superChatLoading,
            ),
          ),
        );
        final reconnect = _tab == 0 && phase == LiveConnectionPhase.failed;
        final label = _tab == 1
            ? '刷新 SC'
            : reconnect
            ? '重新连接弹幕'
            : '刷新消息';
        final action = _tab == 1
            ? (scLoading ? null : controller.refreshSuperChats)
            : reconnect
            ? controller.retryRealtime
            : chatLoading
            ? null
            : controller.refreshChat;
        if (compact) {
          return TextButton.icon(
            onPressed: action,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(label),
          );
        }
        return IconButton(
          tooltip: label,
          onPressed: action,
          icon: const Icon(Icons.refresh_rounded, size: 20),
        );
      },
    );
    final content = Expanded(
      child: WorkspaceActivity(
        active: _lastActive == true && _infoVisible,
        child: PlaybackInfoTabs(
          key: ValueKey(widget.roomId),
          value: _tab,
          onChanged: (tab) => setState(() => _tab = tab),
          viewKey: const ValueKey('live-info-swipe'),
          labels: [
            const Text('聊天'),
            Consumer(
              builder: (context, ref, _) {
                final count = ref.watch(
                  provider.select((state) => state.superChats.length),
                );
                return Text('SC ($count)');
              },
            ),
          ],
          itemKey: (tab) => ValueKey('live-tab-$tab'),
          compact: true,
          preloadPages: true,
          showNavigation: !compact,
          swipeEnabled: !tv,
          trailing: refresh,
          pageBuilder: (context, tab, active) => TickerMode(
            enabled: _lastActive == true && _infoVisible && active,
            child: tab == 0
                ? _chat(context, controller)
                : Consumer(
                    builder: (context, ref, _) {
                      ref.watch(
                        provider.select(
                          (state) => (
                            state.superChats,
                            state.deletedSuperChatIds,
                            state.superChatLoading,
                            state.superChatMessage,
                          ),
                        ),
                      );
                      return _superChats(
                        context,
                        ref.read(provider),
                        controller,
                        keep: ref.watch(savedKeepLiveSuperChatsProvider),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
    final composer = widget.composerBuilder?.call(
      context,
      roomId,
      compact: compact,
    );
    final header = LiveRoomHeader(
      key: ValueKey(roomId),
      room: room,
      requestedId: roomId,
      compact: compact,
      refresh: refresh,
      follow: tv && widget.onLogin != null && anchor != null && anchor.isValid
          ? UserFollowButton(
              id: anchor,
              onLogin: widget.onLogin,
              iconOnly: true,
              showMessage: false,
            )
          : null,
      onOpenUser: widget.onOpenUser,
    );
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!below) ...[
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        // Reserve space for chat in the stacked layout. Only
                        // scroll the room details once that space is needed.
                        maxHeight: compact
                            ? constraints.maxHeight -
                                  math.min(96.0, constraints.maxHeight * .6)
                            : constraints.maxHeight * .4,
                      ),
                      child: header,
                    ),
                    const Divider(height: 1),
                  ],
                  content,
                ],
              ),
            ),
          ),
          if (compact || composer != null) ...[
            const Divider(height: 1),
            Padding(
              padding: EdgeInsets.fromLTRB(
                10,
                9,
                10,
                9 + MediaQuery.paddingOf(context).bottom,
              ),
              child: Row(
                children: [
                  if (compact) ...[
                    Consumer(
                      builder: (context, ref, _) {
                        final count = ref.watch(
                          provider.select((state) => state.superChats.length),
                        );
                        final chat = _tab == 0;
                        return OutlinedButton(
                          key: ValueKey('live-tab-${chat ? 1 : 0}'),
                          onPressed: () => setState(() => _tab = chat ? 1 : 0),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(58, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 7),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            foregroundColor: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!chat)
                                const Icon(Icons.chevron_left, size: 15),
                              Text(
                                chat ? 'SC $count' : '聊天',
                                semanticsLabel: chat
                                    ? '查看醒目留言，共 $count 条'
                                    : '返回聊天',
                              ),
                              if (chat)
                                const Icon(Icons.chevron_right, size: 15),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 7),
                  ],
                  if (composer != null)
                    Expanded(
                      key: const ValueKey('live-composer'),
                      child: composer,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _chat(BuildContext context, LiveController controller) {
    final provider = liveControllerProvider(RoomId(widget.roomId));
    return _LiveMessagesLayout(
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Consumer(
            builder: (context, ref, _) {
              ref.watch(
                provider.select(
                  (state) => (state.activeSuperChats, state.superChatMessage),
                ),
              );
              final state = ref.read(provider);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (state.activeSuperChats.isNotEmpty)
                    SizedBox(
                      height: 54,
                      child: ScrollConfiguration(
                        behavior: const SmoothScrollBehavior(
                          horizontalMouseWheel: true,
                        ).copyWith(scrollbars: false),
                        child: Scrollbar(
                          key: const ValueKey('live-sc-scrollbar'),
                          controller: _scBubbleScroll,
                          thumbVisibility: true,
                          interactive: true,
                          thickness: 3,
                          radius: const Radius.circular(2),
                          scrollbarOrientation: ScrollbarOrientation.bottom,
                          child: ListView.separated(
                            controller: _scBubbleScroll,
                            primary: false,
                            padding: const EdgeInsets.fromLTRB(10, 3, 10, 10),
                            scrollDirection: Axis.horizontal,
                            itemCount: state.activeSuperChats.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 7),
                            itemBuilder: (context, index) =>
                                _superChatBubble(state.activeSuperChats[index]),
                          ),
                        ),
                      ),
                    ),
                  if (state.superChatMessage case final message?)
                    _errorBanner(
                      context,
                      message,
                      controller.refreshSuperChats,
                    ),
                ],
              );
            },
          ),
          Consumer(
            builder: (context, ref, _) {
              ref.watch(
                provider.select(
                  (state) => (
                    state.connectionMessage,
                    state.chatMessage,
                    state.messages.isEmpty,
                  ),
                ),
              );
              final state = ref.read(provider);
              return Column(
                children: [
                  if (state.connectionMessage case final message?)
                    _errorBanner(context, message, controller.retryRealtime),
                  if (state.chatMessage case final message?)
                    if (state.messages.isNotEmpty)
                      _errorBanner(context, message, controller.refreshChat),
                ],
              );
            },
          ),
        ],
      ),
      messages: Consumer(
        builder: (context, ref, _) {
          ref.watch(
            provider.select(
              (state) => (
                _displayedMessages(state),
                state.chatMessage,
                state.chatLoading,
                state.connectionPhase,
                state.superChatLoading,
                state.activeSuperChats
                    .where((message) => message.id == _selectedSuperChatId)
                    .firstOrNull,
              ),
            ),
          );
          return _chatMessages(context, ref.read(provider), controller);
        },
      ),
    );
  }

  List<LiveChatMessage> _displayedMessages(LiveState state) =>
      _chatScroll.following || state.messages.isEmpty
      ? state.messages
      : (_indexedMessages ?? state.messages);

  int? _messageIndex(String? key) {
    final index = _messageIndices[key];
    return index == null ? null : index - _firstMessageIndex;
  }

  // Socket updates normally just advance the head and append a tail. Check the
  // whole overlap by identity so a history reorder or metadata replacement
  // cannot leave stale keys, even if several packets arrived before this frame.
  void _indexMessages(List<LiveChatMessage> messages) {
    final previous = _indexedMessages;
    if (identical(previous, messages)) return;
    _indexedMessages = messages;
    if (previous != null && messages.isNotEmpty) {
      final dropped = _messageIndex(messages.first.deduplicationKey);
      if (dropped != null) {
        final overlap = previous.length - dropped;
        var matched = 0;
        while (matched < overlap &&
            matched < messages.length &&
            identical(previous[dropped + matched], messages[matched])) {
          matched++;
        }
        if (matched == overlap) {
          for (var i = 0; i < dropped; i++) {
            final key = previous[i].deduplicationKey;
            _messageIndices.remove(key);
            _chatRows.remove(key);
            _chatContent.remove(key);
          }
          _firstMessageIndex += dropped;
          for (var i = overlap; i < messages.length; i++) {
            _messageIndices[messages[i].deduplicationKey] =
                _firstMessageIndex + i;
          }
          return;
        }
      }
    }
    _firstMessageIndex = 0;
    _messageIndices.clear();
    for (var i = 0; i < messages.length; i++) {
      _messageIndices[messages[i].deduplicationKey] = i;
    }
    _chatRows.removeWhere((key, _) => !_messageIndices.containsKey(key));
    _chatContent.retain(_messageIndices.keys.toSet());
  }

  Widget _chatMessages(
    BuildContext context,
    LiveState state,
    LiveController controller,
  ) {
    // Freeze only the displayed window while reading history. The controller
    // keeps receiving up to 500 latest messages independently, so eviction or
    // metadata updates cannot move the text or scrollbar under the user's hand.
    final messages = _displayedMessages(state);
    if (_chatScroll.following || _indexedMessages == null) {
      _displayedChatStatusAfterMessageKey = _chatStatusAfterMessageKey;
      _displayedChatConnectionPhase = state.connectionPhase;
    }
    _indexMessages(messages);
    final selected = state.activeSuperChats
        .where((message) => message.id == _selectedSuperChatId)
        .firstOrNull;
    final bodyCount = messages.isEmpty ? 1 : messages.length;
    final statusAnchor = _displayedChatStatusAfterMessageKey;
    final anchorIndex = _messageIndex(statusAnchor) ?? -1;
    // Drop the notice with its message once the bounded chat window evicts it.
    final statusIndex = statusAnchor == null
        ? (messages.isEmpty ? bodyCount : 0)
        : anchorIndex < 0
        ? null
        : anchorIndex + 1;
    final chatList = Expanded(
      child: _chatScroll.track(
        ListView.builder(
          key: const ValueKey('live-chat-list'),
          controller: _chatScroll.controller,
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          itemCount: bodyCount + (statusIndex == null ? 0 : 1),
          findChildIndexCallback: (key) {
            if (key == const ValueKey('live-chat-status')) {
              return statusIndex;
            }
            if (key is! ValueKey<(String, String)>) return null;
            final index = _messageIndex(key.value.$2);
            if (index == null) return null;
            return index +
                (statusIndex != null && index >= statusIndex ? 1 : 0);
          },
          itemBuilder: (context, bodyIndex) {
            if (bodyIndex == statusIndex) {
              return KeyedSubtree(
                key: const ValueKey('live-chat-status'),
                child: _chatConnectionStatus(context, state),
              );
            }
            if (messages.isEmpty) {
              return switch (state.chatMessage) {
                final String message => StateView.error(
                  message: message,
                  onAction: controller.refreshChat,
                ),
                null when state.chatLoading => const StateView.loading(
                  message: '正在读取最近消息…',
                ),
                null => const StateView.empty(
                  message: '暂无聊天消息',
                  icon: Icons.chat_bubble_outline,
                ),
              };
            }
            final messageIndex =
                bodyIndex -
                (statusIndex != null && bodyIndex > statusIndex ? 1 : 0);
            final message = messages[messageIndex];
            return _chatRow(message);
          },
        ),
      ),
    );
    final scDetails = AnimatedSwitcher(
      duration: shouldReduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      reverseDuration: shouldReduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => SizeTransition(
        sizeFactor: animation,
        alignment: Alignment.topCenter,
        child: FadeTransition(opacity: animation, child: child),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [
          for (final child in previous)
            ExcludeFocus(
              child: ExcludeSemantics(
                child: IgnorePointer(
                  child: TickerMode(enabled: false, child: child),
                ),
              ),
            ),
          ?current,
        ],
      ),
      child: selected == null
          ? const SizedBox.shrink(key: ValueKey('live-sc-collapsed'))
          : SingleChildScrollView(
              key: ValueKey(('live-selected-sc', selected.id)),
              primary: false,
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: SizedBox(
                width: double.infinity,
                child: _superChatCard(selected),
              ),
            ),
    );
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Keep the selected SC visible independently of chat scroll/eviction.
          // Bound long messages so chat remains reachable on small windows.
          ConstrainedBox(
            key: const ValueKey('live-sc-details'),
            constraints: BoxConstraints(maxHeight: constraints.maxHeight * .5),
            child: scDetails,
          ),
          const Divider(height: 1),
          if (_televisionInfo != null)
            Expanded(
              child: Focus(
                key: const ValueKey('live-television-history'),
                focusNode: _history,
                descendantsAreFocusable: messages.isEmpty,
                onKeyEvent: _readHistory,
                child: Builder(
                  builder: (context) {
                    final focused = Focus.of(context).hasPrimaryFocus;
                    return DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        border: Border.all(
                          width: 3,
                          color: focused
                              ? Theme.of(context).colorScheme.primary
                              : Colors.transparent,
                        ),
                      ),
                      child: Column(
                        children: [
                          chatList,
                          if (focused && constraints.maxHeight > 128)
                            const Padding(
                              padding: EdgeInsets.all(4),
                              child: Text(
                                '上下翻阅 · 确认回底部 · 左右离开',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            )
          else
            chatList,
        ],
      ),
    );
  }

  Widget _chatRow(LiveChatMessage message) {
    final key = message.deduplicationKey;
    final previous = _chatRows[key];
    if (previous != null &&
        identical(previous.message, message) &&
        previous.onOpenUser == widget.onOpenUser) {
      return previous.widget;
    }
    final row = KeyedSubtree(
      key: ValueKey(('live-message', key)),
      child: LiveChatBubble(
        key: ValueKey(('live-chat-bubble', key)),
        message: message,
        content: _chatContent.resolve(message),
        onOpenUser: widget.onOpenUser,
        // Keep the bounded reading snapshot until the user scrolls back down.
        onSelectContent: _chatScroll.pause,
      ),
    );
    _chatRows[key] = (
      message: message,
      onOpenUser: widget.onOpenUser,
      widget: row,
    );
    return row;
  }

  Widget _chatConnectionStatus(BuildContext context, LiveState state) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('live-chat-connection-status'),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Text(
              switch (_displayedChatConnectionPhase) {
                LiveConnectionPhase.connected => '实时弹幕已连接',
                LiveConnectionPhase.fetching ||
                LiveConnectionPhase.connecting ||
                LiveConnectionPhase.authenticating => '正在连接实时弹幕…',
                LiveConnectionPhase.reconnecting => '实时弹幕重连中…',
                LiveConnectionPhase.failed => '实时弹幕已断开',
                LiveConnectionPhase.offline => '主播尚未开播',
                LiveConnectionPhase.closed => '实时弹幕已暂停',
                LiveConnectionPhase.idle => '历史消息 · 定时刷新',
              },
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (state.chatLoading || state.superChatLoading)
            const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
        ],
      ),
    );
  }

  // Freeze the list while reading, including retained entries pushed out by
  // the cap. Withdrawals and expiry still apply to the reading window.
  List<LiveSuperChatMessage> _displayedSuperChats(LiveState state, bool keep) {
    final window = _scWindow;
    if (_scScroll.following || window == null) return state.superChats;
    final currentIds = keep
        ? null
        : state.superChats.map((sc) => sc.id).toSet();
    bool readable(LiveSuperChatMessage sc) =>
        currentIds?.contains(sc.id) ??
        !state.deletedSuperChatIds.contains(sc.id);
    if (window.every(readable)) return window;
    final remaining = window.where(readable).toList(growable: false);
    if (remaining.isEmpty) {
      _scScroll.reset();
      return state.superChats;
    }
    // Removing cards can put the reader at the bottom without a drag, even
    // leaving a list too short to scroll. Check the new extent after layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final scroll = _scScroll.controller;
      if (mounted &&
          identical(_scWindow, remaining) &&
          scroll.hasClients &&
          scroll.position.extentAfter <= 1) {
        _scScroll.resume();
      }
    });
    return remaining;
  }

  Widget _superChats(
    BuildContext context,
    LiveState state,
    LiveController controller, {
    required bool keep,
  }) {
    if (state.superChats.isEmpty) {
      if (state.superChatMessage case final message?) {
        return SingleChildScrollView(
          child: StateView.error(
            message: message,
            onAction: controller.refreshSuperChats,
          ),
        );
      }
      if (state.superChatLoading) {
        return const SingleChildScrollView(
          child: StateView.loading(message: '正在读取 SC…'),
        );
      }
      return const SingleChildScrollView(
        child: StateView.empty(message: '暂无 SC', icon: Icons.paid_outlined),
      );
    }
    final messages = _displayedSuperChats(state, keep);
    _scWindow = messages;
    return _LiveMessagesLayout(
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.superChatMessage case final message?)
            _errorBanner(context, message, controller.refreshSuperChats),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 3),
            child: Text('共 ${state.superChats.length} 条 SC'),
          ),
        ],
      ),
      messages: _scScroll.track(
        ListView.builder(
          key: const ValueKey('live-sc-list'),
          controller: _scScroll.controller,
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
          itemCount: messages.length,
          itemBuilder: (context, index) => Padding(
            key: ValueKey(messages[index].id),
            padding: const EdgeInsets.only(bottom: 9),
            child: _superChatCard(messages[index]),
          ),
        ),
      ),
    );
  }

  Widget _errorBanner(
    BuildContext context,
    String message,
    VoidCallback retry,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            message,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
        TextButton(onPressed: retry, child: const Text('重试')),
      ],
    ),
  );

  Widget _superChatBubble(LiveSuperChatMessage message) {
    final selected = message.id == _selectedSuperChatId;
    return LiveSuperChatBubble(
      key: ValueKey('live-sc-chip-${message.id}'),
      message: message,
      selected: selected,
      clock: ref.read(liveClockProvider),
      onPressed: () {
        setState(() {
          _tab = 0;
          _selectedSuperChatId = _selectedSuperChatId == message.id
              ? null
              : message.id;
        });
      },
    );
  }

  Widget _superChatCard(LiveSuperChatMessage message) {
    final userId = message.userId;
    return LiveSuperChatCard(
      key: ValueKey('live-sc-card-${message.id}'),
      message: message,
      onOpenUser: userId == null || !userId.isValid || widget.onOpenUser == null
          ? null
          : () => widget.onOpenUser?.call(userId),
      clock: ref.read(liveClockProvider),
    );
  }
}

// Chat and SC have independent reading positions, with the same rules for
// touch, smooth wheel input, scrollbar drags and changes in viewport size.
final class _LiveListScroll {
  _LiveListScroll({required this.isVisible, required this.onResume});

  final bool Function() isVisible;
  final VoidCallback onResume;
  final controller = ScrollController();
  bool following = true;
  bool _userScrolling = false;
  bool _adjusting = false;
  bool _scheduled = false;

  void reset() {
    following = true;
    _userScrolling = false;
  }

  void pause() => following = false;

  void resume() {
    if (!following) {
      following = true;
      onResume();
    }
    _scheduleFollow();
  }

  void jumpTo(double offset) {
    _userScrolling = false;
    _adjusting = true;
    try {
      controller.jumpTo(offset);
    } finally {
      _adjusting = false;
    }
  }

  void _scheduleFollow() {
    if (!following || _scheduled || !isVisible()) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!following || !isVisible() || !controller.hasClients) return;
      final position = controller.position;
      if (position.hasContentDimensions &&
          position.pixels != position.maxScrollExtent) {
        jumpTo(position.maxScrollExtent);
      }
    });
    // Metrics may arrive after layout. Request a frame for their correction too.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !controller.hasClients) {
      return;
    }
    final position = controller.position;
    final delta = event.scrollDelta.dy;
    if (delta > 0 && position.extentAfter <= 1 && !following) {
      // A resized viewport can already fit the frozen window. Downward input
      // still means returning to the latest messages even without a scroll update.
      resume();
      return;
    }
    if ((delta < 0 && position.pixels > position.minScrollExtent) ||
        (delta > 0 && position.pixels < position.maxScrollExtent)) {
      _userScrolling = true;
      // A smooth wheel can receive new messages before its first moving frame.
      if (delta < 0) pause();
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || _adjusting) return false;
    if ((notification is ScrollStartNotification &&
            notification.dragDetails != null) ||
        (notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle)) {
      _userScrolling = true;
    }
    if (_userScrolling && notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0;
      if (delta < 0 || (delta > 0 && notification.metrics.extentAfter > 1)) {
        pause();
      } else if (delta > 0 &&
          notification.metrics.extentAfter <= 1 &&
          !following) {
        // Publish the latest bounded window even if no further message arrives.
        resume();
      }
    }
    if (notification is ScrollEndNotification && _userScrolling) {
      _userScrolling = false;
      _scheduleFollow();
    }
    return false;
  }

  Widget track(Widget list) {
    _scheduleFollow();
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) _scheduleFollow();
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: list,
        ),
      ),
    );
  }
}

// Keyboard and room detail resizing must leave both notices and messages
// reachable. The two subtrees are reused during constraint-only layouts.
class _LiveMessagesLayout extends StatelessWidget {
  const _LiveMessagesLayout({required this.header, required this.messages});
  final Widget header;
  final Widget messages;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2),
          child: SingleChildScrollView(primary: false, child: header),
        ),
        Expanded(child: messages),
      ],
    ),
  );
}
