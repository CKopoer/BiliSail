import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/presentation/settings_theme_picker.dart';
import 'package:bilisail/shared/ui/bili_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('pure black keeps the dark foreground and separates input borders', () {
    final dark = BiliTheme.dark();
    final black = BiliTheme.dark(pureBlack: true);
    final scheme = black.colorScheme;
    expect(dark.scaffoldBackgroundColor, const Color(0xFF141D27));
    expect(dark.colorScheme.surface, const Color(0xFF1C2530));
    expect(black.brightness, Brightness.dark);
    expect(scheme.onSurface, dark.colorScheme.onSurface);
    expect(scheme.primary, dark.colorScheme.primary);
    expect(scheme.primaryContainer, dark.colorScheme.primaryContainer);
    expect(black.scaffoldBackgroundColor, Colors.black);
    expect(scheme.surface, Colors.black);
    expect(scheme.surfaceContainerLowest, const Color(0xFF080808));
    expect(black.appBarTheme.backgroundColor, Colors.black);
    expect(black.navigationBarTheme.backgroundColor, Colors.black);
    expect(black.navigationRailTheme.backgroundColor, Colors.black);
    expect(scheme.surfaceContainerLow, const Color(0xFF0A0A0A));
    expect(scheme.surfaceContainer, scheme.surfaceContainerLow);
    expect(black.cardTheme.color, scheme.surfaceContainer);
    expect(scheme.surfaceContainerHigh, const Color(0xFF141414));
    expect(scheme.surfaceContainerHighest, const Color(0xFF1E1E1E));
    expect(black.dividerColor, const Color(0xFF262626));
    expect(scheme.outlineVariant, black.dividerColor);
    final input = black.inputDecorationTheme;
    expect(input.enabledBorder?.borderSide.color, const Color(0xFF707070));
    expect(input.focusedBorder?.borderSide.color, scheme.primary);
  });

  testWidgets('theme choices reflow into four, two or one column', (
    tester,
  ) async {
    for (final (width, scale, columns) in [
      (640.0, 1.0, 4),
      (320.0, 1.0, 2),
      (320.0, 2.0, 1),
    ]) {
      AppThemePreference? tapped;
      await tester.pumpWidget(
        MaterialApp(
          theme: BiliTheme.dark(pureBlack: true),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: SizedBox(
                width: width,
                child: SettingsThemePicker(
                  value: AppThemePreference.darkAmoled,
                  onChanged: (value) => tapped = value,
                ),
              ),
            ),
          ),
        ),
      );
      final chips = find.byType(ChoiceChip);
      expect(chips, findsNWidgets(AppThemePreference.values.length));
      final positions = [
        for (var i = 0; i < 4; i++) tester.getTopLeft(chips.at(i)),
      ];
      expect(positions.map((p) => p.dx).toSet(), hasLength(columns));
      expect(positions.map((p) => p.dy).toSet(), hasLength(4 ~/ columns));
      final label = find.text('深色（纯黑）');
      await tester.tapAt(tester.getCenter(label));
      await tester.pumpAndSettle();
      expect(tapped, AppThemePreference.darkAmoled);
      expect(
        tester
            .getRect(label)
            .overlaps(tester.getRect(find.byIcon(Icons.check))),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    }
  });
}
