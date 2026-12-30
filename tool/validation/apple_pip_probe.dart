import 'dart:async';
import 'dart:io';

import 'package:bili_player/bili_player.dart';
import 'package:bilisail/core/platform/picture_in_picture_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'apple_layered_playback.dart';

/// Exercise the shipping plugin and real decoded samples on the simulator.
/// A simulator without a PiP compositor must still render AVFoundation frames.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  reportAppleOutputErrors();
  initializePlayerBackend();
  final engine = MediaKitEngine();
  final pip = PictureInPictureService.instance;
  final snapshots = ValueNotifier(engine.currentSnapshot);
  final subscription = engine.snapshots.listen((s) => snapshots.value = s);
  var passed = false;
  try {
    runApp(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 320,
            height: 180,
            child: VideoSurface(engine: engine),
          ),
        ),
      ),
    );
    await WidgetsBinding.instance.endOfFrame;
    await checkAppleHost(
      WidgetsBinding.instance.platformDispatcher.views.single.viewId,
    );
    final track = MediaTrack(
      uri: Uri.parse('http://127.0.0.1:18085/dash/video.mp4'),
      requestPolicy: MediaRequestPolicy(
        headers: const {'Referer': 'https://fixture.example/'},
      ),
    );
    await engine.open(
      ProgressiveSource(track),
      const OpenOptions(
        play: true,
        nativeVideoOutput: NativeVideoOutputMode.layered,
      ),
    );
    final beforeHandoff = await engine.inspectNativeOutputConfiguration();
    stdout.writeln('APPLE_PIP before=$beforeHandoff');
    if (beforeHandoff['layeredSurface'] != true) {
      throw StateError('Expected a native plane before system PiP');
    }
    final output = engine.videoOutput as PictureInPictureOutput;
    await output.preparePictureInPicture();
    stdout.writeln(
      'APPLE_PIP after=${await engine.inspectNativeOutputConfiguration()}',
    );
    final handle = output.pictureInPictureHandle;
    if (handle == null) throw StateError('Missing native output');
    final supported = await pip.isSupported();
    const channel = MethodChannel('bilisail/picture_in_picture');
    final rendered = await channel
        .invokeMethod<bool>('probe', {
          'request': -1,
          'handle': handle,
          'playing': true,
          'rate': 1.0,
          'duration': 12000,
        })
        .timeout(const Duration(seconds: 8));
    if (rendered != true) throw StateError('AVSampleBufferDisplayLayer failed');
    stdout.writeln('APPLE_PIP frames rendered, system supported=$supported');
    if (supported) {
      final started = await pip.enter(
        16 / 9,
        playback: PictureInPicturePlayback(
          snapshots: snapshots,
          handle: handle,
          live: false,
          setPlaying: (play) => play ? engine.play() : engine.pause(),
          seek: engine.seek,
          restore: () async => true,
          close: () {},
          isCurrent: () => true,
        ),
      );
      if (!started) throw StateError('AVKit did not confirm start');
      stdout.writeln('APPLE_PIP AVKit started');
      pip.stop();
    }
    final before = engine.currentSnapshot.position;
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (engine.currentSnapshot.position <= before) {
      throw StateError('Inline playback stopped after PiP');
    }
    passed = true;
  } catch (error, stack) {
    stderr.writeln('APPLE_PIP $error\n$stack');
  } finally {
    pip.stop();
    await subscription.cancel();
    snapshots.dispose();
    runApp(const SizedBox.shrink());
    await WidgetsBinding.instance.endOfFrame;
    await engine.dispose();
  }
  if (passed) stdout.writeln('APPLE_PIP_PASSED');
  exit(passed ? 0 : 1);
}
