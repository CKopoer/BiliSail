import 'package:material_ui/material_ui.dart';

import '../../core/platform/window_size_policy.dart';
import '../../features/settings/domain/app_settings.dart';

abstract final class BiliTheme {
  static const accent = Color(0xFFD94B68);
  static const canvas = Colors.white;
  static const ink = Color(0xFF18191C);
  static const darkAccent = Color(0xFFEF8399);
  static const amoledInputBorder = Color(0xFF707070);
  static const amoledWorkspace = Color(0xFF080808);

  static const lightSurfaces = (
    scaffold: Color(0xFFEDF3F9),
    surface: canvas,
    panel: Color(0xFFF2F6FA),
    high: Color(0xFFEAF1F7),
    highest: Color(0xFFE3EDF5),
    border: Color(0xFFE1E9F1),
  );
  static const darkSurfaces = (
    scaffold: Color(0xFF141D27),
    surface: Color(0xFF1C2530),
    panel: Color(0xFF232F3D),
    high: Color(0xFF2C3948),
    highest: Color(0xFF334252),
    border: Color(0xFF384657),
  );
  static const amoledSurfaces = (
    scaffold: Colors.black,
    surface: Colors.black,
    panel: Color(0xFF0A0A0A),
    high: Color(0xFF141414),
    highest: Color(0xFF1E1E1E),
    border: Color(0xFF262626),
  );

  // The desktop content panel sits one shade above the black window frame.
  static Color workspaceSurface(ThemeData theme) =>
      WindowSizePolicy.isMobile(theme.platform)
      ? theme.colorScheme.surface
      : theme.colorScheme.surfaceContainerLowest;

  static ThemeData light({
    AppFontPreference font = AppSettings.defaultFont,
    String systemFontFamily = '',
  }) => _build(Brightness.light, font, systemFontFamily);
  static ThemeData dark({
    bool pureBlack = false,
    AppFontPreference font = AppSettings.defaultFont,
    String systemFontFamily = '',
  }) => _build(Brightness.dark, font, systemFontFamily, pureBlack: pureBlack);

  static ThemeData _build(
    Brightness brightness,
    AppFontPreference font,
    String systemFontFamily, {
    bool pureBlack = false,
  }) {
    final dark = brightness == Brightness.dark;
    final (
      :scaffold,
      :surface,
      :panel,
      :high,
      :highest,
      :border,
    ) = switch (brightness) {
      Brightness.light => lightSurfaces,
      Brightness.dark => pureBlack ? amoledSurfaces : darkSurfaces,
    };
    final inputBorder = pureBlack ? amoledInputBorder : border;
    final foreground = dark ? const Color(0xFFE7E9EB) : ink;
    final muted = dark ? const Color(0xFFACB8C7) : const Color(0xFF66778A);
    final secondaryText = dark
        ? const Color(0xFFA2A7AE)
        : const Color(0xFF61666D);
    final tertiaryText = dark
        ? const Color(0xFF757A81)
        : const Color(0xFF9499A0);
    final primary = dark ? darkAccent : accent;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(
          primary: primary,
          onPrimary: dark ? const Color(0xFF35131C) : Colors.white,
          primaryContainer: dark
              ? const Color(0xFF442730)
              : const Color(0xFFFFEFF2),
          onPrimaryContainer: primary,
          secondary: primary,
          surface: surface,
          onSurface: foreground,
          onSurfaceVariant: secondaryText,
          surfaceContainerLowest: pureBlack ? amoledWorkspace : surface,
          surfaceContainerLow: panel,
          surfaceContainer: panel,
          surfaceContainerHigh: high,
          surfaceContainerHighest: highest,
          outline: muted,
          outlineVariant: border,
        );
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: font.resolveFamily(systemFontFamily),
      fontFamilyFallback: font == AppFontPreference.douyinSans
          ? const ['HarmonyOS Sans']
          : null,
      scaffoldBackgroundColor: scaffold,
      dividerColor: border,
      hoverColor: primary.withValues(alpha: 0.045),
      focusColor: primary.withValues(alpha: 0.1),
      splashColor: primary.withValues(alpha: 0.08),
    );
    final controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    return base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        foregroundColor: foreground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: surface,
        indicatorColor: scheme.primaryContainer,
        selectedIconTheme: IconThemeData(color: primary),
        unselectedIconTheme: IconThemeData(color: muted),
        selectedLabelTextStyle: TextStyle(
          color: primary,
          fontSize: 12,
          fontWeight: FontWeight.w400,
          height: 17 / 12,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: tertiaryText,
          fontSize: 12,
          fontWeight: FontWeight.w400,
          height: 17 / 12,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: panel,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: border),
        ),
      ),
      dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: inputBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: inputBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: primary),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: controlShape),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: controlShape,
          side: BorderSide(color: border),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: controlShape),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: controlShape,
        side: BorderSide(color: border),
      ),
      textTheme: base.textTheme.copyWith(
        headlineMedium: base.textTheme.headlineMedium?.copyWith(
          fontSize: 24,
          fontWeight: FontWeight.w500,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w500,
        ),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
        titleSmall: base.textTheme.titleSmall?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 14),
        bodySmall: base.textTheme.bodySmall?.copyWith(
          fontSize: 12,
          color: tertiaryText,
        ),
      ),
    );
  }
}
