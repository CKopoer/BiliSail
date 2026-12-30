import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:bili_player/src/android_benchmark_surface.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const size = VideoDimensions(3840, 2160);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = AndroidBenchmarkSurface.channel;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('layered probe places one native host in physical pixels', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(2400, 1080);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final placements = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'create') return {'id': 30, 'layered': true};
      if (call.method == 'place') placements.add(call.arguments);
      return null;
    });
    final surface = AndroidBenchmarkSurface(size);
    await surface.bind((_, _) async {});
    await tester.pumpWidget(
      Center(child: SizedBox(width: 640, height: 360, child: surface.build())),
    );
    expect(find.byType(PlatformViewLink), findsNothing);
    await tester.pumpWidget(surface.build());
    await tester.pump();
    expect(placements, [
      {'id': 30, 'left': 560, 'top': 180, 'width': 1280, 'height': 720},
      {'id': 30, 'left': 240, 'top': 0, 'width': 1920, 'height': 1080},
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    await surface.release();
  });

  test(
    'binds a valid producer before enabling the VO and video track',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'create') {
          expect(call.arguments, {'width': 3840, 'height': 2160});
          return {'id': 75, 'layered': false};
        }
        expect(call.arguments, 75);
        return call.method == 'frame' ? true : null;
      });
      final surface = AndroidBenchmarkSurface(size);
      await surface.bind((key, value) async => calls.add('$key=$value'));
      await surface.waitForBuffer();
      await surface.release();
      await surface.release();
      expect(calls, [
        'create',
        'vo=null',
        'force-window=no',
        'hwdec=mediacodec',
        'android-surface-size=3840x2160',
        'wid=75',
        'vo=mediacodec_embed',
        'vid=auto',
        'frame',
        'release',
      ]);
    },
  );

  test('late allocation is released without changing mpv', () async {
    final allocated = Completer<Map<String, Object>>();
    final released = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'create') return allocated.future;
      released.add(call.arguments);
      return null;
    });
    final surface = AndroidBenchmarkSurface(size);
    final binding = expectLater(
      surface.bind((_, _) async => fail('obsolete bind')),
      throwsStateError,
    );
    final closing = surface.release();
    allocated.complete({'id': 31, 'layered': true});
    await Future.wait([binding, closing]);
    expect(released, [31]);
  });

  test(
    'a production build without the channel fails before touching mpv',
    () async {
      final surface = AndroidBenchmarkSurface(size);
      await expectLater(
        surface.bind((_, _) async => fail('no surface')),
        throwsA(isA<MissingPluginException>()),
      );
      await surface.release();
    },
  );
}
