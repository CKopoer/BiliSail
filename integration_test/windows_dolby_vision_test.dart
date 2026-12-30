import 'dart:io';
import 'dart:ui' as ui;

import 'package:bili_player/bili_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/native_hdr_display.dart';
import 'support/native_playback_window.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('Profile 5 texture matches a Dolby-aware SDR reference', (
    tester,
  ) async {
    final fixtures = Platform.environment['BILI_TEST_DOVI_DIR'];
    expect(
      fixtures,
      isNotNull,
      reason: 'Use tool/test-windows-dolby-vision.ps1',
    );
    final engine = MediaKitEngine(
      onDiagnostic: (event) {
        debugPrint('DOVI_DIAGNOSTIC ${event.toJson()}');
      },
    );
    final boundaryKey = GlobalKey();
    simulateSdrDisplay(tester);
    final mode = NativeVideoOutputMode.values.byName(
      Platform.environment['BILI_LAYER_MODE'] ?? 'compatible',
    );
    final policy = MediaRequestPolicy();
    final audio = File('test/fixtures/media/audio.m4a').absolute.uri;
    // The runner can restore a client area narrower than the reference.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.binding.waitUntilFirstFrameRasterized;
    final window = NativePlaybackWindow(0);
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final expand =
        !window.isMaximized && (size.width < 640 || size.height < 360);
    try {
      if (expand) window.maximize();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: boundaryKey,
                child: SizedBox(
                  width: 640,
                  height: 360,
                  child: VideoSurface(engine: engine),
                ),
              ),
            ),
          ),
        ),
      );
      final referenceCodec = await ui.instantiateImageCodec(
        await File('$fixtures/reference.png').readAsBytes(),
        targetWidth: 640,
        targetHeight: 360,
      );
      final referenceFrame = await referenceCodec.getNextFrame();
      final reference = await referenceFrame.image.toByteData();
      referenceFrame.image.dispose();
      referenceCodec.dispose();
      expect(reference, isNotNull);

      final sdrSource = DashPairSource(
        video: MediaTrack(
          uri: File('test/fixtures/media/video.mp4').absolute.uri,
          requestPolicy: policy,
        ),
        audio: MediaTrack(uri: audio, requestPolicy: policy),
      );
      await _withFrames(
        tester,
        engine.open(sdrSource, OpenOptions(volume: 0, nativeVideoOutput: mode)),
      );
      final sdrDecoder = await engine.inspectHardwareDecoder();

      for (final decoding in VideoDecodingMode.values) {
        await _withFrames(
          tester,
          engine.open(
            DashPairSource(
              video: MediaTrack(
                uri: File('$fixtures/video.mp4').uri,
                // Intentionally omit the codec: local/offline media must also
                // be recognized from its native DOVI configuration record.
                requestPolicy: policy,
              ),
              audio: MediaTrack(uri: audio, requestPolicy: policy),
            ),
            OpenOptions(
              play: false,
              volume: 0,
              videoDecoding: decoding,
              nativeVideoOutput: mode,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        final decoder = await engine.inspectHardwareDecoder();
        final output = await engine.inspectNativeOutputConfiguration();
        expect(output['textureCreated'], isTrue);
        expect(output['videoOutput'], 'libmpv');
        expect(output['videoSync'], 'audio');
        final exporter = engine.videoOutput as VideoFrameExporter;
        expect(exporter.canExportFrame.value, isTrue);
        debugPrint('DOVI_DECODER mode=${decoding.name} actual=$decoder');
        if (decoding == VideoDecodingMode.software) expect(decoder, 'no');
        final boundary =
            boundaryKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final frame = await boundary.toImage();
        try {
          expect(frame.width, 640);
          expect(frame.height, 360);
          final pixels = await frame.toByteData();
          expect(pixels, isNotNull);
          var error = 0;
          for (var i = 0; i < pixels!.lengthInBytes; i += 4) {
            for (var channel = 0; channel < 3; channel++) {
              error +=
                  (pixels.getUint8(i + channel) -
                          reference!.getUint8(i + channel))
                      .abs();
            }
          }
          final meanError = error / (frame.width * frame.height * 3);
          final png = await frame.toByteData(format: ui.ImageByteFormat.png);
          await File('$fixtures/${decoding.name}.png')
              .writeAsBytes(png!.buffer.asUint8List());
          debugPrint('DOVI_COLOR decoding=${decoding.name} MAE=$meanError');
          // Allow scaling/renderer differences. The unconverted texture has
          // MAE > 40 on this fixture, including its strong green/purple cast.
          expect(meanError, lessThan(12), reason: 'Profile 5 color conversion');
        } finally {
          frame.dispose();
        }
        await _withFrames(tester, engine.play());
        await tester.pump(const Duration(milliseconds: 500));
        expect(engine.inspectDiagnostics().hasDecodedAudio, isTrue);
        expect(engine.currentSnapshot.position, greaterThan(Duration.zero));
        await _withFrames(tester, engine.seek(const Duration(seconds: 2)));
        await _withFrames(tester, engine.pause());
        await tester.pump(const Duration(milliseconds: 300));
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        // The snapshot can retain buffering=true when paused during a seek.
        // Verify the pause behavior through its intent and frozen media clock.
        final pausedPosition = engine.currentSnapshot.position;
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          (engine.currentSnapshot.position - pausedPosition).abs(),
          lessThan(const Duration(milliseconds: 100)),
        );
        expect(engine.currentSnapshot.phase, isNot(PlaybackPhase.failed));
      }

      // A new SDR source must not inherit the conversion or copy decoder.
      await _withFrames(
        tester,
        engine.open(
          sdrSource,
          OpenOptions(play: true, volume: 0, nativeVideoOutput: mode),
        ),
      );
      expect(await engine.inspectHardwareDecoder(), sdrDecoder);
      debugPrint('DOVI_SDR_RESTORED decoder=$sdrDecoder');
      await checkNativeHdrDisplay(
        tester,
        engine,
        DashPairSource(
          video: MediaTrack(
            uri: File('$fixtures/video.mp4').uri,
            requestPolicy: policy,
          ),
          audio: MediaTrack(uri: audio, requestPolicy: policy),
        ),
        _withFrames,
      );
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await engine.dispose();
      if (expand) {
        window.restore();
        await tester.pump(const Duration(milliseconds: 350));
      }
    }
  });

  if (const bool.fromEnvironment('BILI_TEST_AUTO_HDR')) {
    testWidgets(
      'visible Windows HDR playback switches and restores the display',
      (tester) async {
        // The integration binding may not send the initial lifecycle event.
        if (tester.binding.lifecycleState == null) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
        const channel = MethodChannel('bilisail/hdr_video');
        Future<String?> transfer() => channel.invokeMethod<String>(
          'supported',
          {'view': tester.view.viewId},
        );
        expect(await transfer(), isNull, reason: 'Start with Windows HDR off');
        final fixtures = Platform.environment['BILI_TEST_DOVI_DIR'];
        final policy = MediaRequestPolicy();
        final video = MediaTrack(
          uri: File('$fixtures/video.mp4').uri,
          requestPolicy: policy,
        );
        final audio = MediaTrack(
          uri: File('test/fixtures/media/audio.m4a').absolute.uri,
          requestPolicy: policy,
        );
        final source = DashPairSource(video: video, audio: audio);
        final sdr = DashPairSource(
          video: MediaTrack(
            uri: File('test/fixtures/media/video.mp4').absolute.uri,
            requestPolicy: policy,
          ),
          audio: audio,
        );
        final first = MediaKitEngine();
        final second = MediaKitEngine();
        const options = OpenOptions(volume: 0);
        Future<void> mount({required bool firstEnabled}) => tester.pumpWidget(
          MaterialApp(
            home: Row(
              children: [
                Expanded(
                  child: VideoSurface(
                    engine: first,
                    autoSwitchSystemHdr: firstEnabled,
                  ),
                ),
                Expanded(
                  child: VideoSurface(
                    engine: second,
                    autoSwitchSystemHdr: true,
                  ),
                ),
              ],
            ),
          ),
        );
        try {
          await mount(firstEnabled: true);
          await _withFrames(
            tester,
            first.open(DashVideoSource(video), options),
          );
          expect(
            await transfer(),
            isNull,
            reason: 'Preview must not switch HDR',
          );
          await mount(firstEnabled: false);
          await _withFrames(tester, first.open(source, options));
          expect(
            await transfer(),
            isNull,
            reason: 'Automatic switching is off',
          );
          await mount(firstEnabled: true);
          for (var i = 0; i < 80; i++) {
            final config = await first.inspectNativeOutputConfiguration();
            if (config['nativeHdrSurface'] == true) break;
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(await transfer(), 'pq', reason: 'Enabled during playback');
          await _withFrames(tester, second.open(source, options));
          for (final engine in [first, second]) {
            final config = await engine.inspectNativeOutputConfiguration();
            debugPrint('WINDOWS_AUTO_HDR ${await transfer()} $config');
            expect(await transfer(), 'pq');
            expect(config['nativeHdrSurface'], isTrue);
            expect(config['videoOutputMatrix'], 'dolbyvision');
            expect(config['targetTransfer'], 'pq');
          }
          await _withFrames(tester, first.open(sdr, options));
          await tester.pump(const Duration(milliseconds: 1300));
          expect(await transfer(), 'pq', reason: 'Second player still visible');
          await _withFrames(tester, second.open(sdr, options));
          for (var i = 0; i < 60 && await transfer() != null; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(await transfer(), isNull, reason: 'Last HDR output released');
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await first.dispose();
          await second.dispose();
        }
      },
    );
  }
}

Future<void> _withFrames(WidgetTester tester, Future<void> operation) async {
  var done = false;
  (Object, StackTrace)? failure;
  final completion = operation
      .timeout(const Duration(seconds: 40))
      .then<void>(
        (_) => done = true,
        onError: (Object error, StackTrace stack) {
          failure = (error, stack);
          done = true;
        },
      );
  while (!done) {
    await tester.pump(const Duration(milliseconds: 16));
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  await completion;
  if (failure case final error?) {
    Error.throwWithStackTrace(error.$1, error.$2);
  }
}
