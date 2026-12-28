import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/presentation/settings_theme_picker.dart';
import 'package:bilisail/shared/ui/bili_theme.dart';
import 'package:bilisail/shared/ui/comment_text_styles.dart';
import 'package:bilisail/shared/ui/post_card_surface.dart';
import 'package:bilisail/shared/ui/settings_group.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('neutral gray separates chrome, content, cards and popups', () {
    final dark = BiliTheme.dark();
    final neutral = BiliTheme.dark(neutral: true);
    final scheme = neutral.colorScheme;
    expect(dark.scaffoldBackgroundColor, const Color(0xFF141D27));
    expect(dark.colorScheme.surface, const Color(0xFF1C2530));
    expect(neutral.brightness, Brightness.dark);
    expect(scheme.onSurface, dark.colorScheme.onSurface);
    expect(scheme.primary, dark.colorScheme.primary);
    expect(scheme.primaryContainer, dark.colorScheme.primaryContainer);
    expect(neutral.scaffoldBackgroundColor, const Color(0xFF141414));
    expect(scheme.surface, const Color(0xFF1C1C1C));
    expect(scheme.surfaceContainerLowest, neutral.scaffoldBackgroundColor);
    expect(
      neutral.appBarTheme.backgroundColor,
      neutral.scaffoldBackgroundColor,
    );
    expect(
      neutral.navigationBarTheme.backgroundColor,
      neutral.scaffoldBackgroundColor,
    );
    expect(
      neutral.navigationRailTheme.backgroundColor,
      neutral.scaffoldBackgroundColor,
    );
    expect(scheme.surfaceContainerLow, const Color(0xFF242424));
    expect(scheme.surfaceContainer, scheme.surfaceContainerLow);
    expect(neutral.cardTheme.color, scheme.surfaceContainer);
    expect(scheme.surfaceContainerHigh, const Color(0xFF2C2C2C));
    expect(neutral.dialogTheme.backgroundColor, scheme.surfaceContainerHigh);
    expect(neutral.popupMenuTheme.color, scheme.surfaceContainerHigh);
    expect(
      neutral.bottomSheetTheme.backgroundColor,
      scheme.surfaceContainerHigh,
    );
    expect(scheme.surfaceContainerHighest, const Color(0xFF343434));
    expect(neutral.hoverColor, scheme.surfaceContainerHighest);
    expect(neutral.dividerColor, const Color(0xFF3C3C3C));
    expect(scheme.outlineVariant, neutral.dividerColor);
    final input = neutral.inputDecorationTheme;
    expect(input.fillColor, scheme.surfaceContainer);
    expect(input.enabledBorder?.borderSide.color, const Color(0xFF808080));
    expect(input.focusedBorder?.borderSide.color, scheme.primary);
  });

  test('neutral gray lifts metadata and comment hints on raised surfaces', () {
    final theme = BiliTheme.dark(neutral: true);
    final comments = CommentTextStyles(theme);
    const secondary = Color(0xFFB2B2B2);
    const muted = Color(0xFF9E9E9E);
    expect(theme.colorScheme.onSurfaceVariant, secondary);
    expect(theme.textTheme.bodySmall?.color, muted);
    expect(comments.author.color, secondary);
    expect(comments.metadata.color, muted);
    expect(comments.inputHint.color, muted);
    final background = theme.colorScheme.surfaceContainerHighest;
    expect(
      (muted.computeLuminance() + .05) / (background.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
  });

  testWidgets('neutral settings groups share the post card surface', (
    tester,
  ) async {
    for (final (theme, groupColor) in [
      (BiliTheme.light(), BiliTheme.lightSurfaces.surface),
      (BiliTheme.dark(neutral: true), const Color(0xFF242424)),
      (BiliTheme.dark(), BiliTheme.darkSurfaces.surface),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Scaffold(
            body: Column(
              children: [
                SettingsGroup('外观', [Text('设置项')]),
                PostCardSurface(child: Text('动态')),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Color? background(String text) => tester
          .widget<Material>(
            find
                .ancestor(of: find.text(text), matching: find.byType(Material))
                .first,
          )
          .color;
      expect(background('动态'), theme.colorScheme.surfaceContainerLow);
      expect(background('设置项'), groupColor);
    }
  });

  testWidgets('theme choices reflow into four, two or one column', (
    tester,
  ) async {
    for (final (width, scale, columns) in [
      (640.0, 1.0, 4),
      (320.0, 1.0, 2),
      (320.0, 2.0, 2),
      (260.0, 2.0, 1),
    ]) {
      AppThemePreference? tapped;
      await tester.pumpWidget(
        MaterialApp(
          theme: BiliTheme.dark(neutral: true),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: SizedBox(
                width: width,
                child: SettingsThemePicker(
                  value: AppThemePreference.darkNeutral,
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
      final label = find.text('中性深灰');
      await tester.tapAt(tester.getCenter(label));
      await tester.pumpAndSettle();
      expect(tapped, AppThemePreference.darkNeutral);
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
