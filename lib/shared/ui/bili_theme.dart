import 'package:material_ui/material_ui.dart';

import '../../features/settings/domain/app_settings.dart';

abstract final class BiliTheme {
  static const accent = Color(0xFFD94B68);
  static const canvas = Colors.white;
  static const ink = Color(0xFF18191C);
  static const darkInk = Color(0xFFE7E9EB);
  static const darkAccent = Color(0xFFEF8399);
  static const neutralInputBorder = Color(0xFF808080);

  static const lightSurfaces = (
    scaffold: Color(0xFFEDF3F9),
    surface: canvas,
    panel: Color(0xFFF2F6FA),
    high: Color(0xFFEAF1F7),
    highest: Color(0xFFE3EDF5),
    border: Color(0xFFE1E9F1),
    secondaryText: Color(0xFF61666D),
    tertiaryText: Color(0xFF9499A0),
    muted: Color(0xFF66778A),
  );
  static const darkSurfaces = (
    scaffold: Color(0xFF141D27),
    surface: Color(0xFF1C2530),
    panel: Color(0xFF232F3D),
    high: Color(0xFF2C3948),
    highest: Color(0xFF334252),
    border: Color(0xFF384657),
    secondaryText: Color(0xFFA2A7AE),
    tertiaryText: Color(0xFF757A81),
    muted: Color(0xFFACB8C7),
  );
  static const neutralSurfaces = (
    scaffold: Color(0xFF141414),
    surface: Color(0xFF1C1C1C),
    panel: Color(0xFF242424),
    high: Color(0xFF2C2C2C),
    highest: Color(0xFF343434),
    border: Color(0xFF3C3C3C),
    secondaryText: Color(0xFFB2B2B2),
    tertiaryText: Color(0xFF9E9E9E),
    muted: Color(0xFFB2B2B2),
  );

  static ThemeData light({
    AppFontPreference font = AppSettings.defaultFont,
    String systemFontFamily = '',
  }) => _build(Brightness.light, font, systemFontFamily);
  static ThemeData dark({
    bool neutral = false,
    AppFontPreference font = AppSettings.defaultFont,
    String systemFontFamily = '',
  }) => _build(Brightness.dark, font, systemFontFamily, neutral: neutral);

  static ThemeData _build(
    Brightness brightness,
    AppFontPreference font,
    String systemFontFamily, {
    bool neutral = false,
  }) {
    final dark = brightness == Brightness.dark;
    final (
      :scaffold,
      :surface,
      :panel,
      :high,
      :highest,
      :border,
      :secondaryText,
      :tertiaryText,
      :muted,
    ) = switch (brightness) {
      Brightness.light => lightSurfaces,
      Brightness.dark => neutral ? neutralSurfaces : darkSurfaces,
    };
    final inputBorder = neutral ? neutralInputBorder : border;
    final chrome = neutral ? scaffold : surface;
    final foreground = dark ? darkInk : ink;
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
          surfaceContainerLowest: chrome,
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
      extensions: [
        BiliSurfaces(
          tabStrip: neutral ? scaffold : panel,
          settingsGroup: neutral ? panel : surface,
          popup: neutral ? high : surface,
        ),
      ],
      fontFamily: font.resolveFamily(systemFontFamily),
      fontFamilyFallback: font == AppFontPreference.douyinSans
          ? const ['HarmonyOS Sans']
          : null,
      scaffoldBackgroundColor: scaffold,
      dividerColor: border,
      hoverColor: neutral ? highest : primary.withValues(alpha: 0.045),
      highlightColor: neutral ? highest : null,
      focusColor: primary.withValues(alpha: 0.1),
      splashColor: primary.withValues(alpha: 0.08),
    );
    final controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    return base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: chrome,
        foregroundColor: foreground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: chrome,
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
        backgroundColor: chrome,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer,
        elevation: 0,
      ),
      dialogTheme: neutral ? DialogThemeData(backgroundColor: high) : null,
      popupMenuTheme: neutral ? PopupMenuThemeData(color: high) : null,
      menuTheme: neutral
          ? MenuThemeData(
              style: MenuStyle(backgroundColor: WidgetStatePropertyAll(high)),
            )
          : null,
      bottomSheetTheme: neutral
          ? BottomSheetThemeData(backgroundColor: high)
          : null,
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
        fillColor: neutral ? panel : surface,
        hintStyle: neutral ? TextStyle(color: tertiaryText) : null,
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

/// Surfaces painted directly by the workspace and shared widgets.
final class BiliSurfaces extends ThemeExtension<BiliSurfaces> {
  const BiliSurfaces({
    required this.tabStrip,
    required this.settingsGroup,
    required this.popup,
  });

  final Color tabStrip;
  final Color settingsGroup;
  final Color popup;

  static BiliSurfaces of(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return theme.extension<BiliSurfaces>() ??
        BiliSurfaces(
          tabStrip: colors.surfaceContainerLow,
          settingsGroup: colors.surface,
          popup: colors.surface,
        );
  }

  @override
  BiliSurfaces copyWith({
    Color? tabStrip,
    Color? settingsGroup,
    Color? popup,
  }) => BiliSurfaces(
    tabStrip: tabStrip ?? this.tabStrip,
    settingsGroup: settingsGroup ?? this.settingsGroup,
    popup: popup ?? this.popup,
  );

  @override
  BiliSurfaces lerp(BiliSurfaces? other, double t) => other == null
      ? this
      : copyWith(
          tabStrip: Color.lerp(tabStrip, other.tabStrip, t),
          settingsGroup: Color.lerp(settingsGroup, other.settingsGroup, t),
          popup: Color.lerp(popup, other.popup, t),
        );

  @override
  bool operator ==(Object other) =>
      other is BiliSurfaces &&
      tabStrip == other.tabStrip &&
      settingsGroup == other.settingsGroup &&
      popup == other.popup;

  @override
  int get hashCode => Object.hash(tabStrip, settingsGroup, popup);
}
