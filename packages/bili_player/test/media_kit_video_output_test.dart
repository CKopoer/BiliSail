import 'dart:async';
import 'dart:io';

import 'package:bili_player/bili_player.dart'
    show VideoDecodingMode, VideoDimensions;
import 'package:bili_player/src/media_kit_video_output.dart';
import 'package:bili_player/src/playback_backend.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

final class _ScreenLock extends WakelockPlusPlatformInterface {
  final requests = <bool>[];

  @override
  Future<void> toggle({required bool enable}) async => requests.add(enable);
}

final class _Player extends mk.PlatformPlayer {
  _Player() : super(configuration: const mk.PlayerConfiguration());

  bool get hasWidthListener => widthController.hasListener;
  bool get hasHeightListener => heightController.hasListener;
  int pauses = 0, plays = 0;

  @override
  Future<int> get handle async => 123;

  @override
  Future<void> pause() async {
    pauses++;
    state = state.copyWith(playing: false);
    playingController.add(false);
  }

  @override
  Future<void> play() async {
    plays++;
    state = state.copyWith(playing: true);
    playingController.add(true);
  }

  void publishDimensions(int width, int height) {
    state = state.copyWith(width: width, height: height);
    widthController.add(width);
    heightController.add(height);
  }
}

final class _SdkPlayer extends Fake implements mk.Player {
  _SdkPlayer(this.platform);
  Completer<Uint8List?>? pending;
  int captures = 0;

  @override
  Future<Uint8List?> screenshot({
    String? format = 'image/jpeg',
    bool includeLibassSubtitles = false,
  }) async {
    expect(format, 'image/jpeg');
    expect(includeLibassSubtitles, isFalse);
    captures++;
    return pending?.future ?? Uint8List.fromList([255, 216, 255]);
  }

  @override
  final _Player platform;
  @override
  mk.PlayerState get state => platform.state;
  @override
  mk.PlayerStream get stream => platform.stream;
  @override
  Future<int> get handle => platform.handle;
  @override
  Future<void> play() => platform.play();
  @override
  Future<void> pause() => platform.pause();
}

final class _UnopenedPlayer extends _Player {
  final requestedHandle = Completer<void>();
  final openFailure = StateError('Test stops before accessing libmpv');

  @override
  Future<int> get handle async {
    requestedHandle.complete();
    throw openFailure;
  }
}

final class _PlatformOutput extends mkv.PlatformVideoController {
  _PlatformOutput(mk.Player player, int textureId)
    : super(player, const mkv.VideoControllerConfiguration()) {
    id.value = textureId;
    rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
  }

  @override
  Future<void> setSize({int? width, int? height}) async {}

  void renderFrame() {
    if (!waitUntilFirstFrameRenderedCompleter.isCompleted) {
      waitUntilFirstFrameRenderedCompleter.complete();
    }
  }
}

final class _Controller extends Fake implements mkv.VideoController {
  _Controller(_Player backend, int textureId, {bool rendered = true})
    : output = _PlatformOutput(_SdkPlayer(backend), textureId) {
    notifier = ValueNotifier(output);
    platform = Completer<mkv.PlatformVideoController>()..complete(output);
    if (rendered) renderFrame();
  }
  final _PlatformOutput output;
  @override
  late final ValueNotifier<mkv.PlatformVideoController?> notifier;
  @override
  late final Completer<mkv.PlatformVideoController> platform;
  @override
  mk.Player get player => output.player;
  @override
  ValueNotifier<int?> get id => output.id;
  @override
  ValueNotifier<Rect?> get rect => output.rect;
  @override
  Future<void> get waitUntilFirstFrameRendered =>
      output.waitUntilFirstFrameRendered;
  @override
  Future<void> setSize({int? width, int? height}) =>
      output.setSize(width: width, height: height);
  void renderFrame() => output.renderFrame();
  void dispose() {
    notifier.dispose();
    output.dispose();
  }
}

final class _Harness {
  final output = MediaKitVideoOutput();
  late final surface = output.buildVideoSurface();

  // Inject native-free controllers through the production surface's binding.
  // All widget creation and visibility behavior still run the real output code.
  late final controllers =
      (surface as ValueListenableBuilder<mkv.VideoController?>).valueListenable
          as ValueNotifier<mkv.VideoController?>;

  Widget build() => MaterialApp(home: output.buildVideoSurface());
}

// The rasterizer samples this rectangle, including retained ancestor layers
// and the view's device pixel ratio. Widget layout alone omits both.
Rect _physicalTextureRect(WidgetTester tester) {
  final texture = tester
      .layerListOf(find.byType(Texture))
      .whereType<TextureLayer>()
      .single;
  final path = <Layer>[];
  for (Layer? layer = texture; layer != null; layer = layer.parent) {
    path.add(layer);
  }
  final transform = Matrix4.identity();
  for (final layer in path.reversed) {
    layer.parent?.applyTransform(layer, transform);
  }
  return MatrixUtils.transformRect(transform, texture.rect);
}

void main() {
  testWidgets('1:1 texture snaps at both axes and responds to output resize', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final player = _Player()..publishDimensions(1920, 1080);
    final controller = _Controller(player, 44);
    final harness = _Harness()..controllers.value = controller;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      harness.output.dispose();
      controller.dispose();
      await player.dispose();
    });
    tester.view.physicalSize = const Size(1920, 1181);
    await tester.pumpWidget(harness.build());
    await tester.pump();
    final video = tester.state(find.byType(mkv.Video));
    expect(
      _physicalTextureRect(tester),
      const Rect.fromLTWH(0, 51, 1920, 1080),
    );
    tester.view.physicalSize = const Size(1920, 1180);
    await tester.pump();
    expect(
      _physicalTextureRect(tester),
      const Rect.fromLTWH(0, 50, 1920, 1080),
    );

    // A real resize is still bilinear, with the original fractional placement.
    tester.view.physicalSize = const Size(1921, 1181);
    await tester.pump();
    expect(
      _physicalTextureRect(tester),
      const Rect.fromLTWH(0, 50.21875, 1921, 1080.5625),
    );
    expect(
      tester.widget<Texture>(find.byType(Texture)).filterQuality,
      FilterQuality.low,
    );

    tester.view.physicalSize = const Size(1181, 1920);
    controller.rect.value = const Rect.fromLTWH(0, 0, 1080, 1920);
    await tester.pump();
    expect(
      _physicalTextureRect(tester),
      const Rect.fromLTWH(51, 0, 1080, 1920),
    );
    controller.rect.value = const Rect.fromLTWH(0, 0, 540, 960);
    await tester.pump();
    expect(
      _physicalTextureRect(tester),
      const Rect.fromLTWH(50.5, 0, 1080, 1920),
    );
    expect(tester.state(find.byType(mkv.Video)), same(video));
  });

  testWidgets(
    'pixel alignment follows the view and retained parent transforms',
    (tester) async {
      tester.view.devicePixelRatio = 1.25;
      tester.view.physicalSize = const Size(2200, 1400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final player = _Player()..publishDimensions(1920, 1080);
      final controller = _Controller(player, 44);
      final harness = _Harness()..controllers.value = controller;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        harness.output.dispose();
        controller.dispose();
        await player.dispose();
      });
      final retained = RepaintBoundary(
        child: SizedBox(width: 1280, height: 787, child: harness.surface),
      );
      Widget build(double y, {double zoom = 1, double skew = 0}) => MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: Transform.translate(
            offset: Offset(0.2, y),
            child: Transform(
              transform: Matrix4.diagonal3Values(1.2 * zoom, 1.2 * zoom, 1)
                ..setEntry(0, 1, skew),
              child: MediaQuery(
                data: const MediaQueryData(devicePixelRatio: 1.5),
                child: retained,
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(build(0));
      await tester.pump();
      final retainedLayer = tester
          .renderObject<RenderRepaintBoundary>(find.byWidget(retained))
          .debugLayer;
      expect(
        _physicalTextureRect(tester),
        rectMoreOrLessEquals(const Rect.fromLTWH(0, 50, 1920, 1080)),
      );
      await tester.pumpWidget(build(1.2));
      expect(
        tester
            .renderObject<RenderRepaintBoundary>(find.byWidget(retained))
            .debugLayer,
        same(retainedLayer),
      );
      expect(
        _physicalTextureRect(tester),
        rectMoreOrLessEquals(const Rect.fromLTWH(0, 52, 1920, 1080)),
      );
      await tester.pumpWidget(build(1.2, zoom: 1.5));
      final zoomed = _physicalTextureRect(tester);
      expect(zoomed.left, closeTo(0.25, 1e-7));
      expect(zoomed.top, closeTo(76.875, 1e-7));
      expect(zoomed.width, closeTo(2880, 1e-7));
      await tester.pumpWidget(build(0, skew: 0.1));
      expect(_physicalTextureRect(tester).top, closeTo(50.25, 1e-7));
      await tester.pumpWidget(build(0));
      expect(_physicalTextureRect(tester).top, closeTo(50, 1e-7));
      expect(tester.binding.hasScheduledFrame, isFalse);
    },
  );

  testWidgets(
    'direct output reads only the current Android surface and discards pre-seek pixels',
    (tester) async {
      const channel = MethodChannel('com.alexmercerind/media_kit_video');
      final messenger = tester.binding.defaultBinaryMessenger;
      final player = _Player()..publishDimensions(1080, 1920);
      final controller = _Controller(player, 44);
      final sdk = controller.player as _SdkPlayer;
      final harness = _Harness()..controllers.value = controller;
      final output = harness.output;
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await tester.pumpWidget(const SizedBox());
        output.dispose();
        controller.dispose();
        await player.dispose();
      });
      final pending = Completer<Uint8List?>();
      var requests = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expectSync(call.method, 'BiliSail.CaptureFrame');
        expectSync(call.arguments, {
          'handle': '123',
          'generation': '7',
          'width': 1080,
          'height': 1920,
        });
        requests++;
        if (requests == 2) return pending.future;
        if (requests == 3) return null;
        return Uint8List.fromList([1, 2, 3]);
      });
      await output.bindPlayer(
        sdk,
        generation: 7,
        decoding: VideoDecodingMode.automatic,
      );
      output.confirmSourceFrame(androidDriver: 'mediacodec_embed');
      output.updateVideoDimensions(const VideoDimensions(1080, 1920));
      await tester.pumpWidget(harness.build());
      await tester.pump();
      expect(await output.exportFrame(), [1, 2, 3]);
      final stale = output.exportFrame();
      await tester.pump();
      output.invalidateFrameExport();
      pending.complete(Uint8List(3));
      expect(await stale, isNull);
      expect(await output.exportFrame(), isNull);
      expect(sdk.captures, 0);
      output.confirmSourceFrame(androidDriver: 'gpu-next');
      expect(await output.exportFrame(), [255, 216, 255]);
      expect(requests, 3);
      expect(sdk.captures, 1);
      output.resetSource(preview: true);
      output.updateVideoDimensions(const VideoDimensions(1080, 1920));
      output.confirmSourceFrame(androidDriver: 'mediacodec_embed');
      await tester.pump();
      await tester.pump();
      expect(output.frameReady.value, isTrue);
      expect(output.canExportFrame.value, isFalse);
      expect(await output.exportFrame(), isNull);
      expect(requests, 3);
      expect([player.pauses, player.plays], [0, 0]);
    },
  );

  testWidgets(
    'frame export waits for a presented SDR source and rejects stale or oversized frames',
    (tester) async {
      final player = _Player()..publishDimensions(1920, 1080);
      final controller = _Controller(player, 44);
      final sdk = controller.player as _SdkPlayer;
      final harness = _Harness()..controllers.value = controller;
      final output = harness.output;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        output.dispose();
        controller.dispose();
        await player.dispose();
      });
      await output.bindPlayer(
        sdk,
        generation: 1,
        decoding: VideoDecodingMode.automatic,
      );
      expect(output.canExportFrame.value, isFalse);
      await tester.pumpWidget(harness.build());
      await tester.pump();
      expect(output.frameReady.value, isTrue);
      expect(await output.exportFrame(), isNull);
      output.updateVideoDimensions(const VideoDimensions(7680, 4320));
      expect(await output.exportFrame(), isNull);
      expect(sdk.captures, 0);
      output.updateVideoDimensions(const VideoDimensions(1920, 1080));
      expect(output.canExportFrame.value, isTrue);
      expect(await output.exportFrame(), [255, 216, 255]);
      sdk.pending = Completer();
      final pending = output.exportFrame();
      output.advanceGeneration(2);
      sdk.pending!.complete(Uint8List(8));
      expect(await pending, isNull);
      output.resetSource();
      expect(output.canExportFrame.value, isFalse);
      expect(await output.exportFrame(), isNull);
      expect(sdk.captures, 2);
    },
  );

  testWidgets(
    'Windows keeps one screen lock across surface handoff without a Video widget',
    (tester) async {
      final previous = wakelockPlusPlatformInstance;
      final lock = _ScreenLock();
      wakelockPlusPlatformInstance = lock;
      final player = _Player();
      final controller = _Controller(player, 1);
      final harness = _Harness()..controllers.value = controller;
      final output = harness.output;
      addTearDown(() async {
        output.dispose();
        controller.dispose();
        await player.dispose();
        wakelockPlusPlatformInstance = previous;
      });
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await output.bindPlayer(
        controller.player,
        generation: 1,
        decoding: VideoDecodingMode.automatic,
      );
      await player.play();
      await tester.idle();
      expect(lock.requests, isEmpty);
      final first = Object(), second = Object();
      output.attach(first);
      await tester.idle();
      output.attach(second);
      output.detach(first);
      await tester.idle();
      expect(lock.requests, [true]);
      await player.pause();
      await tester.idle();
      await player.play();
      await tester.idle();
      output.detach(second);
      await tester.idle();
      expect(lock.requests, [true, false, true, false]);
      output.attach(first);
      await tester.idle();
      output.clearPlayer();
      await tester.idle();
      expect(lock.requests, [true, false, true, false, true, false]);
    },
    skip: !Platform.isWindows,
  );

  testWidgets(
    'mobile video texture leaves the screen lock to the shared surface',
    (tester) async {
      final player = _Player()..publishDimensions(1920, 1080);
      final controller = _Controller(player, 1);
      final harness = _Harness()..controllers.value = controller;
      addTearDown(() async {
        harness.output.dispose();
        controller.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(harness.build());
      expect(
        tester.widget<mkv.Video>(find.byType(mkv.Video)).wakelock,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'new video controller starts initialization while mobile vsync is paused',
    (tester) async {
      final player = _UnopenedPlayer();
      final output = MediaKitVideoOutput();
      final binding = tester.binding;
      addTearDown(() async {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        output.dispose();
        await player.dispose();
      });
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(binding.framesEnabled, isFalse);
      expect(binding.hasScheduledFrame, isFalse);

      final failedOpen = expectLater(
        output.bindPlayer(
          _SdkPlayer(player),
          generation: 1,
          decoding: VideoDecodingMode.automatic,
        ),
        throwsA(same(player.openFailure)),
      );
      await tester.idle();
      expect(player.requestedHandle.isCompleted, isTrue);
      await failedOpen;
      expect(binding.hasScheduledFrame, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final startInBackground in [false, true]) {
    testWidgets(
      'Android startup can proceed without raster presentation in the '
      'background (already paused=$startInBackground)',
      (tester) async {
        final binding = tester.binding;
        final player = _Player()..publishDimensions(1920, 1080);
        final controller = _Controller(player, 44, rendered: false);
        final harness = _Harness();
        final operation = PlaybackOperation(1, const Duration(seconds: 5));
        void pauseFrames() {
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        }

        void resumeFrames() {
          if (binding.lifecycleState == AppLifecycleState.resumed) return;
          binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }

        addTearDown(() async {
          resumeFrames();
          controller.renderFrame();
          await tester.pumpWidget(const SizedBox());
          harness.output.dispose();
          controller.dispose();
          await player.dispose();
        });
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        harness.output.resetSource();
        harness.controllers.value = controller;
        await tester.pumpWidget(harness.build());
        harness.output.confirmSourceFrame();
        if (startInBackground) pauseFrames();

        var ready = false;
        final presentation = harness.output.waitForPresentation(operation);
        unawaited(presentation.then((_) => ready = true));
        if (!startInBackground) {
          await tester.idle();
          expect(ready, isFalse);
          pauseFrames();
        }
        await tester.idle();
        expect(binding.framesEnabled, isFalse);
        expect(ready, isTrue);
        expect(harness.output.frameReady.value, isFalse);

        resumeFrames();
        await tester.pump();
        expect(harness.output.frameReady.value, isFalse);
        controller.renderFrame();
        await tester.pump();
        await tester.pump();
        expect(harness.output.frameReady.value, isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'a reused texture stays masked until the new source confirms its frame',
    (tester) async {
      final player = _Player()..publishDimensions(1920, 1080);
      final controller = _Controller(player, 44);
      final harness = _Harness();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        harness.output.dispose();
        controller.dispose();
        await player.dispose();
      });
      harness.controllers.value = controller;
      await tester.pumpWidget(harness.build());
      await tester.pump();
      expect(harness.output.frameReady.value, true);
      harness.output.resetSource();
      player.publishDimensions(1280, 720);
      await tester.pump();
      await tester.pump();
      expect(harness.output.frameReady.value, false);
      harness.output.confirmSourceFrame();
      await tester.pump();
      await tester.pump();
      expect(harness.output.frameReady.value, true);
      expect(harness.controllers.value, same(controller));
    },
  );

  testWidgets('surface masks the texture until the current first frame', (
    tester,
  ) async {
    final player = _Player()..publishDimensions(1920, 1080);
    final controller = _Controller(player, 44, rendered: false);
    final harness = _Harness();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      harness.output.dispose();
      controller.dispose();
      await player.dispose();
    });
    harness.controllers.value = controller;
    await tester.pumpWidget(harness.build());
    await tester.pump();
    // Keep the native texture mounted so it can receive frames, while its
    // its uninitialized RGB contents are filtered out until the first frame.
    expect(find.byType(Texture), findsOneWidget);
    final mask = find.byKey(const ValueKey('video-first-frame-mask'));
    expect(mask, findsOneWidget);
    final videoState = tester.state(find.byType(mkv.Video));
    expect(
      tester.renderObject<RenderProxyBox>(mask).debugLayer,
      isA<ColorFilterLayer>(),
    );
    expect(harness.output.frameReady.value, isFalse);

    controller.renderFrame();
    await tester.pump();
    await tester.pump();
    expect(harness.output.frameReady.value, isTrue);
    await tester.pump();
    expect(tester.renderObject<RenderProxyBox>(mask).debugLayer, isNull);
    expect(tester.state(find.byType(mkv.Video)), same(videoState));
    expect(find.byType(Texture), findsOneWidget);
    expect(player.pauses, 0);
    expect(player.plays, 0);
  });

  testWidgets('video output leaves wheel input and scaling to its host', (
    tester,
  ) async {
    final player = _Player()..publishDimensions(1920, 1080);
    final controller = _Controller(player, 44);
    final harness = _Harness();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      harness.output.dispose();
      controller.dispose();
      await player.dispose();
    });
    harness.controllers.value = controller;
    var scrolls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              GestureBinding.instance.pointerSignalResolver.register(
                event,
                (_) => scrolls++,
              );
            }
          },
          child: harness.output.buildVideoSurface(),
        ),
      ),
    );
    await tester.pump();
    final texture = find.byType(Texture);
    expect(texture, findsOneWidget);
    final rect = tester.getRect(texture);
    for (final delta in [
      const Offset(0, -120),
      const Offset(0, 120),
      const Offset(120, 0),
    ]) {
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(find.byType(mkv.Video)),
          scrollDelta: delta,
        ),
      );
      await tester.pump();
      expect(tester.getRect(texture), rect);
    }
    expect(scrolls, 3);
    expect(player.pauses, 0);
    expect(player.plays, 0);
  });

  for (final delayed in ['dimensions', 'texture', 'frame']) {
    testWidgets('frame readiness waits for $delayed and a surface frame', (
      tester,
    ) async {
      final player = _Player();
      final controller = _Controller(player, 44, rendered: false);
      final harness = _Harness();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        harness.output.dispose();
        controller.dispose();
        await player.dispose();
      });
      controller.rect.value = const Rect.fromLTWH(0, 0, 1, 1);
      harness.controllers.value = controller;
      await tester.pumpWidget(harness.build());
      expect(harness.output.frameReady.value, isFalse);

      if (delayed != 'dimensions') player.publishDimensions(1920, 1080);
      if (delayed != 'texture') {
        controller.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
      }
      if (delayed != 'frame') {
        controller.output.renderFrame();
      }
      await tester.pump();
      await tester.pump();
      expect(harness.output.frameReady.value, isFalse);

      switch (delayed) {
        case 'dimensions':
          player.publishDimensions(1920, 1080);
        case 'texture':
          controller.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
        case 'frame':
          controller.output.renderFrame();
      }
      expect(harness.output.frameReady.value, isFalse);
      await tester.pump();
      await tester.pump();
      expect(find.byType(Texture), findsOneWidget);
      expect(harness.output.frameReady.value, isTrue);

      controller.id.value = null;
      expect(harness.output.frameReady.value, isFalse);
      controller.id.value = 45;
      expect(harness.output.frameReady.value, isFalse);
      await tester.pump();
      expect(harness.output.frameReady.value, isTrue);
    });
  }

  testWidgets('frame readiness rejects retired output signals and callbacks', (
    tester,
  ) async {
    final oldPlayer = _Player()..publishDimensions(1920, 1080);
    final newPlayer = _Player()..publishDimensions(1920, 1080);
    final oldController = _Controller(oldPlayer, 11, rendered: false);
    final newController = _Controller(newPlayer, 22);
    final harness = _Harness();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      harness.output.dispose();
      oldController.dispose();
      newController.dispose();
      await oldPlayer.dispose();
      await newPlayer.dispose();
    });
    harness.controllers.value = oldController;
    await tester.pumpWidget(harness.build());
    expect(harness.output.frameReady.value, isFalse);
    harness.output.clearPlayer();
    oldController.output.renderFrame();
    await tester.pump();
    expect(harness.output.frameReady.value, isFalse);

    harness.controllers.value = newController;
    await tester.pump();
    expect(harness.output.frameReady.value, isTrue);
    expect(oldPlayer.hasWidthListener, isFalse);
    oldPlayer.publishDimensions(0, 0);
    await tester.pump();
    expect(harness.output.frameReady.value, isTrue);

    // Retire a new output before its queued post-frame publication can run.
    harness.output.clearPlayer();
    harness.controllers.value = newController;
    await tester.idle();
    harness.output.clearPlayer();
    await tester.pump();
    expect(harness.output.frameReady.value, isFalse);
    expect(newPlayer.hasWidthListener, isFalse);
  });

  for (final playing in [true, false]) {
    testWidgets('surface leaves background playback and foreground intent to '
        'its session (playing=$playing)', (tester) async {
      final player = _Player();
      final controller = _Controller(player, 44);
      final harness = _Harness();
      addTearDown(() async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox());
        harness.output.dispose();
        controller.dispose();
        await player.dispose();
      });
      harness.controllers.value = controller;
      await tester.pumpWidget(harness.build());
      player.state = player.state.copyWith(playing: playing);
      // No pump between hidden/paused: Android can suspend Flutter frames while
      // the outgoing video surface is still observing the old native player.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(player.pauses, 0);
      expect(player.state.playing, playing);

      // A pause requested by the session while backgrounded must stay paused.
      await player.pause();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(player.state.playing, isFalse);
      expect(player.plays, 0);
    });
  }

  for (final dimensionsReadyBeforeSwap in [true, false]) {
    testWidgets('replacement displays its texture when dimensions are ready '
        '${dimensionsReadyBeforeSwap ? 'before' : 'after'} the swap', (
      tester,
    ) async {
      final oldPlayer = _Player();
      final newPlayer = _Player();
      final oldController = _Controller(oldPlayer, 11);
      final newController = _Controller(newPlayer, 22);
      final harness = _Harness();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        harness.output.dispose();
        oldController.dispose();
        newController.dispose();
        await oldPlayer.dispose();
        await newPlayer.dispose();
      });

      harness.controllers.value = oldController;
      await tester.pumpWidget(harness.build());
      expect(find.byType(Texture), findsNothing);

      if (dimensionsReadyBeforeSwap) {
        newPlayer.publishDimensions(1920, 1080);
      }
      // A failed open can clear and replace the controller between frames.
      // Flutter may never build the intervening null value.
      harness.output.clearPlayer();
      harness.controllers.value = newController;
      await tester.pump();

      if (!dimensionsReadyBeforeSwap) {
        expect(find.byType(Texture), findsNothing);
        newPlayer.publishDimensions(1920, 1080);
        // Deliver the asynchronous size events, then paint their setState.
        await tester.pump();
        await tester.pump();
      }
      expect(find.byType(Texture), findsOneWidget);
      expect(tester.widget<Texture>(find.byType(Texture)).textureId, 22);
      expect(oldPlayer.hasWidthListener, isFalse);
      expect(oldPlayer.hasHeightListener, isFalse);
      expect(newPlayer.hasWidthListener, isTrue);
      expect(newPlayer.hasHeightListener, isTrue);

      // Late events from the old decoder must not hide the new video.
      oldPlayer.publishDimensions(0, 0);
      await tester.pump();
      await tester.pump();
      expect(tester.widget<Texture>(find.byType(Texture)).textureId, 22);
    });
  }

  testWidgets('rebuilding the same controller preserves video state', (
    tester,
  ) async {
    final player = _Player()..publishDimensions(1920, 1080);
    final controller = _Controller(player, 33);
    final harness = _Harness();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      harness.output.dispose();
      controller.dispose();
      await player.dispose();
    });
    harness.controllers.value = controller;
    await tester.pumpWidget(harness.build());
    final state = tester.state(find.byType(mkv.Video));

    await tester.pumpWidget(harness.build());
    expect(identical(tester.state(find.byType(mkv.Video)), state), isTrue);
    expect(tester.widget<Texture>(find.byType(Texture)).textureId, 33);
  });
}
