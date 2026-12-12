import 'package:flutter/widgets.dart';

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
    required super.child,
  });

  final bool enabled;
  final int safeInsetPercent;
  final bool economy;
  final VoidCallback? chooseMode;
  final bool Function()? offerMode;
  final bool showModeShortcut;
  final bool televisionDisplay;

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
      showModeShortcut != oldWidget.showModeShortcut ||
      televisionDisplay != oldWidget.televisionDisplay ||
      chooseMode != oldWidget.chooseMode ||
      offerMode != oldWidget.offerMode;
}
