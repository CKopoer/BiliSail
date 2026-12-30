import '../test/support/material_tooltip_finder.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:bili_player/bili_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/native_playback_window.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('Windows resize and information toggle retain the live texture', (
    tester,
  ) async {
    initializePlayerBackend();
    final fixtures = Platform.environment['BILI_TEST_MEDIA_DIR'];
    expect(
      fixtures,
      isNotNull,
      reason: 'Set BILI_TEST_MEDIA_DIR to local fixtures',
    );
    var targetErrors = 0;
    final engine = MediaKitEngine(
      onDiagnostic: (event) {
        if (event.nativeError?.detail ==
            NativeErrorDetail.renderTargetNotWritable) {
          targetErrors++;
        }
      },
    );
    final showInfo = ValueNotifier(true);
    final boundaryKey = GlobalKey();
    final surfaceKey = GlobalKey();
    // The runner preserves the saved size until its first frame is shown.
    // A resize before that point is discarded on a restored narrow window.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.binding.waitUntilFirstFrameRasterized;
    final window = NativePlaybackWindow(0);
    final maximized = window.isMaximized;
    if (maximized) window.restore();
    final originalSize = window.outerSize;
    try {
      window.resize(1000, 700);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: FractionallySizedBox(
                widthFactor: .5,
                heightFactor: .5,
                child: ValueListenableBuilder<bool>(
                  valueListenable: showInfo,
                  builder: (context, visible, _) => Row(
                    children: [
                      Expanded(
                        child: RepaintBoundary(
                          key: boundaryKey,
                          child: VideoSurface(key: surfaceKey, engine: engine),
                        ),
                      ),
                      if (visible) const SizedBox(width: 180),
                    ],
                  ),
                ),
              ),
            ),
            floatingActionButton: FloatingActionButton(
              tooltip: '切换视频信息',
              onPressed: () => showInfo.value = !showInfo.value,
              child: const Icon(Icons.info_outline),
            ),
          ),
        ),
      );
      final policy = MediaRequestPolicy();
      await _withFrames(
        tester,
        engine.open(
          DashPairSource(
            video: MediaTrack(
              uri: File('$fixtures/video.mp4').uri,
              requestPolicy: policy,
            ),
            audio: MediaTrack(
              uri: File('$fixtures/audio.m4a').uri,
              requestPolicy: policy,
            ),
          ),
          const OpenOptions(play: false, volume: 0),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      final generation = engine.currentSnapshot.generation;
      final state = tester.state(find.byType(VideoSurface));
      final textureId = tester.widget<Texture>(find.byType(Texture)).textureId;
      final outputWidths = <int?>{};

      Future<int> checkFrame() async {
        expect(tester.state(find.byType(VideoSurface)), same(state));
        expect(
          tester.widget<Texture>(find.byType(Texture)).textureId,
          textureId,
        );
        expect(engine.currentSnapshot.generation, generation);
        expect(engine.inspectDiagnostics().hasDecodedAudio, isTrue);
        outputWidths.add(engine.inspectDiagnostics().outputWidth);
        final boundary =
            boundaryKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await boundary.toImage();
        try {
          final pixels = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          expect(pixels, isNotNull);
          var colored = 0;
          for (var i = 0; i < pixels!.lengthInBytes; i += 16) {
            if (pixels.getUint8(i) +
                    pixels.getUint8(i + 1) +
                    pixels.getUint8(i + 2) >
                100) {
              colored++;
            }
          }
          expect(
            colored,
            greaterThan(100),
            reason: 'Video frame must not be black',
          );
          expect(tester.takeException(), isNull);
          return Object.hashAll([
            for (var i = 0; i < pixels.lengthInBytes; i += 256)
              pixels.getUint32(i),
          ]);
        } finally {
          image.dispose();
        }
      }

      Future<void> checkLayoutTransition() async {
        // Check the intervening Flutter frames as well as the settled cap.
        // Keeping only a final screenshot would miss a short black flash.
        for (var frame = 0; frame < 3; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          await checkFrame();
        }
        await tester.pump(const Duration(milliseconds: 350));
        await checkFrame();
      }

      final initialFrame = await checkFrame();
      await _withFrames(tester, engine.seek(const Duration(seconds: 3)));
      await tester.pump(const Duration(milliseconds: 200));
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      expect(
        await checkFrame(),
        isNot(initialFrame),
        reason: 'A paused seek must publish its new frame without playing',
      );

      for (final playing in [false, true]) {
        if (playing) await _withFrames(tester, engine.play());
        for (final width in [800, 1100, 900, 1200]) {
          window.resize(width, 700);
          await checkLayoutTransition();
          if (const bool.fromEnvironment('BILI_RESIZE_INSPECT') &&
              !playing &&
              width == 800) {
            debugPrint('VIDEO_RESIZE_INSPECT width=$width playing=$playing');
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(seconds: 15)),
            );
          }
          await tester.tap(findMaterialTooltip('切换视频信息'));
          await checkLayoutTransition();
          expect(engine.currentSnapshot.desiredPlaying, playing);
        }
      }
      expect(
        outputWidths.length,
        greaterThan(1),
        reason: 'Exercise native resize',
      );
      expect(targetErrors, 0, reason: 'Every mailbox must accept GPU clears');
      debugPrint(
        'VIDEO_RESIZE sameSurface=true sameTexture=true pixels=true '
        'pausedAndPlaying=true outputWidths=$outputWidths',
      );
    } finally {
      await tester.pumpWidget(const SizedBox());
      await _withFrames(tester, engine.dispose());
      showInfo.dispose();
      window.resize(originalSize.width.round(), originalSize.height.round());
      if (maximized) window.maximize();
      // Let the runner's 250 ms geometry save finish before test exit.
      await tester.pump(const Duration(milliseconds: 350));
    }
  });
  // Use the actual demuxer, decoder, swapchain and texture plugin. Only the
  // host's acceptance of the plane is controlled to exercise driver failures.
  for (final failure in ['bind', 'display', 'enhancements']) {
    testWidgets('Windows lazy texture preserves the DASH pair on $failure', (
      tester,
    ) async {
      initializePlayerBackend();
      final engine = MediaKitEngine();
      const channel = MethodChannel('bilisail/hdr_video');
      final messenger = tester.binding.defaultBinaryMessenger;
      var creates = 0, releases = 0, binds = 0;
      var available = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'supported':
            return available ? 'srgb' : null;
          case 'create':
            return ++creates;
          case 'bind':
            binds++;
            return failure != 'bind';
          case 'matches':
          case 'place':
            return available;
          case 'release':
            releases++;
          case 'refreshRate':
            return 60.0;
        }
        return null;
      });
      if (tester.binding.lifecycleState == null) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      final policy = MediaRequestPolicy();
      MediaTrack track(String name) => MediaTrack(
        uri: File('test/fixtures/media/$name').absolute.uri,
        requestPolicy: policy,
      );
      Future<void> mount({bool enhance = false}) => tester.pumpWidget(
        MaterialApp(
          home: VideoSurface(
            engine: engine,
            enhancements: (
              superResolution: SuperResolution.off,
              interpolation: enhance,
            ),
          ),
        ),
      );
      try {
        await mount();
        await _withFrames(
          tester,
          engine.open(
            DashPairSource(
              video: track('video.mp4'),
              audio: track('audio.m4a'),
            ),
            OpenOptions(
              volume: 0,
              nativeVideoOutput: NativeVideoOutputMode.layeredGpu,
            ),
          ),
        );
        final generation = engine.currentSnapshot.generation;
        final readiness = engine.videoOutput as VideoFrameReadiness;
        final initial = await engine.inspectNativeOutputConfiguration();
        expect(initial['textureCreated'], failure == 'bind');
        expect(initial['layeredSurface'], failure != 'bind');
        expect(initial['videoSync'], 'audio');
        await _withFrames(tester, engine.seek(const Duration(seconds: 2)));
        if (failure == 'display') available = false;
        if (failure == 'enhancements') await mount(enhance: true);
        for (var i = 0; i < 100; i++) {
          final state = await engine.inspectNativeOutputConfiguration();
          if (state['videoOutput'] == 'libmpv' &&
              readiness.frameReady.value &&
              (failure != 'enhancements' || state['interpolation'] == true)) {
            break;
          }
          await tester.pump(const Duration(milliseconds: 60));
        }
        final output = await engine.inspectNativeOutputConfiguration();
        expect(output['textureCreated'], isTrue);
        expect(output['layeredSurface'], isFalse);
        expect(output['videoOutput'], 'libmpv');
        expect(output['interpolation'], failure == 'enhancements');
        expect(readiness.frameReady.value, isTrue);
        expect(find.byType(Texture), findsOneWidget);
        expect(creates, 1);
        expect(binds, 1);
        expect(releases, 1);
        expect(
          engine.currentSnapshot.position.inMilliseconds,
          closeTo(2000, 250),
        );
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        await mount();
        await _withFrames(tester, engine.play());
        await tester.pump(const Duration(milliseconds: 550));
        expect(engine.inspectDiagnostics().hasDecodedAudio, isTrue);
        expect(
          engine.currentSnapshot.position.inMilliseconds,
          greaterThan(2200),
        );
        expect(engine.currentSnapshot.generation, generation);
        expect(
          (await engine.inspectNativeOutputConfiguration())['videoSync'],
          'audio',
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await _withFrames(tester, engine.dispose());
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
  }
}

Future<void> _withFrames(WidgetTester tester, Future<void> operation) async {
  var done = false;
  Object? failure;
  final completion = operation
      .timeout(const Duration(seconds: 40))
      .then<void>(
        (_) => done = true,
        onError: (Object error, StackTrace stack) {
          failure = error;
          done = true;
        },
      );
  while (!done) {
    await tester.pump(const Duration(milliseconds: 16));
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  await completion;
  if (failure case final error?) throw error;
}
