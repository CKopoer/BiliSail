import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/app_failure.dart';
import '../input/shortcut_dispatcher.dart';
import 'diagnostic_log_writer.dart';

enum CoreDiagnosticEvent {
  startup,
  ready,
  shutdown,
  bootstrapFailure,
  frameworkError,
  unhandledError,
  requestFinished,
  sessionChanged,
  downloadState,
  downloadMediaScan,
  downloadPhotosExport,
  logExported,
  logExportFailed,
}

enum CoreDiagnosticOutcome { success, cancelled, failed }

enum StartupStage {
  bindingReady,
  waitingForActivity,
  activityAvailable,
  systemUiRequested,
  systemUiApplied,
  systemUiTimeout,
  systemUiFailed,
  dependenciesStarted,
  databaseReady,
  deviceChecked,
  mediaControlsStarted,
  mediaControlsFinished,
  downloadsStarted,
  dependenciesReady,
  frameDeferred,
  settingsTimeout,
  settingsRetry,
  frameAllowed,
  firstFrameRasterized,
}

enum InterfaceOrigin { automatic, manual, preview }

enum InputRegion { editor, modal, playback, control, workspace }

/// No exception messages, URLs, headers, user content or account identifiers.
final class CoreDiagnosticLog {
  CoreDiagnosticLog(Directory directory, {int maxBytes = 256 * 1024})
    : _writer = DiagnosticLogWriter(
        directory,
        DiagnosticLogChannel.core,
        maxBytes: maxBytes,
      );

  final DiagnosticLogWriter _writer;
  final _startupClock = Stopwatch()..start();
  Object? _lastProfile;
  Object? _lastInput;
  final _inputInterval = Stopwatch();

  void startupStage(
    StartupStage stage, {
    AppLifecycleState? lifecycle,
    bool? settingsPending,
    bool? setupPending,
  }) {
    _writer.record({
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': 'startupStage',
      'stage': stage.name,
      'elapsedMs': _startupClock.elapsedMilliseconds,
      'lifecycle': ?lifecycle?.name,
      'settingsPending': ?settingsPending,
      'setupPending': ?setupPending,
    });
  }

  void interfaceProfile({
    required InterfaceOrigin origin,
    required bool television,
    required bool economy,
    required bool memoryPressure,
    required int? api,
    required bool? lowRam,
    required Iterable<String> abis,
  }) {
    const supported = {'armeabi-v7a', 'arm64-v8a', 'x86_64', 'x86'};
    final abi = abis.where(supported.contains).toSet().join(',');
    final profile = (
      origin,
      television,
      economy,
      memoryPressure,
      api,
      lowRam,
      abi,
    );
    if (profile == _lastProfile) return;
    _lastProfile = profile;
    _writer.record({
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': 'androidInterface',
      'origin': origin.name,
      'television': television,
      'economy': economy,
      'memoryPressure': memoryPressure,
      'api': ?api,
      'lowRam': ?lowRam,
      if (abi.isNotEmpty) 'abis': abi,
    });
  }

  // Never capture the key, command, focus label, route name or form contents.
  void televisionInput(
    InputRegion region,
    DispatchReason reason,
    bool claimed,
  ) {
    final sample = (region, reason, claimed);
    if (sample == _lastInput ||
        (_inputInterval.isRunning &&
            _inputInterval.elapsedMilliseconds < 250)) {
      return;
    }
    _inputInterval
      ..reset()
      ..start();
    _lastInput = sample;
    _writer.record({
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': 'televisionInput',
      'region': region.name,
      'reason': reason.name,
      'layer': claimed ? 'dispatcher' : 'local',
    }, lowPriority: true);
  }

  Directory get directory => _writer.directory;

  static Future<CoreDiagnosticLog?> create() async {
    try {
      final root = await getApplicationSupportDirectory();
      final log = CoreDiagnosticLog(Directory(p.join(root.path, 'logs')));
      await log._writer.initialize();
      return log;
    } on FileSystemException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  // Only aggregate counters. Never log talker IDs, message text or targets.
  void messageSessionPage(int rows, int folds, int skipped, int skippedUnread) {
    _writer.record({
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': 'messageSessionPage',
      'rows': rows,
      'folds': folds,
      'skipped': skipped,
      'skippedUnread': skippedUnread,
    }, lowPriority: true);
  }

  void messageUnread({
    required int total,
    required bool home,
    required int private,
    required bool pendingBreakdown,
    required int replies,
    required int mentions,
    required int likes,
    required int system,
  }) {
    _writer.record({
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': 'messageUnread',
      'total': total,
      'home': home,
      'private': private,
      'pendingBreakdown': pendingBreakdown,
      'replies': replies,
      'mentions': mentions,
      'likes': likes,
      'system': system,
    }, lowPriority: true);
  }

  void record(
    CoreDiagnosticEvent event, {
    Object? error,
    StackTrace? stack,
    Duration? elapsed,
    CoreDiagnosticOutcome? outcome,
    int? active,
    int? queued,
    int? failed,
    String? mediaFormat,
    String? mediaScanResult,
  }) {
    _writer.record({
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': event.name,
      'outcome': ?outcome?.name,
      'elapsedMs': ?elapsed?.inMilliseconds,
      'active': ?active,
      'queued': ?queued,
      'failed': ?failed,
      'mediaFormat': ?mediaFormat,
      'mediaScanResult': ?mediaScanResult,
      if (error != null) 'errorType': _safeType(error),
      if (error is AppFailure) 'failure': error.kind.name,
      if (stack != null) 'stack': _safeStack(stack),
    });
  }

  static String _safeType(Object error) {
    final type = error.runtimeType.toString();
    return RegExp(r'^[A-Za-z_][A-Za-z0-9_<>?, ]{0,95}$').hasMatch(type)
        ? type
        : 'Error';
  }

  static List<String> _safeStack(StackTrace stack) {
    // Retain package/Dart locations only, never local paths or raw frame text.
    final pattern = RegExp(
      r'\((package:[a-zA-Z0-9_]+/[a-zA-Z0-9_./-]+\.dart|dart:[a-zA-Z0-9_./-]+):(\d+)(?::(\d+))?\)$',
    );
    return [
      for (final line in stack.toString().split('\n').take(64))
        if (pattern.firstMatch(line.trim()) case final match?)
          '${match.group(1)}:${match.group(2)}:${match.group(3) ?? '0'}',
    ].take(16).toList();
  }

  Future<void> flush() => _writer.flush();
  Future<void> close() => _writer.close();
}
