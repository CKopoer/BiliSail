import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/television_playback_scope.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/playback_navigation.dart';
import '../../../shared/ui/playback_page_commands.dart';
import '../../../shared/ui/playback_sidebar_toggle.dart';
import '../application/casting_controller.dart';
import '../domain/casting.dart';
import 'playback_timeline_bar.dart' show formatPlaybackTime;
import 'player_control_labels.dart';
import 'television_cast_control.dart';

/// Inline and fullscreen presentations use the same page-owned receiver.
class CastingPlayerView extends StatefulWidget {
  const CastingPlayerView({
    super.key,
    required this.controller,
    required this.pageCommands,
    required this.fullScreen,
    required this.onFullScreen,
    required this.onDevices,
    this.windowNavigation,
    this.seekSeconds = 3,
  });
  final CastingController controller;
  final ValueListenable<PlaybackPageCommands?> pageCommands;
  final bool fullScreen;
  final int seekSeconds;
  final VoidCallback onFullScreen, onDevices;
  final Widget? windowNavigation;

  @override
  State<CastingPlayerView> createState() => _CastingPlayerViewState();
}

class _CastingPlayerViewState extends State<CastingPlayerView> {
  ModalRoute<void>? _episodesRoute;
  bool _checkingQualities = false;

  @override
  void dispose() {
    final route = _episodesRoute;
    scheduleMicrotask(() {
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
    });
    super.dispose();
  }

  Future<void> _openEpisodes() async {
    final controller = widget.controller;
    final request = controller.request;
    final generation = controller.generation;
    final container = ProviderScope.containerOf(context);
    bool current() =>
        mounted &&
        controller.isCasting &&
        !controller.invalidated &&
        controller.generation == generation;
    void dismissStale() {
      final route = _episodesRoute;
      if (!current() && route != null && route.isActive) {
        scheduleMicrotask(() {
          if (route.isActive) route.navigator?.removeRoute(route);
        });
      }
    }

    controller.addListener(dismissStale);
    try {
      await showAppDialog<void>(
        context: context,
        builder: (context) {
          _episodesRoute = ModalRoute.of<void>(context);
          return UncontrolledProviderScope(
            container: container,
            child: Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 440,
                  maxHeight: 560,
                ),
                child: Column(
                  children: [
                    ListTile(
                      title: const Text('投屏选集'),
                      trailing: IconButton(
                        tooltip: '关闭选集',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ),
                    Expanded(
                      child: ValueListenableBuilder(
                        valueListenable: widget.pageCommands,
                        builder: (_, commands, _) =>
                            commands?.castingEpisodes?.picker(request, (
                              episode,
                            ) {
                              if (!current() ||
                                  controller.busy ||
                                  ModalRoute.of(context)?.isCurrent != true) {
                                return;
                              }
                              Navigator.of(context).pop();
                              unawaited(
                                controller.replaceMedia(
                                  episode.request,
                                  episode.title,
                                  expectedGeneration: generation,
                                ),
                              );
                            }) ??
                            const Center(child: Text('暂无其他选集')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    } finally {
      controller.removeListener(dismissStale);
      _episodesRoute = null;
    }
  }

  CastingController get controller => widget.controller;
  bool get ready => !controller.busy && !controller.invalidated;

  Future<void> _endCasting({bool disconnect = false}) async {
    final remote = controller;
    final device = remote.selected;
    final generation = remote.generation;
    if (!ready || device == null) return;
    if (TelevisionScope.active(context)) {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(disconnect ? '仅断开控制？' : '结束投屏？'),
          scrollable: true,
          content: Text(
            disconnect
                ? '“${device.name}”可能仍在播放。断开后请在接收设备上检查。'
                : '将请求“${device.name}”停止播放。',
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(disconnect ? '仅断开' : '请求停止'),
            ),
          ],
        ),
      );
      if (confirmed != true ||
          !mounted ||
          controller != remote ||
          remote.generation != generation ||
          remote.selected?.id != device.id ||
          !ready) {
        return;
      }
    }
    if (disconnect) {
      if (remote.canDisconnectLocally) remote.disconnect();
    } else {
      await remote.control(CastCommand.stop);
    }
  }

  Widget _header(CastDevice device, bool compact) {
    final nav = PlaybackNavigation.maybeOf(context);
    final television = TelevisionScope.active(context);
    final scope = TelevisionPlaybackScope.maybeOf(context);
    return Row(
      children: [
        if (widget.windowNavigation case final buttons?)
          buttons
        else if (nav case PlaybackNavigation(showInPlayer: true, :final onBack)
            when !widget.fullScreen)
          PlaybackBackButton(onPressed: onBack),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: ready ? widget.onDevices : null,
              icon: const Icon(Icons.cast_connected_rounded, size: 20),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      device.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.expand_more_rounded, size: 16),
                ],
              ),
            ),
          ),
        ),
        if (compact)
          IconButton(
            tooltip: '结束投屏',
            onPressed: ready ? _endCasting : null,
            icon: const Icon(Icons.stop_circle_outlined),
          )
        else
          TextButton(
            onPressed: ready ? _endCasting : null,
            child: const Text('结束投屏'),
          ),
        const PlaybackSidebarToggle(),
        if (television && scope != null)
          IconButton(
            tooltip: '打开工作区',
            onPressed: scope.openPanel,
            icon: const Icon(Icons.apps_rounded),
          ),
        if (!television || widget.fullScreen)
          IconButton(
            tooltip: widget.fullScreen ? '退出全屏' : '全屏',
            onPressed: widget.onFullScreen,
            icon: Icon(
              widget.fullScreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
            ),
          ),
      ],
    );
  }

  Widget _nowPlaying(ThemeData theme, {required bool expanded}) {
    final television = TelevisionScope.active(context);
    final status = switch (controller.transport) {
      _ when television && controller.canDisconnectLocally =>
        '接收设备状态未确认，可能仍在播放',
      _ when television && controller.isAwaitingTransport =>
        controller.showsPauseControl ? '等待接收设备确认播放' : '等待接收设备确认暂停',
      CastingTransport.playing => controller.request.isLive ? '直播投屏中' : '正在投屏',
      CastingTransport.paused => '投屏已暂停',
      CastingTransport.ended => '播放完毕',
      CastingTransport.stopped => '电视已停止播放',
      CastingTransport.transitioning => '电视正在准备播放',
      null => '正在连接电视',
    };
    return Column(
      children: [
        if (expanded)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Icon(
              Icons.connected_tv_rounded,
              size: 44,
              color: theme.colorScheme.primary,
            ),
          ),
        Text(
          widget.pageCommands.value?.castingEpisodes?.titleFor(
                controller.request,
              ) ??
              controller.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium,
        ),
        Text(
          status,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (controller.message case final message?)
          Text(
            message,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
            textAlign: TextAlign.center,
          ),
        if (controller.canDisconnectLocally)
          TextButton(
            onPressed: ready ? () => _endCasting(disconnect: true) : null,
            child: const Text('仅断开控制（电视可能继续播放）'),
          ),
      ],
    );
  }

  String _qualityLabel(CastQuality item) =>
      !controller.request.isLive && item.label == '${item.quality}'
      ? playbackQualityLabel(item.quality)
      : item.label;

  Future<void> _openQualities(BuildContext anchor) async {
    final remote = controller;
    final generation = remote.generation;
    final overlay =
        Navigator.of(anchor).overlay!.context.findRenderObject() as RenderBox;
    setState(() => _checkingQualities = true);
    try {
      final options = await remote.availableQualities();
      if (!anchor.mounted ||
          controller != remote ||
          generation != remote.generation ||
          options.isEmpty ||
          ModalRoute.of(anchor)?.isCurrent == false) {
        return;
      }
      setState(() => _checkingQualities = false);
      final box = anchor.findRenderObject() as RenderBox;
      final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
      final value = await showMenu<int>(
        context: anchor,
        position: RelativeRect.fromRect(
          origin & box.size,
          Offset.zero & overlay.size,
        ),
        items: [
          for (final item in options)
            CheckedPopupMenuItem(
              value: item.quality,
              checked: item.quality == remote.quality,
              child: Text(_qualityLabel(item)),
            ),
        ],
      );
      if (value != null &&
          mounted &&
          controller == remote &&
          generation == remote.generation) {
        await remote.changeQuality(value);
      }
    } finally {
      if (mounted && _checkingQualities) {
        setState(() => _checkingQualities = false);
      }
    }
  }

  Widget _qualityMenu(ThemeData theme) {
    final quality = controller.quality;
    final selected = controller.qualities
        .where((item) => item.quality == quality)
        .firstOrNull;
    final enabled = ready && controller.canChangeQuality && !_checkingQualities;
    return Builder(
      builder: (anchor) => Tooltip(
        message: '投屏清晰度',
        child: TextButton(
          onPressed: enabled ? () => _openQualities(anchor) : null,
          child: Text(
            _checkingQualities
                ? '正在确认画质…'
                : selected == null
                ? (quality == null ? '清晰度' : playbackQualityLabel(quality))
                : _qualityLabel(selected),
            style: theme.textTheme.labelLarge?.copyWith(
              color: enabled ? theme.colorScheme.primary : theme.disabledColor,
            ),
          ),
        ),
      ),
    );
  }

  Widget _controls(ThemeData theme, bool compact) {
    final playing = controller.showsPauseControl;
    final television = TelevisionScope.active(context);
    final activeDanmaku = controller.receiverDanmakuEnabled == true;
    final danmakuAvailable = controller.canSetReceiverDanmaku;
    return Column(
      children: [
        if (television)
          TelevisionCastControl(
            key: ValueKey((
              controller.selected?.id,
              controller.request.cid,
              controller.request.roomId,
            )),
            controller: controller,
            seekSeconds: widget.seekSeconds,
          )
        else if (!controller.request.isLive)
          _RemoteTimeline(
            key: ValueKey((controller.selected?.id, controller.request.cid)),
            position: controller.position,
            duration: controller.duration,
            scrubTarget: controller.scrubTarget,
            onSeek: controller.canScrub ? controller.seek : null,
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Wrap(
            spacing: compact ? 2 : 10,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!television)
                IconButton.filled(
                  tooltip: playing ? '暂停投屏' : '继续投屏',
                  onPressed: ready
                      ? () => controller.control(
                          playing ? CastCommand.pause : CastCommand.play,
                        )
                      : null,
                  icon: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                ),
              Tooltip(
                message: danmakuAvailable
                    ? (activeDanmaku ? '关闭电视弹幕' : '开启电视弹幕')
                    : '此设备未提供电视弹幕',
                child: TextButton.icon(
                  onPressed: ready && danmakuAvailable
                      ? () => controller.setReceiverDanmaku(!activeDanmaku)
                      : null,
                  icon: Icon(
                    activeDanmaku
                        ? Icons.subtitles_rounded
                        : Icons.subtitles_off_outlined,
                    size: 18,
                  ),
                  label: const Text('弹幕'),
                ),
              ),
              _qualityMenu(theme),
              if (widget.pageCommands.value?.castingEpisodes?.canPick(
                    controller.request,
                  ) ==
                  true)
                TextButton.icon(
                  onPressed: ready ? _openEpisodes : null,
                  icon: const Icon(Icons.video_library_outlined, size: 18),
                  label: const Text('选集'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Material(
      key: const ValueKey('casting-player-view'),
      color: theme.colorScheme.surfaceContainer,
      child: SafeArea(
        top: widget.fullScreen,
        left: widget.fullScreen,
        right: widget.fullScreen,
        child: ListenableBuilder(
          listenable: Listenable.merge([controller, widget.pageCommands]),
          builder: (context, _) {
            final device = controller.selected;
            if (device == null) return const SizedBox.expand();
            return LayoutBuilder(
              builder: (context, bounds) {
                final compact = bounds.maxWidth < 420;
                return SingleChildScrollView(
                  primary: false,
                  padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 24),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: bounds.maxHeight),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _header(device, compact),
                        _nowPlaying(theme, expanded: bounds.maxHeight > 290),
                        _controls(theme, compact),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
    return PlaybackInfoScope.withEdgeToggle(context, content);
  }
}

class _RemoteTimeline extends StatefulWidget {
  const _RemoteTimeline({
    super.key,
    required this.position,
    required this.duration,
    required this.scrubTarget,
    required this.onSeek,
  });
  final Duration? position, duration;
  final Duration? Function(Duration) scrubTarget;
  final ValueChanged<Duration>? onSeek;

  @override
  State<_RemoteTimeline> createState() => _RemoteTimelineState();
}

class _RemoteTimelineState extends State<_RemoteTimeline> {
  Duration? _dragging;

  Duration _position(double seconds) =>
      Duration(milliseconds: (seconds * 1000).round());

  @override
  void didUpdateWidget(_RemoteTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onSeek == null) _dragging = null;
  }

  @override
  Widget build(BuildContext context) {
    final duration = widget.duration ?? Duration.zero;
    final maximum = duration.inMicroseconds / Duration.microsecondsPerSecond;
    final displayed = _dragging ?? widget.position;
    final seconds = (displayed?.inMilliseconds ?? 0) / 1000.0;
    final position = displayed?.inSeconds;
    final enabled = widget.onSeek != null && maximum > 0;
    final labelStyle = Theme.of(context).textTheme.labelSmall
        ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final totalLabel = maximum > 0 ? formatPlaybackTime(duration) : '--:--';
    String positionLabel() {
      if (position == null) return maximum >= 3600 ? '-:--:--' : '--:--';
      final label = formatPlaybackTime(Duration(seconds: position));
      if (maximum < 3600) return label;
      return (position < 3600 ? '0:$label' : label).padLeft(
        totalLabel.length,
        '0',
      );
    }

    return Row(
      children: [
        Text(positionLabel(), style: labelStyle),
        Expanded(
          child: Listener(
            onPointerCancel: (_) => setState(() => _dragging = null),
            child: Slider(
              semanticFormatterCallback: (value) =>
                  formatPlaybackTime(Duration(seconds: value.floor())),
              value: seconds.clamp(0, maximum).toDouble(),
              max: maximum > 0 ? maximum.toDouble() : 1,
              onChanged: enabled
                  ? (value) => setState(
                      () => _dragging = widget.scrubTarget(_position(value)),
                    )
                  : null,
              onChangeEnd: enabled
                  ? (value) {
                      setState(() => _dragging = null);
                      widget.onSeek?.call(_position(value));
                    }
                  : null,
            ),
          ),
        ),
        Text(totalLabel, style: labelStyle),
      ],
    );
  }
}
