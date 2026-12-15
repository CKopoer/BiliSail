import 'package:bili_player/bili_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Supplies test pixels without adding presentation methods to PlayerEngine.
final class FakeVideoOutput
    implements FlutterVideoOutput, VideoFrameReadiness, VideoFrameExporter {
  FakeVideoOutput(
    this.build, {
    this.export,
    this.frameReady = const AlwaysStoppedAnimation(true),
  });
  final Widget Function() build;
  final Future<Uint8List?> Function()? export;
  @override
  ValueListenable<bool> get canExportFrame =>
      export == null ? const AlwaysStoppedAnimation(false) : frameReady;
  @override
  Future<Uint8List?> exportFrame() async => export?.call();

  @override
  final ValueListenable<bool> frameReady;

  @override
  Widget buildVideoSurface() => build();

  @override
  void attach(Object owner) {}

  @override
  void updateViewport(
    Object owner, {
    required double logicalWidth,
    required double logicalHeight,
    required double devicePixelRatio,
  }) {}

  @override
  void detach(Object owner) {}
}
