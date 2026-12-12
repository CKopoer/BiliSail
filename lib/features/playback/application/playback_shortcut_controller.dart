import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/input/input_stroke.dart';
import '../../../core/input/shortcut_dispatcher.dart';
import '../../../domain/playback_rates.dart';
import '../../settings/domain/shortcut_settings.dart';
import 'playback_session.dart';

enum _RateHoldInput { keyboard, touch }

/// One controller per PlaybackPanel owner, shared by inline/fullscreen views.
final class PlaybackShortcutController extends ChangeNotifier {
  PlaybackShortcutController({
    required this.session,
    required this.settings,
    required this.active,
    required this.fullscreen,
    required this.toggleFullscreen,
    required this.toggleDanmaku,
    required this.volumeFeedback,
    this.timer = Timer.new,
  }) {
    session.addListener(_sourceChanged);
    session.snapshots.addListener(_sourceChanged);
  }
  final PlaybackSession session;
  final ShortcutSettings Function() settings;
  final bool Function() active, fullscreen;
  final void Function() toggleFullscreen, toggleDanmaku;
  final void Function(double) volumeFeedback;
  final Timer Function(Duration, void Function()) timer;
  Timer? _hold, _feedback;
  int? _holdGeneration;
  _RateHoldInput? _holdInput;
  bool _accelerating = false, rateFeedback = false, _disposed = false;
  bool get isHoldingRate => _accelerating;
  double? _fixedRate;
  int? _fixedRateGeneration;
  Object? _fixedRateRequest;
  bool _touchHoldWasFixed = false, _touchHoldCommitted = false;
  double? _touchHoldRate;
  bool get isRateFixed =>
      _fixedRate != null &&
      _fixedRateGeneration == session.sourceGeneration &&
      _fixedRate == session.commandRate;
  String? get touchHoldHint {
    if (!_accelerating || _holdInput != _RateHoldInput.touch) return null;
    if (_touchHoldWasFixed) {
      return _touchHoldCommitted ? '已解除固定' : '上滑解除固定';
    }
    if (_touchHoldRate == 1.0) {
      return _touchHoldCommitted ? '已恢复 1.0x' : '上滑恢复 1.0x';
    }
    return _touchHoldCommitted ? '已固定倍速' : '上滑固定倍速';
  }

  Set<ShortcutAction> get capabilities => {
    ShortcutAction.playPause,
    ShortcutAction.fullscreen,
    if (fullscreen()) ShortcutAction.exitFullscreen,
    ShortcutAction.volumeUp,
    ShortcutAction.volumeDown,
    ShortcutAction.volumeUpTen,
    ShortcutAction.volumeDownTen,
    ShortcutAction.mute,
    if (!session.isLive) ...{
      ShortcutAction.seekBack,
      ShortcutAction.seekForward,
      ShortcutAction.seekLarge,
      ShortcutAction.skipSegment,
      ShortcutAction.slower,
      ShortcutAction.faster,
      ShortcutAction.toggleRate,
      ShortcutAction.normalRate,
      ShortcutAction.doubleRate,
      ShortcutAction.danmaku,
      ShortcutAction.subtitles,
    },
  };
  void _sourceChanged() {
    if (!isRateFixed) {
      _fixedRate = null;
      _fixedRateGeneration = null;
      _fixedRateRequest = null;
    }
    if (_holdGeneration != null &&
        _holdGeneration != session.sourceGeneration) {
      cancel();
    }
  }

  void cancel() {
    _hold?.cancel();
    _hold = null;
    final generation = _holdGeneration;
    _holdGeneration = null;
    _holdInput = null;
    _touchHoldRate = null;
    final accelerating = _accelerating;
    if (_accelerating && generation == session.sourceGeneration) {
      unawaited(
        session.endTemporaryRate(
          expectedGeneration: session.snapshots.value.generation,
        ),
      );
    }
    _accelerating = false;
    if (accelerating && !_disposed) notifyListeners();
  }

  void _beginRateHold({double? rate}) {
    // Record the hold before awaiting the engine so early release restores
    // even a pending rate change.
    _accelerating = true;
    unawaited(session.beginTemporaryRate(rate ?? settings().holdRate));
    notifyListeners();
  }

  void prepareTouchHold() {
    // Register at pointer down so navigation, focus or source changes can
    // invalidate the gesture before the recognizer's deadline is reached.
    if (_disposed || !active() || session.isLive) return;
    cancel();
    _holdInput = _RateHoldInput.touch;
    _holdGeneration = session.sourceGeneration;
  }

  void beginTouchHold() {
    if (_disposed ||
        !active() ||
        session.isLive ||
        _holdInput != _RateHoldInput.touch ||
        _holdGeneration != session.sourceGeneration) {
      return;
    }
    _touchHoldWasFixed = isRateFixed;
    _touchHoldCommitted = false;
    final rate = _touchHoldWasFixed || session.commandRate >= 2.0
        ? 1.0
        : settings().holdRate;
    _touchHoldRate = rate;
    _beginRateHold(rate: rate);
  }

  void moveTouchHold({required double dx, required double dy}) {
    final rate = _touchHoldRate;
    if (_disposed ||
        !active() ||
        !_accelerating ||
        _holdInput != _RateHoldInput.touch ||
        _holdGeneration != session.sourceGeneration ||
        _touchHoldCommitted ||
        rate == null ||
        dy > -48 ||
        -dy <= dx.abs()) {
      return;
    }
    _touchHoldCommitted = true;
    _fixedRate = rate == 1.0 ? null : rate;
    _fixedRateGeneration = session.sourceGeneration;
    final request = Object();
    _fixedRateRequest = request;
    // A committed swipe is a manual rate choice. setRate also updates the
    // temporary hold's restoration target before its native command completes.
    unawaited(_commitTouchRate(rate, request));
    _showRateFeedback();
  }

  Future<void> _commitTouchRate(double rate, Object request) async {
    await session.setRate(rate);
    if (_disposed || !identical(_fixedRateRequest, request)) return;
    if (session.error != null || session.commandRate != rate) {
      _fixedRate = null;
      notifyListeners();
    }
  }

  void endTouchHold() {
    if (_holdInput == _RateHoldInput.touch) cancel();
  }

  /// Shared by configurable keys and the fixed player-surface wheel gesture.
  Future<CommandOutcome> adjustVolume(double delta) async {
    if (_disposed || !active()) return CommandOutcome.stale;
    final generation = session.sourceGeneration;
    await session.setVolume((session.commandVolume + delta).clamp(0, 100));
    if (_disposed || !active() || session.sourceGeneration != generation) {
      return CommandOutcome.stale;
    }
    if (session.error != null) return CommandOutcome.failed;
    volumeFeedback(session.snapshots.value.volume);
    return CommandOutcome.completed;
  }

  Future<CommandOutcome> execute(
    ShortcutAction action,
    InputStroke stroke,
  ) async {
    if (_disposed || !active()) return CommandOutcome.stale;
    final generation = session.sourceGeneration;
    if (action == ShortcutAction.seekForward &&
        stroke.device == InputDevice.keyboard) {
      if (stroke.phase == InputPhase.down) {
        cancel();
        _holdInput = _RateHoldInput.keyboard;
        _holdGeneration = generation;
        _hold = timer(Duration(milliseconds: settings().holdDelayMs), () {
          if (_disposed ||
              !active() ||
              _holdGeneration != session.sourceGeneration) {
            cancel();
            return;
          }
          _beginRateHold();
        });
      } else if (stroke.phase == InputPhase.up &&
          _holdInput == _RateHoldInput.keyboard) {
        final short = !_accelerating && _holdGeneration == generation;
        cancel();
        if (short) {
          await session.seekBy(Duration(seconds: settings().seekSeconds));
        }
      }
      return CommandOutcome.completed;
    }
    if (stroke.phase == InputPhase.up) return CommandOutcome.noOp;
    switch (action) {
      case ShortcutAction.playPause:
        await (session.error != null
            ? session.retry()
            : session.togglePlaying());
      case ShortcutAction.fullscreen:
        cancel();
        toggleFullscreen();
      case ShortcutAction.exitFullscreen:
        if (!fullscreen()) return CommandOutcome.noOp;
        cancel();
        toggleFullscreen();
      case ShortcutAction.seekBack:
        await session.seekBy(Duration(seconds: -settings().seekSeconds));
      case ShortcutAction.seekForward:
        await session.seekBy(Duration(seconds: settings().seekSeconds));
      case ShortcutAction.seekLarge:
        await session.seekBy(const Duration(seconds: 90));
      case ShortcutAction.skipSegment:
        final segment = session.currentSponsor;
        if (stroke.phase != InputPhase.down || segment == null) {
          return CommandOutcome.noOp;
        }
        await session.skipSponsor(segment);
      case ShortcutAction.volumeUp:
        return adjustVolume(5);
      case ShortcutAction.volumeDown:
        return adjustVolume(-5);
      case ShortcutAction.volumeUpTen:
        return adjustVolume(10);
      case ShortcutAction.volumeDownTen:
        return adjustVolume(-10);
      case ShortcutAction.mute:
        await session.toggleMute();
      case ShortcutAction.slower:
        await session.setRate(
          PlaybackRates.slower(session.commandRate, session.playbackRates),
        );
      case ShortcutAction.faster:
        await session.setRate(
          PlaybackRates.faster(session.commandRate, session.playbackRates),
        );
      case ShortcutAction.toggleRate:
        await session.setRate(session.commandRate == 1 ? 2 : 1);
      case ShortcutAction.normalRate:
        await session.setRate(1);
      case ShortcutAction.doubleRate:
        await session.setRate(2);
      case ShortcutAction.danmaku:
        toggleDanmaku();
      case ShortcutAction.subtitles:
        await session.selectSubtitle(
          session.selectedSubtitle < 0 && session.subtitleTracks.isNotEmpty
              ? 0
              : -1,
        );
      default:
        return CommandOutcome.noOp;
    }
    if (_disposed || !active() || session.sourceGeneration != generation) {
      return CommandOutcome.stale;
    }
    if (session.error != null) return CommandOutcome.failed;
    if (action == ShortcutAction.mute) {
      volumeFeedback(session.snapshots.value.volume);
    }
    if ({
      ShortcutAction.slower,
      ShortcutAction.faster,
      ShortcutAction.toggleRate,
      ShortcutAction.normalRate,
      ShortcutAction.doubleRate,
    }.contains(action)) {
      _showRateFeedback();
    }
    return CommandOutcome.completed;
  }

  void _showRateFeedback() {
    _feedback?.cancel();
    rateFeedback = true;
    notifyListeners();
    _feedback = timer(const Duration(milliseconds: 1500), () {
      rateFeedback = false;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    _feedback?.cancel();
    session.removeListener(_sourceChanged);
    session.snapshots.removeListener(_sourceChanged);
    super.dispose();
  }
}
