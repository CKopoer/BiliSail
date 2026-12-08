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
  Duration? get position =>
      _handoff?.queuedSeek ??
      _handoff?.pendingSeek?.target ??
      confirmedPosition;
  bool get canScrub {
    final current = _handoff;
    if (current == null || current.request.isLive) return false;
    final starting = current.awaitingStartUntil;
    final awaitingEpisode =
        current.changedEpisode &&
        starting != null &&
        _now() < starting &&
        (current.duration ?? Duration.zero) > Duration.zero;
    return (canSeek || awaitingEpisode) && (!busy || current.writingSeek);
  }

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
    _handoff?.qualityCheck?.cancel();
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
      if (!_accept(advance) || !await _waitForPlaybackEnd(current, advance)) {
        return false;
      }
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
        continueOnReceiver: current.media.receiverDanmaku,
      ),
    );
  }

  Future<bool> _waitForPlaybackEnd(
    _CastHandoff current,
    RequestCancellation advance,
  ) async {
    bool reachedEnd() {
      if (current.transport == CastingTransport.ended) return true;
      final tail = _recentReceiverTail(current, _now());
      return current.transport == CastingTransport.playing &&
          tail != null &&
          tail.sample.position >= tail.sample.duration;
    }

    if (reachedEnd()) return true;
    final ready = Completer<bool>();
    void check() {
      if (!ready.isCompleted && reachedEnd()) ready.complete(true);
    }

    final unlink = advance.onCancel(() {
      if (!ready.isCompleted) ready.complete(false);
    });
    addListener(check);
    try {
      // Discard the prefetched URL if the receiver stalls. Elapsed time
      // alone never authorizes replacing the currently playing item.
      return await ready.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          current.tailOffered = false;
          return false;
        },
      );
    } finally {
      unlink();
      removeListener(check);
    }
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

  /// Check advertised VOD renditions only when the remote menu is opened.
  Future<List<CastQuality>> availableQualities() async {
    final current = _handoff;
    if (current == null || !_current) return const [];
    if (current.request.isLive) return current.qualities;
    final token = RequestCancellation();
    current.qualityCheck?.cancel();
    current.qualityCheck = token;
    final candidates = current.qualities
        .where(
          (option) =>
              option.quality != current.quality &&
              !current.qualityAvailability.containsKey(option.quality),
        )
        .toList();
    var incomplete = false;
    final deadline = Timer(const Duration(seconds: 8), () {
      incomplete = true;
      token.cancel();
    });
    Future<void> check(CastQuality option) async {
      try {
        final resolved = await mediaRepository.resolve(
          current.request.copyWith(quality: option.quality),
          includeReceiverDanmaku: current.media.receiverDanmaku,
          cancellation: token,
        );
        if (_accept(token)) {
          current.qualityAvailability[option.quality] =
              resolved.quality == option.quality;
        }
      } on AppFailure catch (error) {
        if (!_accept(token)) return;
        if (error.kind == AppFailureKind.permission ||
            error.kind == AppFailureKind.playback ||
            error.kind == AppFailureKind.notFound) {
          current.qualityAvailability[option.quality] = false;
        } else {
          incomplete = true;
        }
      } catch (_) {
        incomplete = true;
      }
    }

    try {
      // Bound concurrent signed reads, independently of television controls.
      for (var i = 0; i < candidates.length && _accept(token); i += 2) {
        await Future.wait(candidates.skip(i).take(2).map(check));
      }
      if (!_current ||
          !identical(current, _handoff) ||
          !identical(token, current.qualityCheck)) {
        return const [];
      }
      const retryMessage = '部分投屏清晰度未能确认，可重新打开菜单重试';
      if (incomplete) {
        _message = retryMessage;
      } else if (_message == retryMessage) {
        _message = null;
      }
      return [
        for (final option in current.qualities)
          if (option.quality == current.quality ||
              current.qualityAvailability[option.quality] == true)
            option,
      ];
    } finally {
      deadline.cancel();
      token.cancel();
      if (identical(token, current.qualityCheck)) current.qualityCheck = null;
      _notify();
    }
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
      final media = await mediaRepository.resolve(
        _requestAtRemotePosition(current).copyWith(quality: quality),
        includeReceiverDanmaku: current.media.receiverDanmaku,
        cancellation: token,
      );
      if (!_accept(token)) return false;
      if (media.quality == current.quality &&
          (media.quality != null || media.uri == current.media.uri)) {
        current.qualityAvailability.remove(quality);
        _message = '投屏源未提供所选清晰度，已保留当前画质';
        return false;
      }
      final changed = await _handoffMedia(
        current.device,
        media,
        current.title,
        token,
        play: current.wantsPlayback,
        continueOnReceiver: media.receiverDanmaku,
      );
      if (changed) {
        _preferredQuality = quality;
        if (media.quality != null && media.quality != quality) {
          _message ??= '投屏源未提供所选清晰度，已切换到可用画质';
        }
      }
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
    bool continueOnReceiver = false,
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
      continueOnReceiver: continueOnReceiver,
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
    final replacingCloudStream = continueOnReceiver && media.receiverDanmaku;
    final previousMedia = _handoff?.device.id == device.id
        ? _handoff?.media
        : null;
    if (_handoff case final previous?) {
      if (!continueOnReceiver &&
          previous.transport != CastingTransport.ended &&
          previous.transport != CastingTransport.stopped) {
        await _stop(previous.device, token);
        if (!_accept(token)) return false;
      }
      if (!replacingCloudStream) _clearHandoff();
    }
    await deviceRepository.setMedia(device, media, title, cancellation: token);
    if (!_accept(token)) return false;
    final current = _CastHandoff(device, media, title, previousMedia)
      ..awaitingStartUntil = _now() + _confirmationWindow;
    current.replacementUntil = current.awaitingStartUntil;
    if (replacingCloudStream) {
      // Cloud TV launches the replacement on SetAVTransportURI. Keep control
      // of that slot even if the following Play acknowledgement is lost.
      _clearHandoff();
      _handoff = current;
    }
    await deviceRepository.command(
      device,
      CastCommand.play,
      cancellation: token,
    );
    if (!_accept(token)) return false;
    current.awaitingStartUntil = _now() + _confirmationWindow;
    current.replacementUntil = current.awaitingStartUntil;
    _handoff = current;
    _failedPolls = 0;
    _stopUnconfirmed = false;
    _pollMessage = null;
    if (pauseLocalAfterHandoff) await pauseLocal();
    if (!_accept(token)) return false;

    if (!request.isLive && request.position > Duration.zero) {
      try {
        if (media.receiverDanmaku) {
          // Metadata is a request. The first television clock owns the slider.
          current.resumeRequestedAt = _now();
        } else {
          await _sendSeek(current, request.position, token);
        }
      } catch (_) {
        if (_accept(token)) {
          _message = '投屏已开始，电视未确认恢复到原播放位置';
        }
      }
    }
    if (!_accept(token)) return false;
    if (!play && replacingCloudStream && !request.isLive) {
      // A Pause during replacement can reach the previous player on this TV.
      final pending = _CastConfirmation(CastingTransport.paused);
      current.pendingTransport = pending;
      current.pauseOnStart = true;
      _watchTransport(current, pending);
    } else if (!play) {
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
    if (current == null || !canScrub || position < Duration.zero) return;
    position = scrubTarget(position);
    if (!canSeek) {
      // The new URL supplies its duration before the TV identifies its player.
      // Preview the latest tap now and dispatch only after a matching poll.
      current.resumeRequestedAt = null;
      current.clearSeek();
      _message = null;
      _watchSeek(current, _CastConfirmation(position));
      _notify();
      return;
    }
    if (current.writingSeek) {
      current.queuedSeek = position;
      _notify();
      return;
    }
    await _run((token) async {
      current.resumeRequestedAt = null;
      current.writingSeek = true;
      try {
        var target = position;
        while (_accept(token)) {
          current.queuedSeek = null;
          await _seekTo(current, target, token);
          final next = current.queuedSeek;
          if (next == null || next == target) break;
          target = next;
        }
        return _accept(token);
      } finally {
        current.writingSeek = false;
        current.queuedSeek = null;
      }
    });
  }

  /// DLNA and NVA seek to whole seconds. At the right edge select the
  /// last playable second, including the partial second of a fractional duration.
  Duration scrubTarget(Duration position) {
    final end = duration;
    if (end == null) return Duration(seconds: position.inSeconds);
    final lastSecond =
        (end.inMicroseconds - 1) ~/ Duration.microsecondsPerSecond;
    final seconds = position.inSeconds.clamp(0, lastSecond);
    return Duration(seconds: seconds);
  }

  Future<void> _seekTo(
    _CastHandoff current,
    Duration target,
    RequestCancellation token,
  ) async {
    final pending = _CastConfirmation(target, sentAt: _now());
    current.clearSeek();
    current.pendingSeek = pending;
    current.needsForwardProgress = true;
    _notify();
    try {
      if (!_accept(token) || !identical(_handoff, current)) return;
      await _sendSeek(current, target, token);
      if (_accept(token)) {
        _watchSeek(current, pending);
      }
    } catch (_) {
      if (identical(current.pendingSeek, pending)) current.clearSeek();
      rethrow;
    }
  }

  Future<void> _sendSeek(
    _CastHandoff current,
    Duration target,
    RequestCancellation token,
  ) => deviceRepository.seek(
    current.device,
    target,
    media: current.media,
    nvaOnly: current.nvaSeekOnly,
    cancellation: token,
  );

  void _watchSeek(_CastHandoff current, _CastConfirmation<Duration> pending) {
    current.pendingSeek = pending;
    pending.expiry = Timer(_confirmationWindow, () {
      if (!_current ||
          !identical(_handoff, current) ||
          !identical(current.pendingSeek, pending)) {
        return;
      }
      current.clearSeek();
      _message = pending.sentAt == null ? '电视尚未就绪，请重试跳转' : '电视未确认播放位置，请重试跳转';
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
        media: current.media,
        cancellation: token,
      );
      if (!_accept(token)) return;
      _watchTransport(current, pending);
    } catch (_) {
      if (identical(current.pendingTransport, pending)) {
        current.clearTransport();
      }
      rethrow;
    }
  }

  void _watchTransport(
    _CastHandoff current,
    _CastConfirmation<CastingTransport> pending,
  ) {
    pending.expiry = Timer(_confirmationWindow, () {
      if (!_current ||
          !identical(_handoff, current) ||
          !identical(current.pendingTransport, pending)) {
        return;
      }
      final alreadyPaused =
          current.pauseOnStart &&
          current.verifiedMedia &&
          current.transport == CastingTransport.paused;
      current.clearTransport();
      if (!alreadyPaused) {
        _message = pending.target == CastingTransport.paused
            ? '电视未确认暂停'
            : '电视未确认继续播放';
      }
      _notify();
    });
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
      final applied = await action(token);
      if (applied && _accept(token)) {
        // A responsive receiver should be polled before the confirmation
        // expires, even after repeated read failures triggered backoff.
        _failedPolls = 0;
        _pollMessage = null;
      }
      return applied;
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

  void _schedulePoll({Duration readTime = Duration.zero}) {
    if (!_current ||
        !isCasting ||
        busy ||
        _poll != null ||
        _pollTimer != null) {
      return;
    }
    final delay = switch (_failedPolls) {
      // Count request latency towards the sampling interval. Even a slow
      // receiver gets a quiet period between completed groups of SOAP reads.
      0 =>
        pollInterval -
            (readTime < pollInterval * .75 ? readTime : pollInterval * .75),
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
    final started = _now();
    try {
      final status = await deviceRepository.readStatus(
        current.device,
        media: current.media,
        previousMedia: current.previousMedia,
        cancellation: token,
      );
      if (!_accept(token) || _generation != generation) return;
      _failedPolls = 0;
      _pollMessage = null;
      if (current.replacementUntil case final until?
          when status.fromPreviousMedia && _now() < until) {
        return;
      }
      final uri = status.currentUri;
      final matches =
          status.matchesMedia ??
          (uri == null ? null : uri == current.media.uri);
      completed = _applyStatus(current, status, matches);
      if (current.pauseOnStart &&
          matches == true &&
          status.transport == CastTransportState.playing &&
          !status.avTransportSlotCleared) {
        await control(CastCommand.pause);
        return;
      }
      if (current.pendingSeek
          case _CastConfirmation(sentAt: null, :final target)
          when matches == true &&
              current.canSeek &&
              !current.pauseOnStart &&
              !status.avTransportSlotCleared &&
              (status.transport == CastTransportState.playing ||
                  status.transport == CastTransportState.paused)) {
        await seek(target);
        return;
      }
      if (current.resumeRequestedAt case final requestedAt?
          when identical(current, _handoff) && !current.pauseOnStart) {
        await _restoreStartPosition(
          current,
          status,
          matches == true,
          requestedAt,
        );
      }
    } on AppFailure catch (error) {
      if (_accept(token) && error.kind != AppFailureKind.cancelled) {
        _statusReadFailed(current);
      }
    } catch (_) {
      if (_accept(token)) _statusReadFailed(current);
    } finally {
      token.cancel();
      _poll = null;
      _schedulePoll(readTime: _now() - started);
      _notify();
    }
    final advanceRequested = onAdvanceRequested;
    if (!_current || _generation != generation || advanceRequested == null) {
      return;
    }
    // Start fetching in the tail. replaceMedia waits for the actual end
    // before sending the next URL to the TV.
    final offerTail =
        !current.tailOffered &&
        (!current.scrubbedTail || current.position == current.duration) &&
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

  Future<void> _restoreStartPosition(
    _CastHandoff current,
    CastRemoteStatus status,
    bool matches,
    Duration requestedAt,
  ) async {
    final elapsed = _now() - requestedAt;
    if (elapsed > const Duration(minutes: 1) ||
        current.transport == CastingTransport.stopped ||
        current.transport == CastingTransport.ended) {
      current.resumeRequestedAt = null;
      return;
    }
    final position = status.position;
    final duration = status.duration ?? current.duration;
    final playing = status.transport == CastTransportState.playing;
    if (!matches ||
        status.avTransportSlotCleared ||
        position == null ||
        duration == null ||
        !playing && status.transport != CastTransportState.paused) {
      return;
    }
    final target = Duration(seconds: current.request.position.inSeconds);
    const precision = Duration(seconds: 1);
    if (target >= duration ||
        position >= target - precision &&
            position <=
                target + precision + elapsed * current.maximumExpectedRate) {
      current.resumeRequestedAt = null;
      return;
    }
    // A playing clock above zero means the receiver has opened the stream.
    // A paused player can stay at zero indefinitely and is already seekable.
    if (!status.canSeek || playing && position == Duration.zero) {
      current.clockCandidate = (position: target, at: _now());
      return;
    }
    current.resumeRequestedAt = null;
    await _run((token) async {
      current.needsForwardProgress = true;
      await _sendSeek(current, target, token);
      if (!_accept(token)) return false;
      current.clockCandidate = (position: target, at: _now());
      return true;
    });
  }

  void _statusReadFailed(_CastHandoff current) {
    if (current.transport != CastingTransport.ended) _advance?.cancel();
    current.lastPlaying = null;
    current.receiverTail = null;
    if (_failedPolls < 3) _failedPolls++;
    if (_failedPolls == 3) _pollMessage = '暂时无法读取电视播放状态，请检查设备连接';
  }

  bool _applyStatus(
    _CastHandoff current,
    CastRemoteStatus status,
    bool? matches,
  ) {
    final uri = status.currentUri;
    final now = _now();
    if (matches == false) {
      current.lastPlaying = null;
      current.receiverTail = null;
      current.sawPlayback = false;
      final deadline = current.awaitingStartUntil;
      if (current.verifiedMedia || deadline != null && now >= deadline) {
        _generation++;
        _clearHandoff();
        _message = '电视已切换到其他内容，当前投屏已断开';
      }
      return false;
    }
    current.verifiedMedia |= matches == true;
    if (current.awaitingStartUntil case final deadline?) {
      // Immediately after Play some receivers still report an empty old slot.
      // Keep the pause action until the new player appears or setup times out.
      if (now < deadline &&
          (status.avTransportSlotCleared ||
              current.changedEpisode && matches == null ||
              matches == null &&
                  (status.transport == CastTransportState.noMedia ||
                      status.transport == CastTransportState.stopped))) {
        current.transport = CastingTransport.transitioning;
        return false;
      }
      if (matches == true && !current.changedEpisode ||
          now >= deadline ||
          status.transport == CastTransportState.playing ||
          status.transport == CastTransportState.paused) {
        current.awaitingStartUntil = null;
      }
    }
    if (current.media.receiverDanmaku) {
      current.danmakuEnabled = status.danmakuEnabled ?? current.danmakuEnabled;
    }
    if (current.pendingSeek case final pending?
        when status.transport == CastTransportState.completed) {
      // A seek into the last second can go straight to EOF between polls.
      // Require the same track's final clock and enough time since the write.
      final total = current.duration;
      final sentAt = pending.sentAt;
      if (matches == true &&
          current.sawPlayback &&
          current.wantsPlayback &&
          sentAt != null &&
          total != null &&
          status.duration == total &&
          status.position == total &&
          pending.target == scrubTarget(total) &&
          (now - sentAt) * current.maximumExpectedRate >=
              total - pending.target) {
        current.clearSeek();
        return _complete(current);
      }
      return false;
    }
    if (current.scrubbedTail &&
        status.transport == CastTransportState.completed) {
      // A terminal reply from the pre-seek clock can follow the first
      // post-seek playing samples. Keep the controls on the verified clock.
      final at = current.verifiedPositionAt;
      final position = current.position;
      final total = current.duration;
      if (at != null && position != null && total != null && matches == true) {
        final possibleProgress = (now - at) * current.maximumExpectedRate;
        if (total - position > possibleProgress + const Duration(seconds: 1)) {
          return false;
        }
        // A short ending may finish before a second playing poll arrives.
        current.needsForwardProgress = false;
      }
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
      current.nvaSeekOnly = status.nvaSeekOnly;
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
      // On replacement, the previous paused state can outlast SetURI.
      // Keep the bounded pause intent until the new player first plays.
      if (!current.pauseOnStart) current.clearTransport();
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

  Duration? _receiverPosition(
    _CastHandoff current,
    CastRemoteStatus status,
    Duration now,
  ) {
    final position = status.position;
    if (current.media.receiverDanmaku &&
        status.transport == CastTransportState.unknown) {
      return null;
    }
    if (!current.media.receiverDanmaku ||
        position == null ||
        status.transport != CastTransportState.playing &&
            status.transport != CastTransportState.paused) {
      return position;
    }
    // GetPlayInfo reads the player immediately; AVTransport publishes a
    // separate cached clock. Require a second sample for a discontinuity.
    final last = current.position;
    final lastAt = current.verifiedPositionAt;
    final candidate = current.clockCandidate;
    current.clockCandidate = null;
    bool follows(Duration anchor, Duration at) {
      final advance = status.transport == CastTransportState.playing
          ? (now - at) * current.maximumExpectedRate
          : Duration.zero;
      return position >= anchor - const Duration(seconds: 1) &&
          position <= anchor + advance + const Duration(seconds: 1);
    }

    if (last != null &&
        lastAt != null &&
        !follows(last, lastAt) &&
        (candidate == null || !follows(candidate.position, candidate.at))) {
      current.clockCandidate = (position: position, at: now);
      return null;
    }
    if (last != null &&
        status.transport == CastTransportState.playing &&
        position < last &&
        last - position < const Duration(seconds: 1)) {
      return last;
    }
    return position;
  }

  Duration? _confirmPosition(
    _CastHandoff current,
    CastRemoteStatus status,
    Duration now, {
    required bool identityConfirmed,
  }) {
    final position = status.position;
    final pending = current.pendingSeek;
    final sentAt = pending?.sentAt;
    if (pending == null || sentAt == null) {
      return _receiverPosition(current, status, now);
    }
    current.clockCandidate = null;
    final playing = status.transport == CastTransportState.playing;
    if (position == null ||
        !playing && status.transport != CastTransportState.paused) {
      return null;
    }
    final target = pending.target;
    final previous = current.position;
    // Standard REL_TIME is only precise to a second. A playing TV may also
    // have advanced while the status request was in flight.
    const precision = Duration(seconds: 1);
    final advancedSinceSeek = playing
        ? (now - sentAt) * current.maximumExpectedRate
        : Duration.zero;
    if (position > target + precision + advancedSinceSeek) {
      return null;
    }
    if (previous != null && target.inSeconds != previous.inSeconds) {
      if (target > previous && position.inSeconds <= previous.inSeconds) {
        return null;
      }
      if (target < previous && position.inSeconds >= previous.inSeconds) {
        // A short rewind can cross the old thumb again before the first poll.
        // Accept forward motion there only if it trails the old playing clock.
        final at = current.verifiedPositionAt;
        final minimumRate = current.media.receiverDanmaku
            ? current.request.speed.clamp(0.0, 1.0)
            : 1.0;
        if (!playing ||
            !identityConfirmed ||
            !current.intendsPlay ||
            at == null ||
            position <= previous ||
            previous + (now - at) * minimumRate - position < precision) {
          return null;
        }
      }
    }
    final wireTarget = Duration(seconds: target.inSeconds);
    if (position < wireTarget) {
      final observedAt = current.verifiedPositionAt;
      if (!current.media.receiverDanmaku ||
          !identityConfirmed ||
          position < wireTarget - precision) {
        return null;
      }
      if (previous == null || observedAt == null) return null;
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
    final duration = current.duration;
    current.scrubbedTail =
        duration != null && duration - target <= _confirmationWindow;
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
  _CastHandoff(this.device, this.media, this.title, this.previousMedia)
    : duration = media.duration;

  final CastDevice device;
  final CastMedia media;
  final String title;
  CastMediaRequest get request => media.request;
  int? get quality => media.quality;
  RequestCancellation? qualityCheck;
  final qualityAvailability = <int, bool>{};
  List<CastQuality> get qualities => qualityAvailability.isEmpty
      ? media.qualities
      : [
          for (final option in media.qualities)
            if (qualityAvailability[option.quality] != false) option,
        ];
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
  Duration? awaitingStartUntil, resumeRequestedAt, queuedSeek;
  final CastMedia? previousMedia;
  bool get changedEpisode =>
      previousMedia != null && previousMedia?.request.cid != request.cid;
  Duration? replacementUntil;
  ({Duration position, Duration at})? clockCandidate;
  bool writingSeek = false, pauseOnStart = false, nvaSeekOnly = false;
  bool completionSent = false, needsForwardProgress = false;
  bool tailOffered = false, scrubbedTail = false;
  _PlayingSample? lastPlaying;
  _ReceiverTail? receiverTail;
  _CastConfirmation<Duration>? pendingSeek;
  _CastConfirmation<CastingTransport>? pendingTransport;

  void clearSeek() {
    pendingSeek?.expiry?.cancel();
    pendingSeek = null;
  }

  void clearTransport() {
    pauseOnStart = false;
    pendingTransport?.expiry?.cancel();
    pendingTransport = null;
  }
}

final class _CastConfirmation<T> {
  _CastConfirmation(this.target, {this.sentAt});

  final T target;
  final Duration? sentAt;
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
