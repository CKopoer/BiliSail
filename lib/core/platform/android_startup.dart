import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../logging/core_diagnostic_log.dart';

/// audio_service can launch Dart without a window or Activity plugins. Bootstrap
/// as soon as the Activity supplies a lifecycle signal or window dimensions.
/// Neither window focus nor a reply from SystemChrome is required to proceed.
Future<void> prepareAndroidStartup(
  WidgetsBinding binding,
  CoreDiagnosticLog? log,
) {
  final observer = _AndroidStartup(binding, log);
  binding.addObserver(observer);
  observer.check();
  if (!observer.attached.isCompleted) {
    log?.startupStage(StartupStage.waitingForActivity);
  }
  return observer.attached.future;
}

final class _AndroidStartup with WidgetsBindingObserver {
  _AndroidStartup(this.binding, this.log);

  final WidgetsBinding binding;
  final CoreDiagnosticLog? log;
  final attached = Completer<void>();

  @override
  void didChangeMetrics() => check();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => check();

  void check() {
    final state = binding.lifecycleState;
    if (!attached.isCompleted &&
        ((state != null && state != AppLifecycleState.detached) ||
            binding.platformDispatcher.implicitView?.physicalSize.isEmpty ==
                false)) {
      log?.startupStage(StartupStage.activityAvailable, lifecycle: state);
      attached.complete();
    }
    if (state == AppLifecycleState.resumed) {
      // Apply only once. Later resumes must preserve player fullscreen.
      binding.removeObserver(this);
      unawaited(_applySystemUi());
    }
  }

  Future<void> _applySystemUi() async {
    log?.startupStage(StartupStage.systemUiRequested);
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)
          .timeout(const Duration(seconds: 2));
      log?.startupStage(StartupStage.systemUiApplied);
    } on TimeoutException {
      log?.startupStage(StartupStage.systemUiTimeout);
    } on PlatformException {
      log?.startupStage(StartupStage.systemUiFailed);
    } on MissingPluginException {
      log?.startupStage(StartupStage.systemUiFailed);
    }
  }
}
