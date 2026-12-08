import 'dart:async';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/playback/application/casting_controller.dart';
import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/casting_fakes.dart';

void main() {
  test(
    'the first Nirvana handoff enables in-place television danmaku',
    () async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      final tv = castDevice('tv', bilibili: true);
      await h.controller.connect(tv);
      expect(h.media.receiversWithDanmaku, [true]);
      expect(h.devices.media.single.uri, _castUri);
      expect(h.controller.canSetReceiverDanmaku, isTrue);
      expect(h.controller.receiverDanmakuEnabled, isTrue);
      await h.controller.setReceiverDanmaku(false);
      expect(h.controller.receiverDanmakuEnabled, isFalse);
      await h.controller.setReceiverDanmaku(true);
      expect(h.controller.receiverDanmakuEnabled, isTrue);
      await h.controller.connect(tv);
      expect(h.devices.calls, [
        'set:tv',
        'play:tv',
        'danmaku:tv:true',
        'danmaku:tv:false',
        'danmaku:tv:true',
      ]);
      expect(h.media.calls, 1);
    },
  );

  test(
    'cloud TV takes the initial seek from metadata without a second write',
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
      await h.controller.connect(castDevice('tv', bilibili: true));
      expect(h.controller.position, isNull);
      expect(h.controller.confirmedPosition, isNull);
      expect(
        h.devices.media.single.request.position,
        const Duration(seconds: 15),
      );
      expect(h.devices.calls, ['set:tv', 'play:tv', 'danmaku:tv:true']);
    },
  );

  for (final honorsMetadata in [true, false]) {
    testWidgets(
      'cloud start follows the TV clock and restores once if needed ($honorsMetadata)',
      (tester) async {
        final h = _PollingHarness(tester);
        addTearDown(h.dispose);
        h.localRequest = h.localRequest.copyWith(
          position: const Duration(seconds: 32),
        );
        await h.controller.connect(castDevice('tv', bilibili: true));
        expect(h.controller.position, isNull);
        h.devices.status = _playing(0, canSeek: true);
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.position, Duration.zero);
        final start = honorsMetadata ? 32 : 1;
        h.devices.status = _playing(start, canSeek: true);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(h.controller.isSeeking, isFalse);
        expect(h.controller.position, Duration(seconds: start));
        h.devices.status = _playing(honorsMetadata ? 33 : 2, canSeek: true);
        await tester.pump(const Duration(seconds: 1));
        expect(
          h.controller.position,
          Duration(seconds: honorsMetadata ? 33 : 2),
        );
        h.devices.status = _playing(33, canSeek: true);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.position, const Duration(seconds: 33));
        expect(
          h.devices.calls.where((c) => c.startsWith('seek:')),
          honorsMetadata ? isEmpty : ['seek:tv:32000'],
        );
      },
    );
  }

  testWidgets(
    'a manual seek supersedes startup and foreign players never receive it',
    (tester) async {
      final h = _PollingHarness(tester);
      addTearDown(h.dispose);
      h.localRequest = h.localRequest.copyWith(
        position: const Duration(seconds: 32),
      );
      await h.controller.connect(castDevice('tv', bilibili: true));
      h.devices.status = _remoteStatus(
        CastTransportState.playing,
        1,
        seek: true,
        uri: Uri.parse('https://cdn.example/previous'),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.position, isNull);
      h.devices.status = _playing(0, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      await h.controller.seek(const Duration(seconds: 20));
      h.devices.status = _playing(20, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      expect(h.devices.calls.where((c) => c.startsWith('seek:')), [
        'seek:tv:20000',
      ]);
      expect(h.controller.position, const Duration(seconds: 20));
    },
  );

  testWidgets(
    'a receiver starting from zero restores an initial position in the final seconds',
    (tester) async {
      final h = _PollingHarness(tester);
      addTearDown(h.dispose);
      h.localRequest = h.localRequest.copyWith(
        position: const Duration(seconds: 49),
      );
      await h.controller.connect(castDevice('tv', bilibili: true));
      h.devices.status = _playing(1, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      expect(h.devices.calls.last, 'seek:tv:49000');
      h.devices.status = _playing(49, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.confirmedPosition, const Duration(seconds: 49));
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
    'live danmaku metadata follows receiver capability and both use URLs',
    () async {
      final h = CastingHarness(
        request: const CastMediaRequest.live(roomId: '42', quality: 400),
      );
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('tv', bilibili: true));
      await h.controller.connect(castDevice('dlna'));
      expect(h.media.receiversWithDanmaku, [true, false]);
      expect(h.devices.media.map((media) => media.uri), [_castUri, _castUri]);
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

  testWidgets('an empty receiver during startup still offers pause', (
    tester,
  ) async {
    final h = _PollingHarness(tester);
    try {
      await h.controller.connect(castDevice('a'));
      h.devices.status = const CastRemoteStatus(
        transport: CastTransportState.noMedia,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.showsPauseControl, isTrue);
      await h.controller.control(CastCommand.pause);
      expect(h.devices.calls.last, 'pause:a');
      h.devices.status = const CastRemoteStatus(
        transport: CastTransportState.paused,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.transport, CastingTransport.paused);
      h.devices.status = const CastRemoteStatus(
        transport: CastTransportState.stopped,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.transport, CastingTransport.stopped);
    } finally {
      h.dispose();
    }
  });

  for (final bilibili in [false, true]) {
    testWidgets(
      'seek is immediate and ignores old status (Nirvana=$bilibili)',
      (tester) async {
        final h = _PollingHarness(tester);
        try {
          h.media.quality = 80;
          h.media.qualities = _qualities;
          await h.controller.connect(castDevice('a', bilibili: bilibili));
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
          expect(h.controller.canSetReceiverDanmaku, bilibili);
          final seeking = h.controller.seek(const Duration(seconds: 40));
          expect(h.controller.position, const Duration(seconds: 40));
          expect(h.controller.confirmedPosition, const Duration(seconds: 28));
          await seeking;
          expect(h.devices.calls.last, 'seek:a:40000');
          expect(h.controller.canChangeQuality, isFalse);
          for (final status in [
            _playing(28, canSeek: true),
            const CastRemoteStatus(transport: CastTransportState.transitioning),
            const CastRemoteStatus(transport: CastTransportState.unknown),
            _playing(30, canSeek: true),
          ]) {
            h.devices.status = status;
            await tester.pump(const Duration(seconds: 1));
            expect(h.controller.isSeeking, isTrue);
            expect(h.controller.position, const Duration(seconds: 40));
            expect(h.controller.confirmedPosition, const Duration(seconds: 28));
          }
          h.devices.status = _playing(41, canSeek: true);
          await tester.pump(const Duration(seconds: 1));
          expect(h.controller.position, const Duration(seconds: 41));
          expect(h.controller.confirmedPosition, const Duration(seconds: 41));
          expect(h.controller.isSeeking, isFalse);
        } finally {
          h.dispose();
        }
      },
    );

    testWidgets(
      'only Nirvana allows requested faster seek samples ($bilibili)',
      (tester) async {
        final completed = <CastMediaRequest>[];
        final h = _PollingHarness(
          tester,
          onCompleted: (request) async {
            completed.add(request);
          },
        );
        try {
          h.localRequest = const CastMediaRequest(
            aid: '1',
            cid: '2',
            quality: 80,
            speed: 3,
          );
          await h.controller.connect(castDevice('tv', bilibili: bilibili));
          h.devices.status = _playing(12, canSeek: true);
          await tester.pump(const Duration(seconds: 1));
          await h.controller.seek(const Duration(seconds: 40));
          h.devices.status = _playing(43);
          await tester.pump(const Duration(seconds: 1));
          expect(h.controller.isSeeking, !bilibili);
          expect(
            h.controller.confirmedPosition,
            Duration(seconds: bilibili ? 43 : 12),
          );
          if (!bilibili) return;

          for (final position in [46, 49]) {
            h.devices.status = _playing(position);
            await tester.pump(const Duration(seconds: 1));
            expect(completed, isEmpty);
          }
          h.devices.status = const CastRemoteStatus(
            transport: CastTransportState.completed,
            matchesMedia: true,
          );
          await tester.pump(const Duration(seconds: 1));
          expect(completed, [h.controller.request]);
        } finally {
          h.dispose();
        }
      },
    );
  }

  testWidgets(
    'a verified Nirvana seek can settle at a slightly earlier keyframe',
    (tester) async {
      final h = _PollingHarness(tester);
      try {
        await h.controller.connect(castDevice('tv', bilibili: true));
        h.devices.status = _remoteStatus(
          CastTransportState.paused,
          20,
          seek: true,
        );
        await tester.pump(const Duration(seconds: 1));
        await h.controller.seek(const Duration(seconds: 40));

        const landed = Duration(milliseconds: 39400);
        h.devices.status = const CastRemoteStatus(
          transport: CastTransportState.paused,
          position: landed,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.isSeeking, isTrue);
        expect(h.controller.position, const Duration(seconds: 40));

        h.devices.status = const CastRemoteStatus(
          transport: CastTransportState.paused,
          position: landed,
          matchesMedia: true,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.isSeeking, isFalse);
        expect(h.controller.confirmedPosition, landed);
        expect(h.devices.calls.where((call) => call.startsWith('seek:')), [
          'seek:tv:40000',
        ]);
      } finally {
        h.dispose();
      }
    },
  );

  testWidgets(
    'ordinary advancement near the Nirvana target does not confirm early',
    (tester) async {
      final h = _PollingHarness(tester);
      try {
        await h.controller.connect(castDevice('tv', bilibili: true));
        h.devices.status = _playing(37, canSeek: true);
        await tester.pump(const Duration(seconds: 1));
        await h.controller.seek(const Duration(seconds: 40));
        h.devices.status = _playing(39);
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.isSeeking, isTrue);
        expect(h.controller.confirmedPosition, const Duration(seconds: 37));
        h.devices.status = _playing(41);
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.isSeeking, isFalse);
        expect(h.controller.confirmedPosition, const Duration(seconds: 41));
      } finally {
        h.dispose();
      }
    },
  );

  testWidgets('a failed or unconfirmed seek rolls back to reported progress', (
    tester,
  ) async {
    final h = _PollingHarness(tester);
    try {
      await h.controller.connect(castDevice('a'));
      h.devices.status = _playing(12, canSeek: true);
      await tester.pump(const Duration(seconds: 1));

      h.devices.failSeek = true;
      final failingSeek = h.controller.seek(const Duration(seconds: 28));
      expect(h.controller.position, const Duration(seconds: 28));
      await failingSeek;
      expect(h.controller.position, const Duration(seconds: 12));
      expect(h.controller.isSeeking, isFalse);
      expect(h.controller.message, '不支持跳转');

      h.devices.failSeek = false;
      await h.controller.seek(const Duration(seconds: 37));
      expect(h.controller.position, const Duration(seconds: 37));
      await tester.pump(const Duration(seconds: 8));
      expect(h.controller.position, const Duration(seconds: 12));
      expect(h.controller.isSeeking, isFalse);
      expect(h.controller.message, contains('电视未确认播放位置'));
      expect(h.devices.calls.where((call) => call.startsWith('seek:')), [
        'seek:a:28000',
        'seek:a:37000',
      ]);
    } finally {
      h.dispose();
    }
  });

  testWidgets(
    'pause and resume keep the requested control during stale reads',
    (tester) async {
      final h = _PollingHarness(tester);
      try {
        await h.controller.connect(castDevice('tv', bilibili: true));
        h.devices.status = const CastRemoteStatus(
          transport: CastTransportState.transitioning,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.showsPauseControl, isTrue);
        final pause = h.controller.control(CastCommand.pause);
        expect(h.controller.showsPauseControl, isFalse);
        await pause;
        h.devices.status = _playing(9);
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.transport, CastingTransport.paused);
        expect(h.controller.isAwaitingTransport, isTrue);
        h.devices.status = _remoteStatus(CastTransportState.paused, 10);
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.isAwaitingTransport, isFalse);

        final resume = h.controller.control(CastCommand.play);
        expect(h.controller.showsPauseControl, isTrue);
        await resume;
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.transport, CastingTransport.playing);
        expect(h.controller.isAwaitingTransport, isTrue);
        h.devices.status = _playing(11);
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.isAwaitingTransport, isFalse);

        h.devices.failCommand = CastCommand.pause;
        final failedPause = h.controller.control(CastCommand.pause);
        expect(h.controller.showsPauseControl, isFalse);
        await failedPause;
        expect(h.controller.showsPauseControl, isTrue);
        expect(h.controller.isAwaitingTransport, isFalse);

        h.devices.failCommand = null;
        await h.controller.control(CastCommand.pause);
        expect(h.controller.showsPauseControl, isFalse);
        await tester.pump(const Duration(seconds: 8));
        expect(h.controller.showsPauseControl, isTrue);
        expect(h.controller.isAwaitingTransport, isFalse);
        expect(h.controller.message, contains('电视未确认暂停'));
      } finally {
        h.dispose();
      }
    },
  );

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
      expect(h.controller.confirmedPosition, isNull);
    } finally {
      h.dispose();
    }
  });

  testWidgets(
    'menu probes retry transient failures and cache only this handoff',
    (tester) async {
      final h = _PollingHarness(tester);
      addTearDown(h.dispose);
      h.media.quality = 80;
      h.media.qualities = _qualities;
      await h.controller.connect(castDevice('tv', bilibili: true));
      final failure = h.media.pending = Completer<Uri>();
      final first = h.controller.availableQualities();
      failure.completeError(
        const AppFailure(AppFailureKind.timeout, 'timeout'),
      );
      expect((await first).map((q) => q.quality), [80]);
      expect(h.controller.message, contains('重试'));
      h.media.pending = null;
      h.media.quality = 64;
      expect((await h.controller.availableQualities()).map((q) => q.quality), [
        80,
        64,
      ]);
      expect(h.controller.message, isNull);
      await h.controller.availableQualities();
      expect(h.media.calls, 3);
      expect(h.devices.calls.where((c) => c == 'set:tv'), hasLength(1));
      await h.controller.replaceMedia(_nextRequest, '下一集');
      final pending = h.media.pending = Completer<Uri>();
      final stale = h.controller.availableQualities();
      final probe = h.media.token;
      await h.controller.control(CastCommand.stop);
      expect(probe?.isCancelled, isTrue);
      pending.complete(_castUri);
      expect(await stale, isEmpty);
    },
  );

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
    'one stale TV clock after a confirmed seek cannot move the thumb back',
    (tester) async {
      final h = _PollingHarness(tester);
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('tv', bilibili: true));
      Future<void> sample(int seconds) async {
        h.devices.status = _playing(seconds, canSeek: true);
        await tester.pump(const Duration(seconds: 1));
      }

      await sample(5);
      await h.controller.seek(const Duration(seconds: 40));
      await sample(40);
      await sample(6);
      expect(h.controller.position, const Duration(seconds: 40));
      await sample(42);
      expect(h.controller.position, const Duration(seconds: 42));
      await sample(10);
      await sample(11);
      expect(h.controller.position, const Duration(seconds: 11));
    },
  );

  testWidgets('the last scrub wins while the previous seek is on the wire', (
    tester,
  ) async {
    final h = _PollingHarness(tester);
    addTearDown(h.dispose);
    await h.controller.connect(castDevice('tv', bilibili: true));
    h.devices.status = _playing(5, canSeek: true);
    await tester.pump(const Duration(seconds: 1));
    final ack = h.devices.pendingSeek = Completer<void>();
    final first = h.controller.seek(const Duration(seconds: 40));
    expect(h.controller.canScrub, isTrue);
    await h.controller.seek(const Duration(seconds: 20));
    await h.controller.seek(const Duration(seconds: 30));
    expect(h.controller.position, const Duration(seconds: 30));
    expect(h.devices.calls.last, 'seek:tv:40000');
    ack.complete();
    await first;
    expect(h.devices.calls.where((call) => call.startsWith('seek:')), [
      'seek:tv:40000',
      'seek:tv:30000',
    ]);
    h.devices.status = _playing(40, canSeek: true);
    await tester.pump(const Duration(seconds: 1));
    expect(h.controller.position, const Duration(seconds: 30));
  });

  testWidgets(
    'a playing TV may have moved before the seek acknowledgement arrives',
    (tester) async {
      final h = _PollingHarness(tester);
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('tv', bilibili: true));
      h.devices.status = _playing(2, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      final ack = h.devices.pendingSeek = Completer<void>();
      final write = h.controller.seek(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 3));
      ack.complete();
      await write;
      h.devices.status = _playing(24, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.isSeeking, isFalse);
      expect(h.controller.position, const Duration(seconds: 24));
      expect(h.devices.calls.where((call) => call.startsWith('seek:')), [
        'seek:tv:20000',
      ]);
    },
  );

  testWidgets(
    'a short rewind can cross the previous thumb before the next poll',
    (tester) async {
      final h = _PollingHarness(tester);
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('tv', bilibili: true));
      h.devices.status = _playing(20, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      await h.controller.seek(const Duration(seconds: 19));
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.isSeeking, isTrue);
      h.devices.status = _playing(21, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.isSeeking, isFalse);
      expect(h.controller.position, const Duration(seconds: 21));
    },
  );

  testWidgets(
    'taps during episode startup wait for the selected player and keep the last target',
    (tester) async {
      final h = _PollingHarness(tester);
      addTearDown(h.dispose);
      h.media.duration = _castDuration;
      await h.controller.connect(castDevice('tv', bilibili: true));
      h.devices.status = _playing(10, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      await h.controller.replaceMedia(_nextRequest, '第二集');
      expect(h.controller.canScrub, isTrue);
      expect(h.controller.canSeek, isFalse);
      await h.controller.seek(const Duration(seconds: 20));
      await h.controller.seek(const Duration(seconds: 30));
      h.devices.status = const CastRemoteStatus(
        transport: CastTransportState.playing,
        position: Duration(seconds: 12),
        duration: _castDuration,
        canSeek: true,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.position, const Duration(seconds: 30));
      expect(h.controller.canSeek, isFalse);
      expect(h.devices.calls.where((c) => c.startsWith('seek:')), isEmpty);
      h.devices.status = _playing(1, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      h.devices.status = _playing(31, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.confirmedPosition, const Duration(seconds: 31));
      expect(h.controller.isSeeking, isFalse);
      expect(h.devices.calls.where((c) => c.startsWith('seek:')), [
        'seek:tv:30000',
      ]);
    },
  );

  testWidgets('a manual scrub six seconds before EOF plays out the tail', (
    tester,
  ) async {
    final advances = <CastingTransport?>[];
    late final _PollingHarness h;
    h = _PollingHarness(
      tester,
      onAdvanceRequested: (_, _) async {
        advances.add(h.controller.transport);
      },
    );
    addTearDown(h.dispose);
    await h.controller.connect(castDevice('tv', bilibili: true));
    Future<void> sample(int seconds) async {
      h.devices.status = _playing(seconds, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
    }

    await sample(10);
    await h.controller.seek(const Duration(milliseconds: 44900));
    expect(h.devices.calls.last, 'seek:tv:44000');
    await sample(44);
    await sample(45);
    const ended = CastRemoteStatus(
      transport: CastTransportState.completed,
      matchesMedia: true,
    );
    h.devices.status = ended;
    await tester.pump(const Duration(seconds: 1));
    expect(h.controller.transport, CastingTransport.playing);
    expect(h.controller.canSeek, isTrue);
    for (final position in [47, 48, 49]) {
      await sample(position);
      expect(advances, isEmpty);
    }
    h.devices.status = ended;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(advances, [CastingTransport.ended]);
  });

  testWidgets('a last-second tap waits for the TV to play the ending', (
    tester,
  ) async {
    final completed = <CastMediaRequest>[];
    final h = _PollingHarness(
      tester,
      onCompleted: (request) async => completed.add(request),
    );
    addTearDown(h.dispose);
    await h.controller.connect(castDevice('tv', bilibili: true));
    h.devices.status = _playing(10, canSeek: true);
    await tester.pump(const Duration(seconds: 1));
    final ack = h.devices.pendingSeek = Completer<void>();
    final seek = h.controller.seek(const Duration(seconds: 49));
    await tester.pump(const Duration(seconds: 5));
    ack.complete();
    await seek;
    expect(h.devices.calls.last, 'seek:tv:45000');
    h.devices.status = _remoteStatus(CastTransportState.completed, 50);
    await tester.pump(const Duration(seconds: 1));
    expect(h.controller.isSeeking, isTrue);
    expect(h.controller.transport, CastingTransport.playing);
    expect(completed, isEmpty);
    for (var second = 45; second < 50; second++) {
      h.devices.status = _playing(second, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.confirmedPosition, Duration(seconds: second));
      expect(completed, isEmpty);
    }
    h.devices.status = _remoteStatus(CastTransportState.completed, 50);
    await tester.pump(const Duration(seconds: 1));
    expect(h.controller.isSeeking, isFalse);
    expect(h.controller.confirmedPosition, _castDuration);
    expect(h.controller.transport, CastingTransport.ended);
    expect(completed, [h.controller.request]);
  });

  testWidgets('a short clip plays through a forward tap and can be replayed', (
    tester,
  ) async {
    final h = _PollingHarness(tester);
    addTearDown(h.dispose);
    await h.controller.connect(castDevice('tv', bilibili: true));
    h.devices.status = const CastRemoteStatus(
      transport: CastTransportState.playing,
      matchesMedia: true,
      position: Duration(seconds: 1),
      duration: Duration(milliseconds: 2400),
      canSeek: true,
    );
    await tester.pump(const Duration(seconds: 1));
    await h.controller.seek(const Duration(seconds: 2));
    expect(h.controller.position, const Duration(seconds: 1));
    expect(h.controller.isSeeking, isFalse);
    expect(h.devices.calls.where((call) => call.startsWith('seek:')), isEmpty);
    await h.controller.seek(Duration.zero);
    expect(h.devices.calls.last, 'seek:tv:0');
  });

  testWidgets('cloud TV completion has one application owner across reloads', (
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
      expect(h.controller.receiverDanmakuEnabled, isTrue);
      expect(h.devices.media.last.receiverDanmaku, isTrue);
      expect(h.devices.calls.last, 'danmaku:tv:true');

      await h.controller.setReceiverDanmaku(false);
      expect(h.media.calls, 1);
      expect(h.devices.calls.last, 'danmaku:tv:false');
      h.devices.status = _playing(24, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      h.media.quality = 64;
      await h.controller.changeQuality(64);
      expect(h.devices.media.last.receiverDanmaku, isTrue);
      expect(h.devices.media.last.request.danmakuEnabled, isFalse);
      expect(h.media.requests.last.position, const Duration(seconds: 24));
      expect(
        h.devices.calls.where((call) => call.startsWith('seek:')),
        isEmpty,
      );
      expect(h.devices.calls.last, 'danmaku:tv:false');

      expect(await h.controller.replaceMedia(_nextRequest, '下一集'), isTrue);
      expect(h.devices.media.last.receiverDanmaku, isTrue);
      expect(h.devices.media.last.request.danmakuEnabled, isFalse);
      expect(h.devices.media.last.request.quality, 64);
      expect(h.localPauses, 1);
      h.devices.status = const CastRemoteStatus(
        transport: CastTransportState.playing,
        matchesMedia: true,
        position: Duration(seconds: 47),
        duration: _castDuration,
      );
      await tester.pump(const Duration(seconds: 1));
      h.devices.status = const CastRemoteStatus(
        transport: CastTransportState.completed,
        matchesMedia: true,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(completed.single.cid, _nextRequest.cid);
      expect(h.controller.transport, CastingTransport.ended);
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

  testWidgets(
    'a successful seek resumes normal polling before its confirmation expires',
    (tester) async {
      final h = _PollingHarness(tester);
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('tv', bilibili: true));
      h.devices.status = _playing(4, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      h.devices.failStatus = true;
      for (final seconds in [1, 2, 4]) {
        await tester.pump(Duration(seconds: seconds));
      }
      expect(h.controller.canDisconnectLocally, isTrue);
      h.devices.failStatus = false;
      await h.controller.seek(const Duration(seconds: 30));
      h.devices.status = _playing(30, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.isSeeking, isFalse);
      expect(h.controller.confirmedPosition, const Duration(seconds: 30));
      expect(h.controller.message, isNull);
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

  testWidgets('cloud TV empty backend slot completes verified playback', (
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
      await h.controller.connect(castDevice('tv', bilibili: true));
      for (final position in [48, 49]) {
        h.devices.status = _playing(position);
        await tester.pump(const Duration(seconds: 1));
      }
      h.devices.status = const CastRemoteStatus(
        transport: CastTransportState.noMedia,
        avTransportSlotCleared: true,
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

  for (final staleState in [
    CastTransportState.playing,
    CastTransportState.stopped,
  ]) {
    testWidgets('cloud TV cleared slot wins over stale ${staleState.name}', (
      tester,
    ) async {
      final completed = <CastMediaRequest>[];
      final resolveNext = Completer<void>();
      final h = _PollingHarness(
        tester,
        onCompleted: (request) async {
          completed.add(request);
          await resolveNext.future;
        },
      );
      try {
        h.localRequest = const CastMediaRequest(
          aid: '1',
          cid: '2',
          quality: 80,
          speed: 2,
        );
        await h.controller.connect(castDevice('tv', bilibili: true));
        for (final elapsed in [46, 48]) {
          h.devices.status = _playing(elapsed);
          await tester.pump(const Duration(seconds: 1));
        }
        h.devices.status = const CastRemoteStatus(
          transport: CastTransportState.stopped,
          matchesMedia: true,
          explicitlyStopped: true,
          position: Duration(seconds: 48),
          duration: _castDuration,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(completed, isEmpty);
        h.devices.status = CastRemoteStatus(
          transport: staleState,
          matchesMedia: true,
          explicitlyStopped: staleState == CastTransportState.stopped,
          avTransportSlotCleared: true,
          position: const Duration(seconds: 48),
          duration: _castDuration,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(completed, [h.controller.request]);
        expect(h.controller.transport, CastingTransport.ended);
        final generation = h.controller.generation;
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.transport, CastingTransport.ended);
        h.devices.status = const CastRemoteStatus(
          transport: CastTransportState.transitioning,
          matchesMedia: true,
          avTransportSlotCleared: true,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.transport, CastingTransport.ended);
        expect(h.controller.generation, generation);
        expect(completed, hasLength(1));
      } finally {
        resolveNext.complete();
        h.dispose();
      }
    });
  }

  for (final gap in [
    'brief gap',
    'stale gap',
    'partial slot transition',
    'repeated progress',
    'repeated progress beyond deadline',
    'read error',
    'foreign identity',
    'missing remote duration',
    'missing slot evidence',
    'early TV Stop',
    'manual pause',
    'manual Stop',
    'disconnect',
    'pending seek',
  ]) {
    testWidgets(
      'cloud TV cleared slot uses only trustworthy tail evidence ($gap)',
      (tester) async {
        final completed = <CastMediaRequest>[];
        final h = _PollingHarness(
          tester,
          onCompleted: (request) async {
            completed.add(request);
          },
        );
        try {
          h.media.duration = _castDuration;
          await h.controller.connect(castDevice('tv', bilibili: true));
          final positions = gap == 'early TV Stop' ? [46, 47] : [47, 48];
          for (final seconds in positions) {
            h.devices.status = CastRemoteStatus(
              transport: CastTransportState.playing,
              matchesMedia: true,
              position: Duration(seconds: seconds),
              duration: gap == 'missing remote duration' ? null : _castDuration,
              canSeek: true,
            );
            await tester.pump(const Duration(seconds: 1));
          }
          switch (gap) {
            case 'brief gap' || 'stale gap':
              h.devices.status = const CastRemoteStatus(
                transport: CastTransportState.unknown,
              );
              for (var i = 0; i < (gap == 'brief gap' ? 1 : 3); i++) {
                await tester.pump(const Duration(seconds: 1));
              }
            case 'partial slot transition':
              h.devices.status = const CastRemoteStatus(
                transport: CastTransportState.noMedia,
              );
              await tester.pump(const Duration(seconds: 1));
            case 'repeated progress' || 'repeated progress beyond deadline':
              for (var i = 0; i < (gap == 'repeated progress' ? 1 : 3); i++) {
                await tester.pump(const Duration(seconds: 1));
              }
            case 'read error':
              h.devices.failStatus = true;
              await tester.pump(const Duration(seconds: 1));
              h.devices.failStatus = false;
            case 'foreign identity':
              h.devices.status = const CastRemoteStatus(
                transport: CastTransportState.playing,
                matchesMedia: false,
              );
              await tester.pump(const Duration(seconds: 1));
            case 'early TV Stop':
              h.devices.status = const CastRemoteStatus(
                transport: CastTransportState.stopped,
                matchesMedia: true,
                explicitlyStopped: true,
                position: Duration(seconds: 47),
                duration: _castDuration,
              );
              await tester.pump(const Duration(seconds: 1));
            case 'manual pause':
              await h.controller.control(CastCommand.pause);
            case 'manual Stop':
              await h.controller.control(CastCommand.stop);
            case 'disconnect':
              h.controller.disconnect();
            case 'pending seek':
              await h.controller.seek(const Duration(seconds: 20));
              expect(h.controller.isSeeking, isTrue);
          }
          expect(completed, isEmpty);
          h.devices.status = CastRemoteStatus(
            transport: CastTransportState.noMedia,
            avTransportSlotCleared: gap != 'missing slot evidence',
          );
          await tester.pump(Duration(seconds: gap == 'read error' ? 2 : 1));
          expect(
            completed,
            hasLength(
              gap == 'brief gap' ||
                      gap == 'partial slot transition' ||
                      gap == 'repeated progress'
                  ? 1
                  : 0,
            ),
          );
        } finally {
          h.dispose();
        }
      },
    );
  }

  testWidgets('explicit cloud completion survives one failed status read', (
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
      await h.controller.connect(castDevice('tv', bilibili: true));
      h.devices.status = _playing(47);
      await tester.pump(const Duration(seconds: 1));
      h.devices.failStatus = true;
      await tester.pump(const Duration(seconds: 1));
      expect(completed, isEmpty);
      h.devices.failStatus = false;
      h.devices.status = const CastRemoteStatus(
        transport: CastTransportState.completed,
        matchesMedia: true,
      );
      await tester.pump(const Duration(seconds: 2));
      expect(completed, [h.controller.request]);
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
    'old cloud completion',
    'cloud completion during unconfirmed seek',
    'cloud explicit Stop at the end',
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
        final cloud = caseName.contains('cloud');
        await h.controller.connect(castDevice('a', bilibili: cloud));
        final positions = switch (caseName) {
          'seek into the tail' ||
          'remote seek into the tail' ||
          'cloud completion during unconfirmed seek' ||
          'distant terminal jump' => [14, 15],
          'no matching URI' ||
          'no media at end' ||
          'cloud explicit Stop at the end' => [48, 49],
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
          case 'unrelated URI' || 'distant terminal jump':
            // An exact terminal sample still needs identity and timing evidence.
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
          case 'old cloud completion' ||
              'cloud completion during unconfirmed seek':
            final sameMedia =
                caseName == 'cloud completion during unconfirmed seek';
            if (sameMedia) await h.controller.seek(_castDuration);
            h.devices.status = CastRemoteStatus(
              transport: CastTransportState.completed,
              matchesMedia: sameMedia,
            );
          case 'cloud explicit Stop at the end':
            h.devices.status = const CastRemoteStatus(
              transport: CastTransportState.stopped,
              position: Duration.zero,
              matchesMedia: true,
              explicitlyStopped: true,
            );
          default:
            break;
        }
        if (!const {
          'old cloud completion',
          'cloud completion during unconfirmed seek',
          'cloud explicit Stop at the end',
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

  for (final event in [
    'EOF',
    'pause',
    'stop',
    'TV pause',
    'TV rewind',
    'foreign media',
    'read failure',
  ]) {
    testWidgets(
      'cloud tail lookup remains controllable until handoff ($event)',
      (tester) async {
        final pending = Completer<Uri>();
        final results = <bool>[];
        late final _PollingHarness h;
        h = _PollingHarness(
          tester,
          onAdvanceRequested: (request, token) async {
            h.media.pending = pending;
            results.add(
              await h.controller.replaceMedia(
                _nextRequest,
                '下一集',
                advance: token,
              ),
            );
          },
        );
        try {
          await h.controller.connect(castDevice('tv', bilibili: true));
          h.devices.status = _playing(46);
          await tester.pump(const Duration(seconds: 1));
          final delayedPoll = h.devices.pendingStatus =
              Completer<CastRemoteStatus>();
          await tester.pump(const Duration(seconds: 3));
          h.devices.pendingStatus = null;
          delayedPoll.complete(_playing(49));
          await tester.pump();
          expect(h.media.calls, 2);
          expect(h.controller.busy, isFalse);
          expect(h.controller.transport, CastingTransport.playing);
          switch (event) {
            case 'EOF':
              h.devices.status = const CastRemoteStatus(
                transport: CastTransportState.noMedia,
                avTransportSlotCleared: true,
              );
            case 'pause':
              await h.controller.control(CastCommand.pause);
            case 'stop':
              await h.controller.control(CastCommand.stop);
            case 'TV pause':
              h.devices.status = _remoteStatus(CastTransportState.paused, 49);
            case 'TV rewind':
              h.devices.status = _playing(2);
            case 'foreign media':
              h.devices.status = const CastRemoteStatus(
                transport: CastTransportState.playing,
                matchesMedia: false,
              );
            case 'read failure':
              h.devices.failStatus = true;
          }
          await tester.pump(const Duration(seconds: 1));
          if (event == 'EOF') {
            expect(h.controller.transport, CastingTransport.ended);
          }
          pending.complete(_castUri);
          await tester.pump();
          expect(results, [event == 'EOF']);
          expect(h.devices.media.map((item) => item.request.cid), [
            h.localRequest.cid,
            if (event == 'EOF') _nextRequest.cid,
          ]);
        } finally {
          h.dispose();
        }
      },
    );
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

  testWidgets('rewinding cancels a next URL already prepared during the tail', (
    tester,
  ) async {
    final results = <bool>[];
    late final _PollingHarness h;
    h = _PollingHarness(
      tester,
      onAdvanceRequested: (_, token) async {
        results.add(
          await h.controller.replaceMedia(_nextRequest, '下一集', advance: token),
        );
      },
    );
    addTearDown(h.dispose);
    await h.controller.connect(castDevice('tv', bilibili: true));
    for (final second in [46, 47]) {
      h.devices.status = _playing(second, canSeek: true);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(h.media.calls, 2);
    expect(results, isEmpty);
    await h.controller.seek(const Duration(seconds: 20));
    h.devices.status = _playing(20, canSeek: true);
    await tester.pump(const Duration(seconds: 1));
    expect(results, [false]);
    expect(h.devices.media, hasLength(1));
    expect(h.controller.confirmedPosition, const Duration(seconds: 20));
  });

  test(
    'automatic replacement confirms the queue intent again after resolving',
    () async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('a'));
      final generation = h.controller.generation;
      var allowed = true;
      final pending = h.media.pending = Completer<Uri>();
      final replacement = h.controller.replaceMedia(
        _nextRequest,
        '下一集',
        expectedGeneration: generation,
        mayCommit: () => allowed,
      );
      expect(h.media.calls, 2);
      allowed = false;
      pending.complete(_castUri);
      expect(await replacement, isFalse);
      expect(h.controller.request.cid, h.request.cid);
      expect(h.devices.calls, ['set:a', 'play:a']);
    },
  );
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
    Future<void> Function(CastMediaRequest, RequestCancellation)?
    onAdvanceRequested,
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
      onAdvanceRequested:
          onAdvanceRequested ??
          (request, _) async {
            if (controller.transport == CastingTransport.ended) {
              await onCompleted?.call(request);
            }
          },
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
