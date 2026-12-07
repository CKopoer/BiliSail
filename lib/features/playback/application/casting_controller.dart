import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/casting_support.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/casting.dart';
import '../domain/content_playback.dart';
import 'playback_session.dart';

final castMediaRepositoryProvider = Provider<CastMediaRepository>(
  (ref) => throw UnimplementedError('CastMediaRepository'),
);
final castDeviceRepositoryFactoryProvider =
    Provider<CastDeviceRepository Function()>(
      (ref) => throw UnimplementedError('CastDeviceRepository'),
    );
final castLifetimeTrackerProvider =
    Provider<void Function() Function(RequestCancellation)>(
      (ref) =>
          (_) => () {},
    );

CastMediaRequest? castRequestFor(PlaybackSession session) {
  final media = session.media;
  final detail = session.detail;
  if (!supportsDlnaCasting || media == null || session.isResolving) {
    return null;
  }
  if (session.contentTarget case LivePlaybackTarget(:final roomId)) {
    return CastMediaRequest.live(
      roomId: media.liveRoomId ?? roomId,
      quality: media.quality,
      danmakuEnabled: session.danmakuEnabled,
    );
  }
  final cid = session.danmakuCid;
  if (cid == null) return null;
  return switch (session.contentTarget) {
    PgcPlaybackTarget(:final episodeId, :final seasonId) => CastMediaRequest(
      episodeId: episodeId,
      seasonId: seasonId,
      cid: cid,
      quality: media.quality,
      position: session.snapshots.value.position,
      speed: session.commandRate,
      danmakuEnabled: session.danmakuEnabled,
    ),
    null when detail != null => CastMediaRequest(
      aid: detail.aid,
      bvid: detail.summary.id.value,
      cid: cid,
      quality: media.quality,
      position: session.snapshots.value.position,
      speed: session.commandRate,
      danmakuEnabled: session.danmakuEnabled,
    ),
    _ => null,
  };
}

enum CastingTransport { playing, paused, stopped, transitioning, ended }

class CastingController extends ChangeNotifier {
  CastingController({
    required CastMediaRequest request,
    required String title,
    required this.mediaRepository,
    required this.deviceRepository,
    required this.pauseLocal,
    required this.isCurrent,
    required this.source,
    required void Function() Function(RequestCancellation) trackLifetime,
    this.initialRequest,
    this.onAdvanceRequested,
    this.pollInterval = const Duration(seconds: 1),
    Duration Function()? monotonicNow,
  }) : _initialRequest = request,
       _initialTitle = title,
       _now = monotonicNow ?? _monotonicClock() {
    _untrack = trackLifetime(_lifetime);
    _lifetime.onCancel(_invalidate);
    source.addListener(_sourceChanged);
  }

  final CastMediaRequest _initialRequest;
  final String _initialTitle;
  final CastMediaRequest? Function()? initialRequest;
  final CastMediaRepository mediaRepository;
  final CastDeviceRepository deviceRepository;
  final Future<void> Function() pauseLocal;
  final bool Function() isCurrent;
  final Listenable source;
  final Future<void> Function(CastMediaRequest, RequestCancellation)?
  onAdvanceRequested;
  final Duration pollInterval;
  static const _confirmationWindow = Duration(seconds: 8);
  final Duration Function() _now;
  final _lifetime = RequestCancellation();
  late final void Function() _untrack;
  RequestCancellation? _search, _operation, _poll, _advance;
  Timer? _pollTimer;
  bool _pickerOperation = false, _stopUnconfirmed = false;
  int _generation = 0, _failedPolls = 0;
  int? _preferredQuality;
  String? _pollMessage;

  static Duration Function() _monotonicClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  final _devices = <String, CastDevice>{};
  List<CastDevice> get devices => List.unmodifiable(_devices.values);
  _CastHandoff? _handoff;
  CastDevice? get selected => _handoff?.device;
  CastMediaRequest get request => _handoff?.request ?? _initialRequest;
  String get title => _handoff?.title ?? _initialTitle;
  CastingTransport? get transport => _handoff?.displayTransport;
  Duration? get position => _handoff?.pendingSeek?.target ?? confirmedPosition;
  Duration? get confirmedPosition => _handoff?.position;
  bool get isSeeking => _handoff?.pendingSeek != null;
  bool get isAwaitingTransport => _handoff?.pendingTransport != null;
  bool get showsPauseControl =>
      transport == CastingTransport.playing ||
      transport == CastingTransport.transitioning &&
          _handoff?.wantsPlayback == true;
  Duration? get duration => _handoff?.duration;
  int? get quality => _handoff?.quality;
  List<CastQuality> get qualities => _handoff?.qualities ?? const [];
  bool get isCasting => _handoff != null;
  int get generation => _generation;
  bool get canDisconnectLocally =>
      isCasting && (_stopUnconfirmed || _failedPolls >= 3);
  bool get canSeek => !request.isLive && _handoff?.canSeek == true;
  bool get canChangeQuality =>
      qualities.any((option) => option.quality != quality) &&
      (request.isLive ||
          !isSeeking &&
              confirmedPosition != null &&
              (confirmedPosition == Duration.zero || canSeek));
  bool get canSetReceiverDanmaku => _handoff?.media.receiverDanmaku == true;
  bool? get receiverDanmakuEnabled => _handoff?.danmakuEnabled;

  bool searching = false, busy = false, invalidated = false, _disposed = false;
  String? _message;
  String? get message => _message ?? _pollMessage;

  bool get _current => !_disposed && !_lifetime.isCancelled && isCurrent();
  bool _accept(RequestCancellation token) => _current && !token.isCancelled;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _sourceChanged() {
    if (!_current) _lifetime.cancel();
  }

  void _invalidate() {
    _generation++;
    _search?.cancel();
    _operation?.cancel();
    _cancelPoll();
    deviceRepository.dispose();
    _clearHandoff();
    invalidated = true;
    searching = false;
    busy = false;
    _message = '播放内容或账号已变化，请关闭后重新打开投屏';
    _notify();
  }

  Future<void> search({String? address}) async {
    if (!_current || busy || (searching && address == null)) return;
    _search?.cancel();
    final token = RequestCancellation();
    _search = token;
    _devices.clear();
    searching = true;
    _message = null;
    _notify();
    try {
      await for (final device in deviceRepository.discover(
        address: address,
        cancellation: token,
      )) {
        if (!_accept(token)) break;
        if (_devices.length < 64 || _devices.containsKey(device.id)) {
          _devices[device.id] = device;
          _notify();
        }
      }
      if (_accept(token) && address != null && _devices.isEmpty) {
        _message = '指定 IP 地址未发现 DLNA 投屏设备';
      }
    } on AppFailure catch (error) {
      if (_accept(token) && error.kind != AppFailureKind.cancelled) {
        _message = error.message;
      }
    } catch (_) {
      if (_accept(token)) _message = '搜索设备失败，请检查网络后重试';
    } finally {
      token.cancel();
      if (identical(_search, token)) {
        _search = null;
        searching = false;
        _notify();
      }
    }
  }

  void closePicker() {
    _search?.cancel();
    _search = null;
    searching = false;
    if (_pickerOperation && !isCasting) _operation?.cancel();
    _notify();
  }

  void disconnect() {
    if (!isCasting) return;
    _generation++;
    _operation?.cancel();
    _operation = null;
    _pickerOperation = false;
    _cancelPoll();
    _clearHandoff();
    busy = false;
    _stopUnconfirmed = false;
    _preferredQuality = null;
    _pollMessage = null;
    _message = '已断开投屏控制，电视可能仍在播放';
    _notify();
  }

  void _clearHandoff() {
    _advance?.cancel();
    _handoff?.clearSeek();
    _handoff?.clearTransport();
    _handoff = null;
  }

  Future<void> connect(CastDevice device) async {
    final previous = _handoff;
    if (previous != null &&
        previous.device.id == device.id &&
        previous.transport != CastingTransport.stopped &&
        previous.transport != CastingTransport.ended) {
      return;
    }
    final latest = initialRequest;
    final next = previous == null
        ? (latest == null ? _initialRequest : latest())
        : _requestAtRemotePosition(previous);
    if (next == null) return;
    final unconfirmedPosition =
        previous != null &&
        !next.isLive &&
        (previous.position == null || previous.pendingSeek != null);
    await _run((token) async {
      final changed = await _load(
        device,
        next,
        previous?.title ?? _initialTitle,
        token,
        play: previous?.wantsPlayback ?? true,
        pauseLocalAfterHandoff: true,
      );
      if (changed && unconfirmedPosition) {
        _message ??= '电视的最新播放位置未确认，已尝试从上一次已知位置继续';
      }
      return changed;
    }, picker: previous == null);
  }

  CastMediaRequest _requestAtRemotePosition(_CastHandoff previous) =>
      previous.request.copyWith(
        position:
            previous.position ??
            previous.lastConfirmedPosition ??
            previous.request.position,
        quality: _preferredQuality ?? previous.quality,
        danmakuEnabled: previous.danmakuEnabled,
      );

  Future<bool> replaceMedia(
    CastMediaRequest next,
    String title, {
    int? expectedGeneration,
    bool Function()? mayCommit,
    RequestCancellation? advance,
  }) async {
    final current = _handoff;
    if (current == null ||
        current.request.isLive ||
        next.isLive ||
        expectedGeneration != null && expectedGeneration != generation) {
      return false;
    }
    final request = next.copyWith(
      quality: _preferredQuality ?? current.quality ?? current.request.quality,
      danmakuEnabled: current.danmakuEnabled,
    );
    if (advance != null) {
      if (!_accept(advance) || !identical(_advance, advance)) return false;
      // Keep polling and accepting remote controls while fetching the next URL.
      final media = await mediaRepository.resolve(
        request,
        includeReceiverDanmaku: current.device.bilibiliService != null,
        cancellation: advance,
      );
      if (!_accept(advance) || mayCommit?.call() == false) return false;
      return _run(
        (token) => _handoffMedia(
          current.device,
          media,
          title,
          token,
          play: true,
          continueOnReceiver: true,
        ),
      );
    }
    return _run(
      (token) => _load(
        current.device,
        request,
        title,
        token,
        play: current.wantsPlayback,
        mayCommit: mayCommit,
      ),
    );
  }

  Future<void> setReceiverDanmaku(bool enabled) async {
    final current = _handoff;
    if (current == null ||
        !canSetReceiverDanmaku ||
        current.danmakuEnabled == enabled) {
      return;
    }
    await _run((token) async {
      await deviceRepository.setDanmaku(
        current.device,
        enabled,
        cancellation: token,
      );
      if (!_accept(token)) return false;
      current.danmakuEnabled = enabled;
      return true;
    });
  }

  Future<void> changeQuality(int quality) async {
    final current = _handoff;
    if (current == null ||
        !canChangeQuality ||
        current.quality == quality ||
        !qualities.any((option) => option.quality == quality)) {
      return;
    }
    await _run((token) async {
      final changed = await _load(
        current.device,
        _requestAtRemotePosition(current).copyWith(quality: quality),
        current.title,
        token,
        play: current.wantsPlayback,
      );
      if (changed) _preferredQuality = quality;
      return changed;
    });
  }

  Future<bool> _load(
    CastDevice device,
    CastMediaRequest request,
    String title,
    RequestCancellation token, {
    required bool play,
    bool pauseLocalAfterHandoff = false,
    bool Function()? mayCommit,
  }) async {
    // Resolve before stopping the current renderer. A failed read leaves its
    // transport intact and old signed media addresses are never reused.
    final media = await mediaRepository.resolve(
      request,
      includeReceiverDanmaku: device.bilibiliService != null,
      cancellation: token,
    );
    if (!_accept(token) || mayCommit?.call() == false) return false;
    return _handoffMedia(
      device,
      media,
      title,
      token,
      play: play,
      pauseLocalAfterHandoff: pauseLocalAfterHandoff,
    );
  }

  Future<bool> _handoffMedia(
    CastDevice device,
    CastMedia media,
    String title,
    RequestCancellation token, {
    required bool play,
    bool pauseLocalAfterHandoff = false,
    bool continueOnReceiver = false,
  }) async {
    final request = media.request;
    if (_handoff case final previous?) {
      if (!continueOnReceiver &&
          previous.transport != CastingTransport.ended &&
          previous.transport != CastingTransport.stopped) {
        await _stop(previous.device, token);
        if (!_accept(token)) return false;
      }
      _clearHandoff();
    }
    await deviceRepository.setMedia(device, media, title, cancellation: token);
    if (!_accept(token)) return false;
    await deviceRepository.command(
      device,
      CastCommand.play,
      cancellation: token,
    );
    if (!_accept(token)) return false;
    final current = _CastHandoff(device, media, title)
      ..awaitingStartUntil = _now() + _confirmationWindow;
    _handoff = current;
    _failedPolls = 0;
    _stopUnconfirmed = false;
    _pollMessage = null;
    if (pauseLocalAfterHandoff) await pauseLocal();
    if (!_accept(token)) return false;

    if (!request.isLive && request.position > Duration.zero) {
      try {
        if (media.receiverDanmaku) {
          // Cloud TV consumes the initial position from its direct metadata.
          // A second seek while it is opening the stream can reset that seek.
          _watchSeek(current, _CastConfirmation(request.position));
        } else {
          await _seekTo(current, request.position, token);
        }
      } catch (_) {
        if (_accept(token)) {
          _message = '投屏已开始，电视未确认恢复到原播放位置';
        }
      }
    }
    if (!_accept(token)) return false;
    if (!play) {
      try {
        await _writeTransport(current, CastCommand.pause, token);
        if (!_accept(token)) return false;
      } catch (_) {
        if (_accept(token)) _message = '投屏已开始，电视未确认暂停';
      }
    }
    if (media.receiverDanmaku && _accept(token)) {
      try {
        await deviceRepository.setDanmaku(
          device,
          request.danmakuEnabled,
          cancellation: token,
        );
        if (_accept(token)) current.danmakuEnabled = request.danmakuEnabled;
      } catch (_) {
        if (_accept(token)) {
          _message ??= '投屏已开始，电视弹幕设置未确认，请使用电视遥控器调整';
        }
      }
    }
    return _accept(token);
  }

  Future<void> seek(Duration position) async {
    final current = _handoff;
    if (current == null || !canSeek || position < Duration.zero) return;
    final end = duration;
    if (end != null && position > end) position = end;
    await _run((token) async {
      await _seekTo(current, position, token);
      return _accept(token);
    });
  }

  Future<void> _seekTo(
    _CastHandoff current,
    Duration target,
    RequestCancellation token,
  ) async {
    final pending = _CastConfirmation(target);
    current.clearSeek();
    current.pendingSeek = pending;
    current.needsForwardProgress = true;
    _notify();
    try {
      if (!_accept(token) || !identical(_handoff, current)) return;
      await deviceRepository.seek(
        current.device,
        target,
        media: current.media,
        cancellation: token,
      );
      if (_accept(token)) _watchSeek(current, pending);
    } catch (_) {
      if (identical(current.pendingSeek, pending)) current.clearSeek();
      rethrow;
    }
  }

  void _watchSeek(_CastHandoff current, _CastConfirmation<Duration> pending) {
    current.pendingSeek = pending;
    pending.acknowledgedAt = _now();
    pending.expiry = Timer(_confirmationWindow, () {
      if (!_current ||
          !identical(_handoff, current) ||
          !identical(current.pendingSeek, pending)) {
        return;
      }
      current.clearSeek();
      _message = '电视未确认播放位置，请重试跳转';
      _notify();
    });
  }

  Future<void> control(CastCommand command) async {
    final current = _handoff;
    if (current == null) return;
    await _run((token) async {
      if (command == CastCommand.stop) {
        await _stop(current.device, token);
        if (!_accept(token)) return false;
        _clearHandoff();
        _pollMessage = null;
        _preferredQuality = null;
      } else {
        await _writeTransport(current, command, token);
      }
      return _accept(token);
    });
  }

  Future<void> _writeTransport(
    _CastHandoff current,
    CastCommand command,
    RequestCancellation token,
  ) async {
    final target = command == CastCommand.play
        ? CastingTransport.playing
        : CastingTransport.paused;
    final pending = _CastConfirmation(target);
    current.clearTransport();
    current.pendingTransport = pending;
    current.sawPlayback = false;
    _notify();
    try {
      await deviceRepository.command(
        current.device,
        command,
        cancellation: token,
      );
      if (!_accept(token)) return;
      pending.expiry = Timer(_confirmationWindow, () {
        if (!_current ||
            !identical(_handoff, current) ||
            !identical(current.pendingTransport, pending)) {
          return;
        }
        current.clearTransport();
        _message = target == CastingTransport.paused ? '电视未确认暂停' : '电视未确认继续播放';
        _notify();
      });
    } catch (_) {
      if (identical(current.pendingTransport, pending)) {
        current.clearTransport();
      }
      rethrow;
    }
  }

  Future<void> _stop(CastDevice device, RequestCancellation token) async {
    _stopUnconfirmed = true;
    _handoff?.sawPlayback = false;
    await deviceRepository.command(
      device,
      CastCommand.stop,
      cancellation: token,
    );
    if (_accept(token)) _stopUnconfirmed = false;
  }

  Future<bool> _run(
    Future<bool> Function(RequestCancellation) action, {
    bool picker = false,
  }) async {
    if (!_current || busy) return false;
    final token = RequestCancellation();
    _operation = token;
    _pickerOperation = picker;
    _generation++;
    _advance?.cancel();
    _handoff?.tailOffered = false;
    _handoff?.lastPlaying = null;
    _handoff?.receiverTail = null;
    _cancelPoll();
    busy = true;
    _message = null;
    _notify();
    try {
      if (!_accept(token)) return false;
      return await action(token);
    } on AppFailure catch (error) {
      if (_accept(token) && error.kind != AppFailureKind.cancelled) {
        _message = error.message;
      }
      return false;
    } catch (_) {
      if (_accept(token)) _message = '投屏操作失败，请在电视上检查播放状态后重试';
      return false;
    } finally {
      token.cancel();
      if (identical(_operation, token)) {
        _operation = null;
        _pickerOperation = false;
        busy = false;
        _schedulePoll();
        _notify();
      }
    }
  }

  void _cancelPoll() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _poll?.cancel();
  }

  void _schedulePoll() {
    if (!_current ||
        !isCasting ||
        busy ||
        _poll != null ||
        _pollTimer != null) {
      return;
    }
    final delay = switch (_failedPolls) {
      0 => pollInterval,
      1 => pollInterval * 2,
      2 => pollInterval * 4,
      _ => const Duration(seconds: 15),
    };
    _pollTimer = Timer(delay, () {
      _pollTimer = null;
      unawaited(_readRemoteStatus());
    });
  }

  Future<void> _readRemoteStatus() async {
    final current = _handoff;
    if (!_current || current == null || busy || _poll != null) return;
    final token = RequestCancellation();
    final generation = _generation;
    _poll = token;
    var completed = false;
    try {
      final status = await deviceRepository.readStatus(
        current.device,
        media: current.media,
        cancellation: token,
      );
      if (!_accept(token) || _generation != generation) return;
      _failedPolls = 0;
      _pollMessage = null;
      completed = _applyStatus(current, status);
    } on AppFailure catch (error) {
      if (_accept(token) && error.kind != AppFailureKind.cancelled) {
        _statusReadFailed(current);
      }
    } catch (_) {
      if (_accept(token)) _statusReadFailed(current);
    } finally {
      token.cancel();
      _poll = null;
      _schedulePoll();
      _notify();
    }
    final advanceRequested = onAdvanceRequested;
    if (!_current || _generation != generation || advanceRequested == null) {
      return;
    }
    // Cloud TV can close the projection activity before a terminal SOAP poll.
    // Offer the verified playing tail once, without marking the item ended.
    final offerTail =
        !current.tailOffered &&
        current.transport == CastingTransport.playing &&
        _recentReceiverTail(current, _now()) != null;
    if ((completed || offerTail) && _advance?.isCancelled != false) {
      if (offerTail) current.tailOffered = true;
      final advance = _advance = RequestCancellation();
      try {
        await advanceRequested(current.request, advance);
      } catch (error) {
        if (_accept(advance)) {
          _message = error is AppFailure ? error.message : '无法继续投屏下一集，请手动选集';
          _notify();
        }
      } finally {
        advance.cancel();
        if (identical(_advance, advance)) _advance = null;
      }
    }
  }

  void _statusReadFailed(_CastHandoff current) {
    if (current.transport != CastingTransport.ended) _advance?.cancel();
    current.lastPlaying = null;
    current.receiverTail = null;
    if (_failedPolls < 3) _failedPolls++;
    if (_failedPolls == 3) _pollMessage = '暂时无法读取电视播放状态，请检查设备连接';
  }

  bool _applyStatus(_CastHandoff current, CastRemoteStatus status) {
    final uri = status.currentUri;
    final matches =
        status.matchesMedia ?? (uri == null ? null : uri == current.media.uri);
    if (matches == false) {
      current.lastPlaying = null;
      current.receiverTail = null;
      current.sawPlayback = false;
      if (current.verifiedMedia) {
        _generation++;
        _clearHandoff();
        _message = '电视已切换到其他内容，当前投屏已断开';
      }
      return false;
    }
    current.verifiedMedia |= matches == true;
    final now = _now();
    if (current.awaitingStartUntil case final deadline?) {
      // Immediately after Play some receivers still report an empty old slot.
      // Keep the pause action until the new player appears or setup times out.
      if (now < deadline &&
          (status.avTransportSlotCleared ||
              matches == null &&
                  (status.transport == CastTransportState.noMedia ||
                      status.transport == CastTransportState.stopped))) {
        current.transport = CastingTransport.transitioning;
        return false;
      }
      if (matches == true ||
          now >= deadline ||
          status.transport == CastTransportState.playing ||
          status.transport == CastTransportState.paused) {
        current.awaitingStartUntil = null;
      }
    }
    if (current.media.receiverDanmaku) {
      current.danmakuEnabled = status.danmakuEnabled ?? current.danmakuEnabled;
    }
    final last = current.lastPlaying;
    current.lastPlaying = null;
    final receiverTail = _recentReceiverTail(current, now);
    current.receiverTail = null;
    // GetPlayInfo can still report the previous active state or return Stop
    // during the same poll in which AVTransport has cleared its media slot.
    if (status.avTransportSlotCleared) {
      if (receiverTail != null &&
          !current.completionSent &&
          _couldReachTail(receiverTail, now)) {
        return _complete(current);
      }
      if (status.transport != CastTransportState.completed) {
        if (current.transport != CastingTransport.ended &&
            current.pendingSeek == null &&
            current.pendingTransport == null) {
          _advance?.cancel();
          current.transport = CastingTransport.stopped;
          current.canSeek = false;
          current.position = null;
          current.sawPlayback = false;
        }
        return false;
      }
    }
    if (status.transport == CastTransportState.playing ||
        status.transport == CastTransportState.paused ||
        status.transport == CastTransportState.stopped ||
        status.transport == CastTransportState.noMedia ||
        status.transport == CastTransportState.completed) {
      current.canSeek = status.canSeek;
    }
    if (status.duration case final total? when total > Duration.zero) {
      current.duration = total;
    }
    final position = _confirmPosition(
      current,
      status,
      now,
      identityConfirmed: matches == true,
    );
    final emptyTimeline =
        uri == null &&
        (status.position == null || status.position == Duration.zero) &&
        (status.duration == null || status.duration == Duration.zero);
    if (position != null &&
        (status.transport == CastTransportState.playing ||
            status.transport == CastTransportState.paused)) {
      current.position = position;
      current.lastConfirmedPosition = position;
      current.verifiedPositionAt = matches == true ? now : null;
    }
    if (current.pendingTransport case final pending?) {
      final expected = pending.target == CastingTransport.playing
          ? CastTransportState.playing
          : CastTransportState.paused;
      if (status.transport != expected) return false;
      current.clearTransport();
      if (expected == CastTransportState.playing) {
        current.completionSent = false;
      }
    }
    switch (status.transport) {
      case CastTransportState.playing:
        if (current.transport == CastingTransport.ended) {
          // The same item can be restarted from the TV during queue lookup.
          _advance?.cancel();
          current.completionSent = false;
        }
        current.transport = CastingTransport.playing;
        current.intendsPlay = true;
        current.sawPlayback |= matches == true;
        final duration = current.duration;
        if (matches == true && position != null && duration != null) {
          _samplePlaying(
            current,
            last,
            position: position,
            duration: duration,
            now: now,
            remoteDuration: status.duration == duration,
          );
          if (receiverTail != null &&
              receiverTail.sample.position == position &&
              receiverTail.sample.duration == status.duration) {
            // Whole-second clocks can repeat their final position. Keep the
            // previous proof at its original time rather than refreshing it.
            current.receiverTail ??= receiverTail;
          }
        }
        if (_recentReceiverTail(current, now) == null &&
            !current.completionSent) {
          _advance?.cancel();
          current.tailOffered = false;
        }
      case CastTransportState.paused:
        _advance?.cancel();
        current.tailOffered = false;
        current.transport = CastingTransport.paused;
        current.intendsPlay = false;
        current.sawPlayback = false;
      case CastTransportState.transitioning:
        current.transport = CastingTransport.transitioning;
        if (emptyTimeline && !status.explicitlyStopped) {
          current.receiverTail = receiverTail;
        }
      case CastTransportState.stopped ||
          CastTransportState.noMedia ||
          CastTransportState.completed:
        if (current.transport == CastingTransport.ended ||
            current.pendingSeek != null) {
          return false;
        }
        final explicitCompletion =
            status.transport == CastTransportState.completed &&
            matches == true &&
            (current.sawPlayback || receiverTail != null);
        final inferredCompletion =
            status.transport == CastTransportState.stopped &&
            !status.explicitlyStopped &&
            last != null &&
            current.duration == last.duration &&
            (!current.media.receiverDanmaku ||
                matches == true &&
                    position != null &&
                    position >= last.duration) &&
            _reachedEnd(last, position, now);
        current.sawPlayback = false;
        if (!current.completionSent &&
            !current.needsForwardProgress &&
            !current.request.isLive &&
            (explicitCompletion || inferredCompletion)) {
          return _complete(current);
        }
        final possibleRelease =
            status.transport == CastTransportState.stopped ||
            status.transport == CastTransportState.noMedia && emptyTimeline;
        if (possibleRelease &&
            current.transport != CastingTransport.stopped &&
            (receiverTail == null || !_couldReachTail(receiverTail, now))) {
          _advance?.cancel();
        }
        if (possibleRelease &&
            receiverTail != null &&
            _couldReachTail(receiverTail, now) &&
            (status.duration == null ||
                status.duration == Duration.zero ||
                status.duration == receiverTail.sample.duration) &&
            (position == null ||
                position == Duration.zero ||
                position >=
                        receiverTail.sample.position -
                            const Duration(seconds: 1) &&
                    position <=
                        receiverTail.sample.duration +
                            const Duration(seconds: 1))) {
          current.receiverTail = (
            sample: receiverTail.sample,
            rate: receiverTail.rate,
            stoppedAt: receiverTail.stoppedAt ?? now,
          );
        }
        current.transport = CastingTransport.stopped;
        current.position = position;
      case CastTransportState.unknown:
        if (emptyTimeline && !status.explicitlyStopped) {
          current.receiverTail = receiverTail;
        }
        if (position != null) {
          current.position = position;
          current.verifiedPositionAt = null;
        }
    }
    return false;
  }

  bool _complete(_CastHandoff current) {
    current.transport = CastingTransport.ended;
    current.canSeek = false;
    current.intendsPlay = true;
    current.position = current.duration ?? current.position;
    current.completionSent = true;
    return true;
  }

  Duration? _confirmPosition(
    _CastHandoff current,
    CastRemoteStatus status,
    Duration now, {
    required bool identityConfirmed,
  }) {
    final position = status.position;
    final pending = current.pendingSeek;
    if (pending == null) return position;
    final sentAt = pending.acknowledgedAt;
    final playing = status.transport == CastTransportState.playing;
    if (position == null ||
        sentAt == null ||
        !playing && status.transport != CastTransportState.paused) {
      return null;
    }
    final target = pending.target;
    final previous = current.position;
    if (previous != null && target.inSeconds != previous.inSeconds) {
      if (target > previous && position.inSeconds <= previous.inSeconds ||
          target < previous && position.inSeconds >= previous.inSeconds) {
        return null;
      }
    }
    // Standard REL_TIME is only precise to a second. A playing TV may also
    // have advanced while the status request was in flight.
    const precision = Duration(seconds: 1);
    final advancedSinceSeek = playing
        ? (now - sentAt) * current.maximumExpectedRate
        : Duration.zero;
    if (position > target + precision + advancedSinceSeek) {
      return null;
    }
    final wireTarget = Duration(seconds: target.inSeconds);
    if (position < wireTarget) {
      final observedAt = current.verifiedPositionAt;
      if (!current.media.receiverDanmaku ||
          !identityConfirmed ||
          position < wireTarget - precision ||
          previous == null ||
          observedAt == null) {
        return null;
      }
      // A nearby keyframe can land before the requested second. Require
      // evidence of a jump, so normal advancement or a stale sample from
      // the old timeline cannot confirm a forward seek early.
      final oldAdvance = current.intendsPlay
          ? (now - observedAt) * current.maximumExpectedRate
          : Duration.zero;
      if (target > previous
          ? position <= previous + oldAdvance + precision
          : position >= previous - precision) {
        return null;
      }
    }
    current.clearSeek();
    return position;
  }

  void _samplePlaying(
    _CastHandoff current,
    _PlayingSample? last, {
    required Duration position,
    required Duration duration,
    required Duration now,
    required bool remoteDuration,
  }) {
    var advanced = false;
    var measuredRate = 1.0;
    if (last != null && last.duration == duration) {
      final elapsed = now - last.time;
      final progress = position - last.position;
      // The interval starts after the preceding SOAP reads finish. A slow
      // receiver can take more than a second to serve a complete status poll.
      if (!elapsed.isNegative &&
          (elapsed <= pollInterval * 2 ||
              current.media.receiverDanmaku &&
                  elapsed <= const Duration(seconds: 5))) {
        if (progress.isNegative ||
            progress >
                elapsed * current.maximumExpectedRate +
                    const Duration(seconds: 1)) {
          // An outside seek or a discontinuous read breaks the EOF evidence.
          current.needsForwardProgress = true;
          return;
        }
        advanced = progress > Duration.zero;
        if (advanced && elapsed > Duration.zero) {
          measuredRate = (progress.inMicroseconds / elapsed.inMicroseconds)
              .clamp(1.0, current.maximumExpectedRate);
        }
      }
    }
    if (advanced) current.needsForwardProgress = false;
    final sample = _PlayingSample(
      position: position,
      duration: duration,
      time: now,
      advanced: advanced,
      remoteDuration: remoteDuration,
    );
    current.lastPlaying = sample;
    if (current.media.receiverDanmaku &&
        advanced &&
        remoteDuration &&
        last?.remoteDuration == true) {
      current.receiverTail = (
        sample: sample,
        rate: measuredRate,
        stoppedAt: null,
      );
    }
  }

  _ReceiverTail? _recentReceiverTail(_CastHandoff current, Duration now) {
    final tail = current.receiverTail;
    if (tail == null ||
        current.request.isLive ||
        current.needsForwardProgress ||
        current.pendingSeek != null ||
        current.pendingTransport != null) {
      return null;
    }
    final age = now - tail.sample.time;
    final remaining = tail.sample.duration - tail.sample.position;
    // Allow the STOPPED-to-empty transition and SOAP latency. Carrying the
    // sample through a transition does not make the observation newer.
    return !age.isNegative &&
            age <= pollInterval * 3 &&
            remaining >= const Duration(seconds: -1) &&
            remaining <= const Duration(seconds: 3)
        ? tail
        : null;
  }

  bool _couldReachTail(_ReceiverTail tail, Duration now) {
    final remaining = tail.sample.duration - tail.sample.position;
    final playbackTime = (tail.stoppedAt ?? now) - tail.sample.time;
    // The transport may report positions in whole seconds. Time spent in
    // STOPPED before its slot is cleared cannot count as playback.
    return remaining <= playbackTime * tail.rate + const Duration(seconds: 1);
  }

  bool _reachedEnd(_PlayingSample last, Duration? position, Duration now) {
    final remaining = last.duration - last.position;
    final elapsed = now - last.time;
    if (elapsed.isNegative || elapsed > pollInterval * 2) return false;
    if (remaining <= Duration.zero) return true;
    if (position != null && position >= last.duration) {
      // RelTime may be reported in whole seconds. A final sample can verify a
      // small rounding difference, but cannot explain a large forward jump.
      return remaining <= elapsed + const Duration(seconds: 1);
    }
    // Some renderers reset RelTime on STOPPED. Only infer the end when the
    // immediately preceding samples advanced and elapsed playback covers the
    // final interval. No inference after paused, missing or unrelated samples.
    return last.advanced &&
        (position == null || position == Duration.zero) &&
        remaining <= elapsed;
  }

  @override
  void dispose() {
    _disposed = true;
    _advance?.cancel();
    source.removeListener(_sourceChanged);
    _untrack();
    _lifetime.cancel();
    super.dispose();
  }
}

final class _CastHandoff {
  _CastHandoff(this.device, this.media, this.title) : duration = media.duration;

  final CastDevice device;
  final CastMedia media;
  final String title;
  CastMediaRequest get request => media.request;
  int? get quality => media.quality;
  List<CastQuality> get qualities => media.qualities;
  // Nirvana metadata requests a rate, but the receiver can still play at 1x.
  // Use the larger rate to bound samples, never to predict completion.
  double get maximumExpectedRate {
    final speed = request.speed;
    return media.receiverDanmaku && speed.isFinite && speed > 1 ? speed : 1;
  }

  CastingTransport transport = CastingTransport.playing;
  CastingTransport get displayTransport =>
      pendingTransport?.target ?? transport;
  Duration? position, duration, lastConfirmedPosition, verifiedPositionAt;
  bool? danmakuEnabled;
  bool intendsPlay = true, canSeek = false, verifiedMedia = false;
  bool get wantsPlayback => pendingTransport?.target == CastingTransport.paused
      ? false
      : pendingTransport != null || intendsPlay;
  bool sawPlayback = false;
  Duration? awaitingStartUntil;
  bool completionSent = false, needsForwardProgress = false;
  bool tailOffered = false;
  _PlayingSample? lastPlaying;
  _ReceiverTail? receiverTail;
  _CastConfirmation<Duration>? pendingSeek;
  _CastConfirmation<CastingTransport>? pendingTransport;

  void clearSeek() {
    pendingSeek?.expiry?.cancel();
    pendingSeek = null;
  }

  void clearTransport() {
    pendingTransport?.expiry?.cancel();
    pendingTransport = null;
  }
}

final class _CastConfirmation<T> {
  _CastConfirmation(this.target);

  final T target;
  Duration? acknowledgedAt;
  Timer? expiry;
}

final class _PlayingSample {
  const _PlayingSample({
    required this.position,
    required this.duration,
    required this.time,
    required this.advanced,
    required this.remoteDuration,
  });

  final Duration position, duration, time;
  final bool advanced, remoteDuration;
}

typedef _ReceiverTail = ({
  _PlayingSample sample,
  double rate,
  Duration? stoppedAt,
});
