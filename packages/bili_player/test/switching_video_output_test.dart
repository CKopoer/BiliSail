import 'dart:async';
import 'dart:ui' as ui;

import 'package:bili_player/bili_player.dart';
import 'package:bili_player/src/switching_video_output.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Output implements FlutterVideoOutput, VideoFrameReadiness {
  _Output(this.color);
  final Color color;
  final ready = ValueNotifier(true);
  @override
  ValueListenable<bool> get frameReady => ready;
  @override
  void attach(Object owner) {}
  @override
  void detach(Object owner) {}
  @override
  void updateViewport(
    Object owner, {
    required double logicalWidth,
    required double logicalHeight,
    required double devicePixelRatio,
  }) {}
  @override
  Widget buildVideoSurface() => ColoredBox(color: color);
}

final class _PipOutput extends _Output implements PictureInPictureOutput {
  _PipOutput(this.id) : super(const Color(0xff000000));
  final int id;
  final readyForPip = Completer<void>();
  int requests = 0;
  @override
  Future<void> preparePictureInPicture() {
    requests++;
    return readyForPip.future;
  }

  @override
  int? get pictureInPictureHandle => readyForPip.isCompleted ? id : null;
}

final class _ExportOutput extends _Output implements VideoFrameExporter {
  _ExportOutput() : super(const Color(0xFF000000));
  final result = Completer<Uint8List?>();
  @override
  ValueListenable<bool> get canExportFrame => ready;
  @override
  Future<Uint8List?> exportFrame() => result.future;
}

void main() {
  test('preparing PiP cannot expose a handle from an old source', () async {
    final first = _PipOutput(1);
    final second = _PipOutput(2);
    final child = SwitchingVideoOutput()..bind(first);
    final output = SwitchingVideoOutput()..bind(child);
    addTearDown(child.dispose);
    addTearDown(output.dispose);
    final request = output.preparePictureInPicture();
    expect(first.requests, 1);
    child.bind(second);
    first.readyForPip.complete();
    await request;
    expect(output.pictureInPictureHandle, isNull);
    expect(second.requests, 0);
    final next = output.preparePictureInPicture();
    second.readyForPip.complete();
    await next;
    expect(second.requests, 1);
    expect(output.pictureInPictureHandle, 2);
  });

  test(
    'nested outputs export only the current binding and never a late frame',
    () async {
      final first = _ExportOutput();
      final second = _ExportOutput()..ready.value = false;
      final child = SwitchingVideoOutput()..bind(first);
      final output = SwitchingVideoOutput()..bind(child);
      expect(output.canExportFrame.value, isTrue);
      final pending = output.exportFrame();
      child.bind(second);
      expect(output.canExportFrame.value, isFalse);
      expect(await output.exportFrame(), isNull);
      first.result.complete(Uint8List.fromList([1]));
      expect(await pending, isNull);
      second.ready.value = true;
      expect(output.canExportFrame.value, isTrue);
      second.result.complete(Uint8List.fromList([2]));
      expect(await output.exportFrame(), [2]);
      child.bind(_Output(const Color(0xffffffff)));
      expect(output.canExportFrame.value, isFalse);
      output.dispose();
      child.dispose();
    },
  );
  testWidgets('only the current surface can request a system HDR change', (
    tester,
  ) async {
    final first = _HdrOutput();
    final second = _HdrOutput();
    final output = SwitchingVideoOutput()..bind(first);
    await tester.pumpWidget(VideoSurface.output(output: output));
    expect(first.enabled, isFalse);
    await tester.pumpWidget(
      VideoSurface.output(output: output, autoSwitchSystemHdr: true),
    );
    expect(first.enabled, isTrue);
    output.bind(second);
    expect(first.enabled, isFalse);
    expect(second.enabled, isTrue);
    final previous = second.currentOwner;
    await tester.pumpWidget(
      VideoSurface.output(key: const ValueKey('inline'), output: output),
    );
    output.setAutoSwitchSystemHdr(previous, true);
    expect(second.enabled, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    output.dispose();
  });

  testWidgets(
    'native plane pixels bridge a replacement without capturing the Flutter hole',
    (tester) async {
      final picture = ui.PictureRecorder();
      ui.Canvas(picture).drawColor(const Color(0xffabcdef), ui.BlendMode.src);
      final recording = picture.endRecording();
      final image = recording.toImageSync(2, 2);
      recording.dispose();
      final output = SwitchingVideoOutput()..bind(_NativeOutput(image));
      await tester.pumpWidget(VideoSurface.output(output: output));
      await tester.runAsync(output.retainFrame);
      output.bind(null);
      await tester.pump();
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, same(image));
      await tester.pumpWidget(const SizedBox.shrink());
      output.dispose();
      await tester.pump();
      expect(image.debugDisposed, true);
    },
  );
  testWidgets(
    'runtime replacement shares retained pixels through child disposal',
    (tester) async {
      final child = SwitchingVideoOutput()
        ..bind(_Output(const Color(0xFF123456)));
      final output = SwitchingVideoOutput()..bind(child);
      await tester.pumpWidget(VideoSurface.output(output: output));
      await tester.runAsync(child.retainFrame);
      await tester.pump();
      final original = tester.widget<RawImage>(find.byType(RawImage)).image!;
      await tester.runAsync(output.retainFrame);
      output.bind(null);
      child.dispose();
      await tester.pump();
      final retained = tester.widget<RawImage>(find.byType(RawImage)).image!;
      expect(original.debugDisposed, true);
      final pixels = await tester.runAsync(() => retained.toByteData());
      expect(pixels!.getUint8(0), 0x12);
      expect(pixels.getUint8(1), 0x34);
      expect(pixels.getUint8(2), 0x56);
      await tester.pumpWidget(const SizedBox.shrink());
      output.dispose();
      await tester.pump();
      expect(retained.debugDisposed, true);
    },
  );
  testWidgets(
    'retained pixels cover an absent output and an unready replacement',
    (tester) async {
      final output = SwitchingVideoOutput()
        ..bind(_Output(const Color(0xFF123456)));
      await tester.pumpWidget(VideoSurface.output(output: output));
      await tester.runAsync(output.retainFrame);
      await tester.pump();
      final image = tester.widget<RawImage>(find.byType(RawImage)).image!;
      final bytes = await tester.runAsync(() => image.toByteData());
      expect(bytes!.getUint8(0), 0x12);
      expect(bytes.getUint8(1), 0x34);
      expect(bytes.getUint8(2), 0x56);
      expect(image.width * image.height, lessThanOrEqualTo(1920 * 1080));
      output.bind(null);
      await tester.pump();
      expect(output.frameReady.value, true);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, same(image));
      final replacement = _Output(const Color(0xFFFF0000))..ready.value = false;
      output.bind(replacement);
      await tester.pump();
      await tester.runAsync(output.retainFrame);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, same(image));
      replacement.ready.value = true;
      await tester.pump();
      // A video frame alone cannot expose a replacement whose audio is pending.
      expect(find.byType(RawImage), findsOneWidget);
      output.clearRetainedFrame();
      await tester.pump();
      expect(find.byType(RawImage), findsNothing);
      expect(image.debugDisposed, true);
      await tester.pumpWidget(const SizedBox.shrink());
      output.dispose();
    },
  );

  testWidgets('clearing or disposing retires a pending frame capture', (
    tester,
  ) async {
    for (final dispose in [false, true]) {
      final output = SwitchingVideoOutput()
        ..bind(_Output(const Color(0xFF123456)));
      await tester.pumpWidget(VideoSurface.output(output: output));
      await tester.runAsync(() async {
        final capturing = output.retainFrame();
        if (dispose) {
          output.dispose();
        } else {
          output.clearRetainedFrame();
        }
        await capturing;
      });
      await tester.pump();
      expect(find.byType(RawImage), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      if (!dispose) output.dispose();
    }
  });
}

final class _HdrOutput extends _Output implements SystemHdrOutput {
  _HdrOutput() : super(const Color(0xff000000));
  bool enabled = false;
  late Object currentOwner;
  @override
  void setAutoSwitchSystemHdr(Object owner, bool enabled) {
    currentOwner = owner;
    this.enabled = enabled;
  }

  @override
  void detach(Object owner) => enabled = false;
}

final class _NativeOutput extends _Output implements NativeVideoFrameCapture {
  _NativeOutput(this.image) : super(const Color(0xff000000));
  final ui.Image image;
  @override
  Future<ui.Image?> captureNativeFrame() async => image;
}
