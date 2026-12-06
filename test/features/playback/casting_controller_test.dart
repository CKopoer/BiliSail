import 'dart:async';

import 'package:bilisail/features/playback/application/casting_controller.dart';
import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/casting_fakes.dart';

void main() {
  test(
    'an explicit mode change waits for re-selection and stops the old handoff',
    () async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      final tv = castDevice('tv', bilibili: true);
      expect(h.controller.receiverResolvesOnConnect, isFalse);
      await h.controller.connect(tv);
      expect(h.media.receiversResolve, [false]);
      expect(h.devices.calls, ['set:tv', 'play:tv']);

      h.controller.setReceiverResolvesOnConnect(true);
      expect(h.controller.needsReconnect, isTrue);
      expect(h.devices.calls, hasLength(2));
      await h.controller.connect(tv);
      expect(h.media.receiversResolve, [false, true]);
      expect(h.devices.calls, [
        'set:tv',
        'play:tv',
        'stop:tv',
        'set:tv',
        'play:tv',
        'danmaku:tv:true',
      ]);
      expect(h.controller.needsReconnect, isFalse);

      h.controller.setReceiverResolvesOnConnect(false);
      expect(h.controller.needsReconnect, isTrue);
      expect(h.devices.calls, hasLength(6));
      await h.controller.connect(tv);
      expect(h.media.receiversResolve, [false, true, false]);
      expect(h.devices.calls.skip(6), ['stop:tv', 'set:tv', 'play:tv']);
      expect(h.controller.needsReconnect, isFalse);
    },
  );

  test('mode cannot change while the current handoff is pending', () async {
    final h = CastingHarness();
    addTearDown(h.dispose);
    h.media.pending = Completer<Uri>();
    final connecting = h.controller.connect(castDevice('tv', bilibili: true));
    h.controller.setReceiverResolvesOnConnect(true);
    expect(h.controller.receiverResolvesOnConnect, isFalse);
    h.media.pending!.complete(Uri.parse('https://cdn.example/video.mp4'));
    await connecting;
    expect(h.devices.media.single.receiverResolves, isFalse);
    expect(h.devices.calls, ['set:tv', 'play:tv']);
  });

  test(
    'a receiver with no progress can retry the same item in direct mode',
    () async {
      final h = CastingHarness(
        request: const CastMediaRequest(
          aid: '1',
          cid: '2',
          quality: 80,
          position: Duration(seconds: 15),
        ),
      );
      addTearDown(h.dispose);
      final tv = castDevice('tv', bilibili: true);
      h.controller.setReceiverResolvesOnConnect(true);
      await h.controller.connect(tv);
      expect(h.controller.position, isNull);
      h.controller.setReceiverResolvesOnConnect(false);
      await h.controller.connect(tv);
      expect(h.controller.receiverOwnsContinuousPlayback, isFalse);
      expect(h.devices.calls, [
        'set:tv',
        'play:tv',
        'danmaku:tv:true',
        'stop:tv',
        'set:tv',
        'play:tv',
        'seek:tv:15000',
      ]);
      expect(h.controller.message, contains('最新播放位置未确认'));
    },
  );

  test(
    'unconfirmed TV danmaku switch preserves a successful handoff',
    () async {
      final h = CastingHarness(
        request: const CastMediaRequest(
          aid: '1',
          cid: '2',
          quality: 80,
          danmakuEnabled: false,
        ),
      );
      addTearDown(h.dispose);
      h.devices.failDanmaku = true;
      h.controller.setReceiverResolvesOnConnect(true);
      await h.controller.connect(castDevice('tv', bilibili: true));
      expect(h.devices.calls, ['set:tv', 'play:tv', 'danmaku:tv:false']);
      expect(h.localPauses, 1);
      expect(h.controller.selected?.id, 'tv');
      expect(h.controller.transport, CastingTransport.playing);
      expect(h.controller.message, contains('投屏已开始'));
      await h.controller.connect(castDevice('tv', bilibili: true));
      expect(h.devices.calls, hasLength(3));
    },
  );

  test(
    'Bilibili receivers resolve content while ordinary devices receive URLs',
    () async {
      final h = CastingHarness(
        request: const CastMediaRequest.live(roomId: '42', quality: 400),
      );
      addTearDown(h.dispose);
      h.controller.setReceiverResolvesOnConnect(true);
      await h.controller.connect(castDevice('tv', bilibili: true));
      await h.controller.connect(castDevice('dlna'));
      expect(h.media.receiversResolve, [true, false]);
      expect(h.devices.media.map((media) => media.request.roomId), [
        '42',
        '42',
      ]);
      expect(h.devices.calls, [
        'set:tv',
        'play:tv',
        'danmaku:tv:true',
        'stop:tv',
        'set:dlna',
        'play:dlna',
      ]);
      expect(h.localPauses, 2);
    },
  );

  test(
    'successful handoff pauses local once and commands stay serialized',
    () async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      await h.controller.search();
      expect(h.controller.devices.length, 2);
      await h.controller.connect(castDevice('a'));
      await h.controller.connect(castDevice('a'));
      expect(h.localPauses, 1);
      expect(h.devices.calls, ['set:a', 'play:a']);
      h.devices.pendingCommand = Completer<void>();
      final pause = h.controller.control(CastCommand.pause);
      await h.controller.control(CastCommand.play);
      expect(h.devices.calls, ['set:a', 'play:a', 'pause:a']);
      h.devices.pendingCommand!.complete();
      await pause;
      expect(h.controller.transport, CastingTransport.paused);
      h.devices.pendingCommand = null;
      await h.controller.control(CastCommand.play);
      await h.controller.control(CastCommand.stop);
      expect(h.controller.selected, isNull);
      expect(h.localPauses, 1);
    },
  );
  test(
    'device switch stops previous renderer before setting the new URL',
    () async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('a'));
      h.devices.pendingCommand = Completer<void>();
      final switchDevice = h.controller.connect(castDevice('b'));
      await Future<void>.delayed(Duration.zero);
      expect(h.devices.calls, ['set:a', 'play:a', 'stop:a']);
      h.devices.pendingCommand!.complete();
      await switchDevice;
      expect(h.devices.calls, ['set:a', 'play:a', 'stop:a', 'set:b', 'play:b']);
      expect(h.media.calls, 2);
    },
  );
  test(
    'failed handoff is visible, does not pause local or replay commands',
    () async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      h.devices.failCommand = CastCommand.play;
      await h.controller.connect(castDevice('a'));
      expect(h.localPauses, 0);
      expect(h.controller.selected, isNull);
      expect(h.controller.message, '设备操作失败');
      expect(h.devices.calls, ['set:a', 'play:a']);
    },
  );
  for (final reason in ['source', 'account', 'dispose']) {
    test(
      '$reason invalidation cancels pending URL and prevents remote/local changes',
      () async {
        final h = CastingHarness();
        h.media.pending = Completer<Uri>();
        final connecting = h.controller.connect(castDevice('a'));
        if (reason == 'dispose') {
          h.controller.dispose();
        } else if (reason == 'account') {
          h.lifetime!.cancel();
        } else {
          h.current = false;
          h.source.value++;
        }
        expect(h.media.token!.isCancelled, isTrue);
        h.media.pending!.complete(Uri.parse('https://cdn.example/late.mp4'));
        await connecting;
        expect(h.devices.calls, isEmpty);
        expect(h.localPauses, 0);
        expect(h.devices.disposed, isTrue);
        if (reason != 'dispose') h.controller.dispose();
        expect(h.untracked, isTrue);
        h.source.dispose();
      },
    );
  }
  test(
    'late successful Play cannot pause a replacement local source',
    () async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      h.devices.pendingCommand = Completer<void>();
      final connecting = h.controller.connect(castDevice('a'));
      await Future<void>.delayed(Duration.zero);
      h.current = false;
      h.source.value++;
      h.devices.pendingCommand!.complete();
      await connecting;
      expect(h.localPauses, 0);
      expect(h.controller.selected, isNull);
    },
  );
  test(
    'search deduplicates and caps discovered devices while retaining controls',
    () async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      h.devices.found = [
        for (var i = 0; i < 100; i++) castDevice('$i'),
        castDevice('1'),
      ];
      await h.controller.search();
      expect(h.controller.devices.length, 64);
      await h.controller.connect(castDevice('1'));
      await h.controller.search();
      expect(h.controller.selected?.id, '1');
      expect(h.devices.searchToken!.isCancelled, isTrue);
    },
  );

  test('closing the picker cancels its pending initial handoff', () async {
    final h = CastingHarness();
    addTearDown(h.dispose);
    h.media.pending = Completer<Uri>();
    final connecting = h.controller.connect(castDevice('a'));
    h.controller.closePicker();
    expect(h.media.token?.isCancelled, isTrue);
    h.media.pending!.complete(_castUri);
    await connecting;
    expect(h.devices.calls, isEmpty);
    expect(h.localPauses, 0);
  });

  test(
    'failed Stop retains the renderer and allows local disconnect',
    () async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('a'));
      h.devices.failCommand = CastCommand.stop;
      await h.controller.connect(castDevice('b'));
      expect(h.controller.selected?.id, 'a');
      expect(h.controller.canDisconnectLocally, isTrue);
      expect(h.devices.calls, ['set:a', 'play:a', 'stop:a']);
      h.controller.disconnect();
      expect(h.controller.selected, isNull);
      expect(h.controller.message, contains('电视可能仍在播放'));
      expect(h.devices.calls, ['set:a', 'play:a', 'stop:a']);
      expect(h.localPauses, 1);
    },
  );

  test(
    'failed new Play after stopping the old device permits a fresh retry',
    () async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('a'));
      h.devices.failCommand = CastCommand.play;
      await h.controller.connect(castDevice('b'));
      expect(h.controller.isCasting, isFalse);
      expect(h.controller.message, '设备操作失败');
      expect(h.devices.calls, ['set:a', 'play:a', 'stop:a', 'set:b', 'play:b']);
      expect(h.localPauses, 1);
      h.devices.failCommand = null;
      await h.controller.connect(castDevice('b'));
      expect(h.controller.selected?.id, 'b');
      expect(h.devices.calls.skip(5), ['set:b', 'play:b']);
      expect(h.localPauses, 2);
    },
  );

  testWidgets('polling supplies real progress and gates user seek', (
    tester,
  ) async {
    final h = _PollingHarness(tester);
    try {
      h.media.quality = 80;
      h.media.qualities = _qualities;
      await h.controller.connect(castDevice('a', bilibili: true));
      h.controller.closePicker();
      expect(h.controller.isCasting, isTrue);
      expect(h.controller.position, isNull);
      expect(h.controller.canSeek, isFalse);
      h.devices.status = _playing(28, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.position, const Duration(seconds: 28));
      expect(h.controller.duration, _castDuration);
      expect(h.controller.canSeek, isTrue);
      expect(h.controller.canChangeQuality, isTrue);
      expect(h.controller.canEnableReceiverDanmaku, isTrue);
      await h.controller.seek(const Duration(seconds: 40));
      expect(h.devices.calls, ['set:a', 'play:a', 'seek:a:40000']);
      expect(h.controller.position, isNull);
      expect(h.controller.canChangeQuality, isFalse);
      expect(h.controller.canEnableReceiverDanmaku, isTrue);
      h.devices.status = _playing(41, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.position, const Duration(seconds: 41));
    } finally {
      h.dispose();
    }
  });

  testWidgets('initial handoff samples local position at device selection', (
    tester,
  ) async {
    final h = _PollingHarness(tester);
    try {
      h.localRequest = h.localRequest.copyWith(
        position: const Duration(seconds: 18),
      );
      await h.controller.connect(castDevice('a'));
      expect(h.devices.calls, ['set:a', 'play:a', 'seek:a:18000']);
      expect(h.localPauses, 1);
      expect(h.controller.position, isNull);
    } finally {
      h.dispose();
    }
  });

  testWidgets('direct quality reload preserves remote position and pause', (
    tester,
  ) async {
    final h = _PollingHarness(tester);
    try {
      h.media.quality = 80;
      h.media.qualities = _qualities;
      await h.controller.connect(castDevice('a'));
      h.devices.status = _remoteStatus(
        CastTransportState.paused,
        37,
        seek: true,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.transport, CastingTransport.paused);
      expect(h.controller.canChangeQuality, isTrue);
      await h.controller.changeQuality(999);
      expect(h.media.calls, 1);
      h.media.quality = 64;
      await h.controller.changeQuality(64);
      expect(h.controller.quality, 64);
      expect(h.controller.transport, CastingTransport.paused);
      expect(h.devices.calls, [
        'set:a',
        'play:a',
        'stop:a',
        'set:a',
        'play:a',
        'seek:a:37000',
        'pause:a',
      ]);
      expect(h.media.requests.last.position, const Duration(seconds: 37));
      expect(h.localPauses, 1);
    } finally {
      h.dispose();
    }
  });

  testWidgets(
    'receiver mode reflects its identity and uses native quality control',
    (tester) async {
      final h = _PollingHarness(tester);
      try {
        h.controller.setReceiverResolvesOnConnect(true);
        await h.controller.connect(castDevice('tv', bilibili: true));
        expect(h.controller.receiverOwnsContinuousPlayback, isTrue);
        expect(h.controller.receiverDanmakuEnabled, isTrue);
        final generation = h.controller.generation;
        h.devices.status = const CastRemoteStatus(
          aid: '9',
          cid: '10',
          episodeId: '11',
          seasonId: '12',
          transport: CastTransportState.playing,
          duration: Duration(seconds: 23),
          position: Duration(seconds: 12),
          quality: 80,
          qualities: _qualities,
          danmakuEnabled: true,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.request.cid, '10');
        expect(h.controller.request.aid, '9');
        expect(h.controller.request.episodeId, '11');
        expect(h.controller.request.seasonId, '12');
        expect(h.controller.request.bvid, isNull);
        expect(h.controller.generation, greaterThan(generation));
        expect(h.controller.title, '电视正在播放其他节目');
        expect(h.controller.position, const Duration(seconds: 12));
        await h.controller.changeQuality(64);
        expect(h.devices.calls.last, 'quality:tv:64');
        expect(h.media.calls, 1);
        expect(h.controller.quality, 80);
        await h.controller.setReceiverDanmaku(false);
        expect(h.devices.calls.last, 'danmaku:tv:false');
        expect(h.controller.receiverDanmakuEnabled, isFalse);
      } finally {
        h.dispose();
      }
    },
  );

  testWidgets('direct TV danmaku preserves app-owned playback across reloads', (
    tester,
  ) async {
    final completed = <CastMediaRequest>[];
    final h = _PollingHarness(
      tester,
      onCompleted: (request) async {
        completed.add(request);
      },
    );
    try {
      h.media.quality = 80;
      h.media.qualities = _qualities;
      await h.controller.connect(castDevice('tv', bilibili: true));
      h.devices.status = _playing(23, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      await h.controller.enableReceiverDanmaku();
      expect(h.controller.receiverOwnsContinuousPlayback, isFalse);
      expect(h.controller.receiverResolvesOnConnect, isFalse);
      expect(h.controller.receiverDanmakuPrepared, isTrue);
      expect(h.controller.receiverDanmakuEnabled, isTrue);
      expect(h.devices.media.last.receiverDanmaku, isTrue);
      expect(h.media.requests.last.position, const Duration(seconds: 23));
      expect(h.devices.calls.last, 'danmaku:tv:true');

      await h.controller.setReceiverDanmaku(false);
      expect(h.media.calls, 2);
      expect(h.devices.calls.last, 'danmaku:tv:false');
      h.devices.status = _playing(24, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      h.media.quality = 64;
      await h.controller.changeQuality(64);
      expect(h.devices.media.last.receiverDanmaku, isTrue);
      expect(h.devices.media.last.request.danmakuEnabled, isFalse);
      expect(h.media.requests.last.position, const Duration(seconds: 24));
      expect(h.devices.calls.last, 'danmaku:tv:false');

      expect(await h.controller.replaceMedia(_nextRequest, '下一集'), isTrue);
      expect(h.devices.media.last.receiverDanmaku, isTrue);
      expect(h.devices.media.last.request.danmakuEnabled, isFalse);
      expect(h.devices.media.last.request.quality, 64);
      expect(h.media.receiversResolve, everyElement(isFalse));
      expect(h.localPauses, 1);
      h.devices.status = _playing(49);
      await tester.pump(const Duration(seconds: 1));
      h.devices.status = _remoteStatus(CastTransportState.stopped, 50);
      await tester.pump(const Duration(seconds: 1));
      expect(completed.single.cid, _nextRequest.cid);
    } finally {
      h.dispose();
    }
  });

  testWidgets(
    'status has a single flight and old results cannot update new media',
    (tester) async {
      final h = _PollingHarness(tester);
      try {
        await h.controller.connect(castDevice('a'));
        final pending = h.devices.pendingStatus = Completer<CastRemoteStatus>();
        await tester.pump(const Duration(seconds: 1));
        final read = h.devices.statusToken;
        expect(read?.isCancelled, isFalse);
        expect(h.devices.statusReads, 1);
        expect(await h.controller.replaceMedia(_nextRequest, '下一集'), isTrue);
        expect(read?.isCancelled, isTrue);
        await tester.pump(const Duration(seconds: 3));
        expect(h.devices.statusReads, 1);
        pending.complete(_playing(49, canSeek: true));
        await tester.pump();
        expect(h.controller.position, isNull);
        expect(h.controller.canSeek, isFalse);
        expect(h.controller.request.cid, _nextRequest.cid);
        h.devices.pendingStatus = null;
        h.devices.status = _playing(2);
        await tester.pump(const Duration(seconds: 1));
        expect(h.devices.statusReads, 2);
        expect(h.controller.position, const Duration(seconds: 2));
        expect(h.localPauses, 1);
      } finally {
        h.dispose();
      }
    },
  );

  testWidgets('failed polling backs off and leaves controls available', (
    tester,
  ) async {
    final h = _PollingHarness(tester);
    try {
      await h.controller.connect(castDevice('a'));
      h.devices.failStatus = true;
      for (final delay in [1, 2, 4]) {
        await tester.pump(Duration(seconds: delay));
      }
      expect(h.devices.statusReads, 3);
      expect(h.controller.canDisconnectLocally, isTrue);
      expect(h.controller.message, contains('无法读取电视播放状态'));
      await tester.pump(const Duration(seconds: 14));
      expect(h.devices.statusReads, 3);
      h.devices.failStatus = false;
      await tester.pump(const Duration(seconds: 1));
      expect(h.devices.statusReads, 4);
      expect(h.controller.canDisconnectLocally, isFalse);
      expect(h.controller.message, isNull);
    } finally {
      h.dispose();
    }
  });

  testWidgets('natural completion survives a terminal position and URI reset', (
    tester,
  ) async {
    final completed = <CastMediaRequest>[];
    final h = _PollingHarness(
      tester,
      onCompleted: (request) async {
        completed.add(request);
      },
    );
    try {
      await h.controller.connect(castDevice('a'));
      for (final position in [48, 49]) {
        h.devices.status = _playing(position);
        await tester.pump(const Duration(seconds: 1));
      }
      h.devices.status = const CastRemoteStatus(
        transport: CastTransportState.stopped,
        position: Duration.zero,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(completed, [h.controller.request]);
      expect(h.controller.transport, CastingTransport.ended);
      await tester.pump(const Duration(seconds: 1));
      expect(completed, hasLength(1));
    } finally {
      h.dispose();
    }
  });

  for (final caseName in [
    'early Stop',
    'paused before Stop',
    'unrelated URI',
    'manual Stop',
    'seek into the tail',
    'remote seek into the tail',
    'distant terminal jump',
    'no matching URI',
    'no media at end',
    'receiver owns next',
  ]) {
    testWidgets('$caseName does not trigger application continuous playback', (
      tester,
    ) async {
      final completed = <CastMediaRequest>[];
      final h = _PollingHarness(
        tester,
        onCompleted: (request) async {
          completed.add(request);
        },
      );
      try {
        final identity = caseName == 'receiver owns next';
        h.controller.setReceiverResolvesOnConnect(identity);
        await h.controller.connect(castDevice('a', bilibili: identity));
        final positions = switch (caseName) {
          'remote seek into the tail' || 'distant terminal jump' => [14, 15],
          'no matching URI' || 'no media at end' => [48, 49],
          _ => [47, 48],
        };
        for (final position in positions) {
          h.devices.status = caseName == 'no matching URI'
              ? CastRemoteStatus(
                  transport: CastTransportState.playing,
                  position: Duration(seconds: position),
                  duration: _castDuration,
                )
              : _playing(position, canSeek: true);
          await tester.pump(const Duration(seconds: 1));
        }
        switch (caseName) {
          case 'paused before Stop':
            h.devices.status = _remoteStatus(CastTransportState.paused, 49);
            await tester.pump(const Duration(seconds: 1));
          case 'manual Stop':
            await h.controller.control(CastCommand.stop);
          case 'seek into the tail':
            await h.controller.seek(_castDuration);
            h.devices.status = _playing(50);
            await tester.pump(const Duration(seconds: 1));
          case 'remote seek into the tail':
            h.devices.status = _playing(50);
            await tester.pump(const Duration(seconds: 1));
          case 'receiver owns next' ||
              'unrelated URI' ||
              'distant terminal jump':
            // An exact terminal sample must still respect receiver ownership
            // and the currently loaded URI.
            h.devices.status = _remoteStatus(
              CastTransportState.stopped,
              50,
              uri: caseName == 'unrelated URI'
                  ? Uri.https('cdn.example', 'other.mp4')
                  : _castUri,
            );
          case 'no matching URI' || 'no media at end':
            h.devices.status = CastRemoteStatus(
              transport: caseName == 'no media at end'
                  ? CastTransportState.noMedia
                  : CastTransportState.stopped,
              position: Duration.zero,
            );
          default:
            break;
        }
        if (!const {
          'receiver owns next',
          'unrelated URI',
          'distant terminal jump',
          'no matching URI',
          'no media at end',
        }.contains(caseName)) {
          h.devices.status = _remoteStatus(CastTransportState.stopped, 0);
        }
        await tester.pump(const Duration(seconds: 1));
        expect(completed, isEmpty);
      } finally {
        h.dispose();
      }
    });
  }

  testWidgets('delayed automatic replacement cannot restart after Stop', (
    tester,
  ) async {
    final nextResolved = Completer<void>();
    late final _PollingHarness h;
    h = _PollingHarness(
      tester,
      onCompleted: (_) async {
        final generation = h.controller.generation;
        await nextResolved.future;
        expect(
          await h.controller.replaceMedia(
            _nextRequest,
            '下一集',
            expectedGeneration: generation,
          ),
          isFalse,
        );
      },
    );
    try {
      await h.controller.connect(castDevice('a'));
      h.devices.status = _playing(49);
      await tester.pump(const Duration(seconds: 1));
      h.devices.status = _remoteStatus(CastTransportState.stopped, 50);
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.transport, CastingTransport.ended);
      await h.controller.control(CastCommand.stop);
      nextResolved.complete();
      await tester.pump();
      expect(h.media.calls, 1);
      expect(h.devices.calls, ['set:a', 'play:a', 'stop:a']);
    } finally {
      h.dispose();
    }
  });
}

final _castUri = Uri.parse('https://cdn.example/video.mp4?sign=fixture');
const _castDuration = Duration(seconds: 50);
const _qualities = [
  CastQuality(quality: 80, label: '1080P'),
  CastQuality(quality: 64, label: '720P'),
];
const _nextRequest = CastMediaRequest(aid: '1', cid: '3', quality: 80);

CastRemoteStatus _playing(int seconds, {bool canSeek = false}) =>
    _remoteStatus(CastTransportState.playing, seconds, seek: canSeek);

CastRemoteStatus _remoteStatus(
  CastTransportState transport,
  int seconds, {
  bool seek = false,
  Uri? uri,
}) => CastRemoteStatus(
  transport: transport,
  position: Duration(seconds: seconds),
  duration: _castDuration,
  currentUri: uri ?? _castUri,
  canSeek: seek,
);

class _PollingHarness {
  _PollingHarness(
    WidgetTester tester, {
    Future<void> Function(CastMediaRequest)? onCompleted,
  }) {
    final start = tester.binding.clock.now();
    controller = CastingController(
      request: localRequest,
      title: '投屏测试',
      initialRequest: () => localRequest,
      mediaRepository: media,
      deviceRepository: devices,
      pauseLocal: () async {
        localPauses++;
      },
      isCurrent: () => true,
      source: source,
      trackLifetime: (_) => () {},
      onCompleted: onCompleted,
      monotonicNow: () => tester.binding.clock.now().difference(start),
    );
  }

  CastMediaRequest localRequest = const CastMediaRequest(
    aid: '1',
    bvid: 'BVfixture',
    cid: '2',
    quality: 80,
  );
  final media = FakeCastMedia();
  final devices = FakeCastDevices();
  final source = ValueNotifier(0);
  int localPauses = 0;
  late final CastingController controller;

  void dispose() {
    controller.dispose();
    source.dispose();
  }
}
