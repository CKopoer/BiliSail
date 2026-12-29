import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/logging/core_diagnostic_log.dart';
import '../features/settings/application/settings_controller.dart';
import '../features/settings/presentation/log_export_button.dart';
import '../shared/ui/app_notice.dart';

/// Keep the workspace unmounted until saved preferences and onboarding are
/// resolved. A slow read may reveal recovery controls, never a default feed.
class StartupWait extends ConsumerStatefulWidget {
  const StartupWait({
    super.key,
    required this.log,
    required this.settingsPending,
    required this.setupPending,
  });

  final CoreDiagnosticLog? log;
  final bool settingsPending;
  final bool setupPending;

  @override
  ConsumerState<StartupWait> createState() => _StartupWaitState();
}

class _StartupWaitState extends ConsumerState<StartupWait> {
  Timer? _timer;
  bool _released = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.deferFirstFrame();
    _record(StartupStage.frameDeferred);
    _startTimer();
  }

  void _record(StartupStage stage) => widget.log?.startupStage(
    stage,
    settingsPending: widget.settingsPending,
    setupPending: widget.setupPending,
  );

  void _startTimer() {
    _timer = Timer(const Duration(seconds: 5), () {
      _record(StartupStage.settingsTimeout);
      setState(() => _timer = null);
      _release();
    });
  }

  void _release() {
    if (_released) return;
    _released = true;
    widget.log?.startupStage(StartupStage.frameAllowed);
    // Disposal happens during frame finalization. Schedule the warm-up frame
    // after that frame so it cannot be lost to the in-progress draw.
    scheduleMicrotask(WidgetsBinding.instance.allowFirstFrame);
  }

  void _retry() {
    if (_timer != null) return;
    _record(StartupStage.settingsRetry);
    setState(_startTimer);
    if (widget.settingsPending) ref.invalidate(settingsControllerProvider);
    if (widget.setupPending) ref.invalidate(quickSetupStartupProvider);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_released) return const SizedBox.shrink();
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      builder: AppNoticeHost.builder,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('正在读取本地设置，完成后将自动进入应用。'),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton(
                        autofocus: true,
                        onPressed: _timer == null ? _retry : null,
                        child: Text(_timer == null ? '重试' : '正在重试…'),
                      ),
                      const LogExportButton(),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
