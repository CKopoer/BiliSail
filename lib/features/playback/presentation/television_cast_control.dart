import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/page_back_scope.dart';
import '../../../core/presentation/television_playback_scope.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../application/casting_controller.dart';
import '../domain/casting.dart';
import 'playback_timeline_bar.dart' show formatPlaybackTime;

/// A single focus target for play/pause and remote positioning. The owner
/// refreshes this widget with receiver status; only key-up submits a preview.
class TelevisionCastControl extends StatefulWidget {
  const TelevisionCastControl({
    super.key,
    required this.controller,
    required this.seekSeconds,
  });

  final CastingController controller;
  final int seekSeconds;

  @override
  State<TelevisionCastControl> createState() => _TelevisionCastControlState();
}

class _TelevisionCastControlState extends State<TelevisionCastControl>
    with WidgetsBindingObserver {
  final _focus = FocusNode(debugLabel: 'TV receiver controls');
  Timer? _expiry;
  Duration? _preview;
  LogicalKeyboardKey? _held;
  int? _generation;
  int _repeats = 0;
  bool _active = false;
  bool _hasEntered = false;

  CastingController get remote => widget.controller;
  bool get _seekable =>
      remote.canScrub &&
      remote.position != null &&
      (remote.duration ?? Duration.zero) > Duration.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final blocked =
        !WorkspaceActivity.isActive(context) ||
        TelevisionPlaybackScope.maybeOf(context)?.showingDetails == true ||
        TelevisionPlaybackActions.maybeOf(context)?.blocked == true;
    _active = !blocked && ModalRoute.isCurrentOf(context) != false;
    if (!_active) _clear();
    if (blocked) _hasEntered = false;
    if (_active && !_hasEntered) {
      _hasEntered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _active && _focus.canRequestFocus) _focus.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(TelevisionCastControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (remote != oldWidget.controller ||
        remote.generation != _generation ||
        remote.invalidated ||
        !_seekable) {
      _clear();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _expiry?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _clear() {
    _expiry?.cancel();
    _preview = null;
    _generation = null;
    _held = null;
    _repeats = 0;
  }

  bool _cancel() {
    if (!mounted || _held == null) return false;
    setState(_clear);
    return true;
  }

  void _toggle() {
    if (!_active || remote.busy || remote.invalidated) return;
    _cancel();
    unawaited(
      remote.control(
        remote.showsPauseControl ? CastCommand.pause : CastCommand.play,
      ),
    );
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowLeft &&
        key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final position = remote.position;
    if (!_active ||
        remote.invalidated ||
        !_seekable ||
        position == null ||
        !_focus.hasPrimaryFocus ||
        event.synthesized ||
        (_generation != null && _generation != remote.generation)) {
      _cancel();
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) {
      if (_held == key) {
        final target = _preview;
        _cancel();
        if (target != null && target != position) {
          unawaited(remote.seek(target));
        }
      }
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent && key != _held) return KeyEventResult.handled;
    final direction = key == LogicalKeyboardKey.arrowLeft ? -1 : 1;
    _repeats = event is KeyRepeatEvent ? _repeats + 1 : 0;
    final factor = _repeats >= 20
        ? 5
        : _repeats >= 8
        ? 2
        : 1;
    final step = Duration(seconds: widget.seekSeconds * direction * factor);
    final requested = (_preview ?? position) + step;
    setState(() {
      _held = key;
      _generation = remote.generation;
      _preview = remote.scrubTarget(
        requested.isNegative ? Duration.zero : requested,
      );
    });
    _expiry?.cancel();
    _expiry = Timer(const Duration(seconds: 2), _cancel);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final confirmed = remote.confirmedPosition;
    final duration = remote.duration;
    final target = _preview ?? (remote.isSeeking ? remote.position : null);
    final playing = remote.showsPauseControl;
    final label = playing ? '暂停投屏' : '继续投屏';
    String time(Duration? value) =>
        value == null ? '--:--' : formatPlaybackTime(value);
    return PageBackHandler(
      enabled: _held != null,
      onBack: _cancel,
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: _key,
        onFocusChange: (focused) {
          if (!focused) _cancel();
        },
        child: OutlinedButton(
          focusNode: _focus,
          onPressed: _toggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    ),
                    const SizedBox(width: 6),
                    Flexible(child: Text(label)),
                  ],
                ),
                if (!remote.request.isLive) ...[
                  Text('设备进度 ${time(confirmed)} / ${time(duration)}'),
                  if (duration != null && duration.inSeconds > 0) ...[
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: ((confirmed?.inSeconds ?? 0) / duration.inSeconds)
                          .clamp(0, 1),
                    ),
                    const SizedBox(height: 6),
                  ],
                  if (target != null)
                    Text(
                      _preview != null
                          ? '预览 ${time(target)} · 松开跳转'
                          : '待确认 ${time(target)}',
                    )
                  else if (_seekable)
                    Text('左右调整进度 · 每步 ${widget.seekSeconds} 秒'),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
