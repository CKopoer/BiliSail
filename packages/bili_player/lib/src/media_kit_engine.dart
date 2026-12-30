import 'dart:io';

import 'package:media_kit/media_kit.dart' as mk;

import 'media_kit_backend.dart';
import 'android_dolby_backend.dart';
import 'media_kit_video_output.dart';
import 'native_video_frame_queue.dart';
import 'player_diagnostics.dart';
import 'player_contract.dart';
import 'shared_player_engine.dart';

/// Call at application startup before creating an engine.
void initializePlayerBackend() => mk.MediaKit.ensureInitialized();

/// Explicit comparison paths. The mpv trial now matches normal layered HDR.
enum AndroidHdrExperiment { mpv, media3, gpuNext }

/// Fixed mpv entrypoint. Playback decisions live in SharedPlayerEngine.
final class MediaKitEngine extends SharedPlayerEngine {
  static int _nextDiagnosticId = 0;
  factory MediaKitEngine({
    void Function(PlayerDiagnosticEvent)? onDiagnostic,
    bool? experimentalVideoFrameQueue,
    bool? experimentalAndroidViewport,
    VideoDimensions? androidBenchmarkSize,
    AndroidHdrExperiment? experimentalAndroidHdr,
    int? experimentalAudioAutosync,
  }) {
    if (experimentalAudioAutosync != null &&
        experimentalAudioAutosync != 0 &&
        experimentalAudioAutosync != 30) {
      throw ArgumentError.value(
        experimentalAudioAutosync,
        'experimentalAudioAutosync',
      );
    }
    final queue = resolveVideoFrameQueueEnabled(
      isAndroid: Platform.isAndroid,
      enabledOverride: experimentalVideoFrameQueue,
    );
    late final MediaKitEngine engine;
    void report(PlayerDiagnosticEvent event) {
      onDiagnostic?.call(
        event.withContext(
          playerId: engine.diagnosticId,
          diagnostics: event.kind == PlayerDiagnosticKind.openStarted
              ? null
              : engine.inspectDiagnostics(),
          readinessStage: event.kind == PlayerDiagnosticKind.openStarted
              ? null
              : engine._native?.readinessStage,
          sourceKind: event.kind == PlayerDiagnosticKind.openStarted
              ? null
              : engine._native?.diagnosticSourceKind,
        ),
      );
      if (event.kind == PlayerDiagnosticKind.openReady) {
        engine._native?.captureReadyDiagnostics();
      }
    }

    MediaKitBackend createMpv() => MediaKitBackend(
      snapshot: () => engine.currentSnapshot,
      onDiagnostic: onDiagnostic == null ? null : report,
      experimentalVideoFrameQueue: queue,
      experimentalAndroidViewport: experimentalAndroidViewport,
      androidBenchmarkSize: androidBenchmarkSize,
      experimentalAudioAutosync: experimentalAudioAutosync,
    );
    engine = MediaKitEngine._(
      diagnosticId: ++_nextDiagnosticId,
      createSourceBackend: !Platform.isAndroid
          ? null
          : (plan, operation) async {
              if (experimentalAndroidHdr == AndroidHdrExperiment.media3 &&
                  plan.canProbeAndroidHdr) {
                return AndroidDolbyBackend.tryOpen(
                  plan,
                  operation,
                  directHdr: true,
                );
              }
              if ((experimentalAndroidHdr == null ||
                      experimentalAndroidHdr == AndroidHdrExperiment.mpv) &&
                  plan.canDirectAndroidHdr) {
                return createMpv().tryDirectHdr(plan, operation);
              }
              return AndroidDolbyBackend.tryOpen(plan, operation);
            },
      idleVideoOutput: MediaKitVideoOutput(
        limitAndroidOutputToViewport: experimentalAndroidViewport,
      ),
      createBackend: createMpv,
      onDiagnostic: onDiagnostic == null ? null : report,
      experimentalVideoFrameQueue: queue,
      experimentalAudioAutosync: experimentalAudioAutosync,
    );
    return engine;
  }
  MediaKitEngine._({
    required this.diagnosticId,
    required super.createBackend,
    required super.createSourceBackend,
    super.onDiagnostic,
    required this.experimentalVideoFrameQueue,
    this.experimentalAudioAutosync,
    required MediaKitVideoOutput idleVideoOutput,
  }) : _idleOutput = idleVideoOutput,
       super(
         initialVideoOutput: idleVideoOutput,
         schemes: {'http', 'https', 'file', if (Platform.isAndroid) 'content'},
       );

  final int diagnosticId;
  final bool experimentalVideoFrameQueue;
  final int? experimentalAudioAutosync;
  final MediaKitVideoOutput _idleOutput;
  Future<void>? _idleDisposal;
  MediaKitBackend? get _native => switch (activeBackend) {
    MediaKitBackend backend => backend,
    _ => null,
  };
  bool get videoFrameQueueActive => _native?.videoFrameQueueActive ?? false;
  double get appliedAudioGainDb => _native?.appliedAudioGainDb ?? 0;
  ({int? width, int? height})? get debugRequestedVideoViewport =>
      _native?.debugRequestedVideoViewport ??
      _idleOutput.debugRequestedViewport;
  @override
  Future<void> dispose() =>
      _idleDisposal ??= super.dispose().whenComplete(_idleOutput.dispose);
  PlayerDiagnostics inspectDiagnostics() =>
      _native?.inspectDiagnostics() ??
      (activeBackend is AndroidDolbyBackend
          ? (activeBackend as AndroidDolbyBackend).diagnostics
          : null) ??
      PlayerDiagnostics(
        generation: currentSnapshot.generation,
        position: currentSnapshot.position,
        hasDecodedVideo: false,
        hasDecodedAudio: false,
      );
  Future<String?> inspectHardwareDecoder() async =>
      _native?.inspectHardwareDecoder();
  Future<Map<String, Object?>> inspectNativeOutputConfiguration() async {
    if (activeBackend case AndroidDolbyBackend backend) {
      return {'layeredSurface': backend.hasLayeredSurface};
    }
    return await _native?.inspectNativeOutputConfiguration() ?? const {};
  }

  Future<
    ({
      double? avsyncSeconds,
      int? frameDrops,
      int? decoderDrops,
      double? nativeRate,
      double? audioPositionSeconds,
      double? videoPositionSeconds,
    })
  >
  inspectNativePlaybackTiming({bool includeRateClocks = false}) async =>
      await _native?.inspectNativePlaybackTiming(
        includeRateClocks: includeRateClocks,
      ) ??
      (
        avsyncSeconds: null,
        frameDrops: null,
        decoderDrops: null,
        nativeRate: null,
        audioPositionSeconds: null,
        videoPositionSeconds: null,
      );
}
