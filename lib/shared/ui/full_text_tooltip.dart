import 'package:material_ui/material_ui.dart';

/// Controls repeated text only. Actions and status hints use regular tooltips.
final class FullTextTooltipScope extends InheritedWidget {
  const FullTextTooltipScope({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  static bool enabledOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<FullTextTooltipScope>()
          ?.enabled ??
      true;

  @override
  bool updateShouldNotify(FullTextTooltipScope oldWidget) =>
      enabled != oldWidget.enabled;
}

final class FullTextTooltip extends StatelessWidget {
  const FullTextTooltip({
    super.key,
    required this.message,
    required this.child,
    this.excludeFromSemantics = false,
  });

  final String message;
  final Widget child;
  final bool excludeFromSemantics;

  @override
  Widget build(BuildContext context) => FullTextTooltipScope.enabledOf(context)
      ? Tooltip(
          message: message,
          excludeFromSemantics: excludeFromSemantics,
          child: child,
        )
      : child;
}
