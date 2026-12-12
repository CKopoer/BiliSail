import 'package:material_ui/material_ui.dart';

import '../../core/platform/window_size_policy.dart';

abstract final class PageTabStyle {
  static const barHeight = 58.0;
  static const integratedBarHeight = 52.0;
  static const iconSize = 16.0;
  static const iconGap = 5.0;

  static ButtonStyle buttonStyle(
    BuildContext context, {
    double fontSize = 16,
  }) => TextButton.styleFrom(
    minimumSize: const Size(48, 42),
    padding: const EdgeInsets.symmetric(horizontal: 7),
    textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
      fontSize: fontSize,
      fontWeight: FontWeight.w500,
      height: 20 / fontSize,
    ),
  );

  static ButtonStyle integratedButtonStyle(BuildContext context) {
    final mobile = WindowSizePolicy.isMobile(Theme.of(context).platform);
    final width =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    return buttonStyle(context, fontSize: 14).copyWith(
      minimumSize: WidgetStatePropertyAll(Size(48, mobile ? 44 : 34)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: width < 900 ? 9 : 15),
      ),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
    );
  }

  static Widget label(String text, {IconData? icon}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (icon != null) ...[
        Icon(icon, size: iconSize),
        const SizedBox(width: iconGap),
      ],
      Text(text),
    ],
  );
}
