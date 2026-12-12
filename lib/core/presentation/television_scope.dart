import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

import '../logging/core_diagnostic_log.dart';

/// Effective UI policy. Device identity and persisted preferences stay separate.
class TelevisionScope extends InheritedWidget {
  const TelevisionScope({
    super.key,
    required this.enabled,
    required this.safeInsetPercent,
    required this.economy,
    required this.chooseMode,
    required this.offerMode,
    this.showModeShortcut = false,
    this.televisionDisplay = false,
    this.abis = const [],
    this.diagnostics,
    required super.child,
  });

  final bool enabled;
  final int safeInsetPercent;
  final bool economy;
  final VoidCallback? chooseMode;
  final bool Function()? offerMode;
  final bool showModeShortcut;
  final bool televisionDisplay;
  final List<String> abis;
  final CoreDiagnosticLog? diagnostics;

  /// Zero uses the renderer's normal limit. Never persist this temporary cap.
  int danmakuLimit(int requested) =>
      enabled && economy ? economyDanmakuLimit(requested) : requested;

  static int economyDanmakuLimit(int requested) =>
      requested == 0 || requested > 30 ? 30 : requested;

  static TelevisionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TelevisionScope>();

  static bool active(BuildContext context) =>
      maybeOf(context)?.enabled ?? false;

  static EdgeInsets safeInsets(BuildContext context) {
    final scope = maybeOf(context);
    if (scope == null || !scope.enabled) return EdgeInsets.zero;
    final size = MediaQuery.sizeOf(context);
    final scale = scope.safeInsetPercent / 100;
    return EdgeInsets.symmetric(
      horizontal: size.width * scale,
      vertical: size.height * scale,
    );
  }

  @override
  bool updateShouldNotify(TelevisionScope oldWidget) =>
      enabled != oldWidget.enabled ||
      safeInsetPercent != oldWidget.safeInsetPercent ||
      economy != oldWidget.economy ||
      diagnostics != oldWidget.diagnostics ||
      showModeShortcut != oldWidget.showModeShortcut ||
      televisionDisplay != oldWidget.televisionDisplay ||
      !listEquals(abis, oldWidget.abis) ||
      chooseMode != oldWidget.chooseMode ||
      offerMode != oldWidget.offerMode;
}
