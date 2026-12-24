import 'package:bili_player/bili_player.dart';
import 'package:bilisail/core/platform/picture_in_picture_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('bilisail/picture_in_picture');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  var permitted = true;

  Future<void> event(String method, Object arguments) async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, arguments)),
      (_) {},
    );
  }

  setUp(() {
    permitted = true;
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'isSupported' => true,
        'enter' => permitted,
        _ => null,
      };
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
  });

  test('Android keeps the playing surface only for accepted PiP', () async {
    final service = PictureInPictureService(platform: TargetPlatform.android);
    expect(await service.isSupported(), isTrue);
    final snapshots = ValueNotifier(
      const PlaybackSnapshot(phase: PlaybackPhase.playing, generation: 1),
    );
    addTearDown(snapshots.dispose);
    var closed = false;
    var restored = false;
    final playback = PictureInPicturePlayback(
      snapshots: snapshots,
      handle: null,
      live: false,
      isCurrent: () => true,
      setPlaying: (_) async {},
      seek: (_) async {},
      restore: () async => restored = true,
      close: () => closed = true,
    );
    permitted = false;
    expect(await service.enter(16 / 9, playback: playback), isFalse);
    expect(service.active.value, isFalse);
    permitted = true;
    expect(await service.enter(99, playback: playback), isTrue);
    expect((calls.last.arguments as Map)['aspectRatio'], 2.39);
    expect(service.active.value, isTrue);
    final first = (calls.last.arguments as Map)['request'];
    await event('restore', {'request': first});
    expect(restored, isTrue);
    expect(closed, isFalse);
    expect(await service.enter(1, playback: playback), isTrue);
    final second = (calls.last.arguments as Map)['request'];
    await event('closed', {'request': first});
    expect(closed, isFalse);
    await event('closed', {'request': second});
    expect(closed, isTrue);
    expect(service.active.value, isFalse);
  });

  test(
    'iOS routes commands only to the active native output and request',
    () async {
      final service = PictureInPictureService(platform: TargetPlatform.iOS);
      expect(await service.isSupported(), isTrue);
      final snapshots = ValueNotifier(
        const PlaybackSnapshot(
          phase: PlaybackPhase.playing,
          desiredPlaying: true,
          generation: 1,
          position: Duration(seconds: 8),
          duration: Duration(seconds: 12),
        ),
      );
      addTearDown(snapshots.dispose);
      var current = true;
      final commands = <Object>[];
      PictureInPicturePlayback playback({bool live = false, int? handle}) =>
          PictureInPicturePlayback(
            snapshots: snapshots,
            handle: handle,
            live: live,
            setPlaying: (play) async => commands.add(play),
            seek: (time) async => commands.add(time),
            restore: () async {
              commands.add('restore');
              return true;
            },
            close: () => commands.add('close'),
            isCurrent: () => current,
          );
      expect(await service.enter(1, playback: playback()), isFalse);
      expect(await service.enter(1, playback: playback(handle: 87)), isTrue);
      final first = (calls.last.arguments as Map)['request'];
      snapshots.value = snapshots.value.copyWith(
        position: const Duration(seconds: 9),
      );
      expect(calls.last.method, 'update');
      await event('setPlaying', {'request': first, 'playing': false});
      await event('skip', {'request': first, 'delta': 5000});
      current = false;
      await event('setPlaying', {'request': first, 'playing': true});
      current = true;
      await event('restore', {'request': first});
      expect(commands, [false, const Duration(seconds: 12), 'restore']);
      expect(service.active.value, isFalse);
      final count = calls.length;
      snapshots.value = snapshots.value.copyWith(position: Duration.zero);
      expect(calls, hasLength(count));

      expect(
        await service.enter(1, playback: playback(handle: 99, live: true)),
        isTrue,
      );
      final second = (calls.last.arguments as Map)['request'];
      await event('closed', {'request': first});
      expect(service.active.value, isTrue);
      await event('skip', {'request': second, 'delta': 1000});
      await event('closed', {'request': second});
      expect(commands, [
        false,
        const Duration(seconds: 12),
        'restore',
        'close',
      ]);
      expect(service.active.value, isFalse);
    },
  );
}
