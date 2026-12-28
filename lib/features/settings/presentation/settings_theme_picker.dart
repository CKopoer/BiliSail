import 'package:material_ui/material_ui.dart';

import '../../../shared/ui/bili_theme.dart';
import '../domain/app_settings.dart';

class SettingsThemePicker extends StatelessWidget {
  const SettingsThemePicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

  static const labels = {
    AppThemePreference.system: '跟随系统',
    AppThemePreference.light: '浅色',
    AppThemePreference.dark: '深色',
    AppThemePreference.darkNeutral: '中性深灰',
  };

  final AppThemePreference value;
  final ValueChanged<AppThemePreference> onChanged;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, bounds) {
        final gap = bounds.maxWidth < 420 ? 8.0 : 14.0;
        // Leave room for the longest label and the chip's horizontal padding.
        final minWidth = 4 * MediaQuery.textScalerOf(context).scale(13) + 28;
        final columns = const [4, 2, 1].firstWhere(
          (n) => n == 1 || bounds.maxWidth >= n * minWidth + (n - 1) * gap,
        );
        final stacked = columns == 1;
        final width = (bounds.maxWidth - (columns - 1) * gap) / columns;
        final height = bounds.maxWidth < 420 ? 54.0 : 74.0;
        Widget option(AppThemePreference mode, String label) {
          final selected = value == mode;
          final preview = ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: CustomPaint(
              size: Size(stacked ? width * .36 : width - 14, height),
              painter: _ThemePreview(mode),
            ),
          );
          final caption = Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 13,
                color: selected ? colors.primary : colors.onSurface,
              ),
            ),
          );
          return SizedBox(
            width: width,
            child: ChoiceChip(
              selected: selected,
              showCheckmark: false,
              onSelected: (_) => onChanged(mode),
              side: BorderSide(
                width: selected ? 2 : 1,
                color: selected ? colors.primary : colors.outlineVariant,
              ),
              selectedColor: colors.surface,
              backgroundColor: colors.surface,
              padding: const EdgeInsets.all(5),
              labelPadding: EdgeInsets.zero,
              label: Stack(
                children: [
                  if (stacked)
                    Row(
                      children: [
                        preview,
                        const SizedBox(width: 12),
                        Expanded(child: caption),
                        const SizedBox(width: 22),
                      ],
                    )
                  else
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [preview, caption],
                    ),
                  if (selected)
                    Positioned(
                      right: 3,
                      top: 3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: colors.surface),
                        ),
                        child: Icon(
                          Icons.check,
                          size: 16,
                          color: colors.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final entry in labels.entries)
                option(entry.key, entry.value),
            ],
          ),
        );
      },
    );
  }
}

/// The two halves of the system thumbnail always show opposite appearances.
class _ThemePreview extends CustomPainter {
  const _ThemePreview(this.mode);
  final AppThemePreference mode;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    void panel(AppThemePreference appearance) {
      // Boost the small details so they stay visible at thumbnail size.
      final (background, surface, line, cover, accent) = switch (appearance) {
        AppThemePreference.darkNeutral => (
          BiliTheme.neutralSurfaces.surface,
          BiliTheme.neutralSurfaces.scaffold,
          BiliTheme.neutralInputBorder,
          BiliTheme.neutralSurfaces.border,
          BiliTheme.darkAccent,
        ),
        AppThemePreference.dark => (
          BiliTheme.darkSurfaces.scaffold,
          const Color(0xFF2B394C),
          const Color(0xFF516379),
          const Color(0xFF485C76),
          BiliTheme.darkAccent,
        ),
        AppThemePreference.system || AppThemePreference.light => (
          BiliTheme.lightSurfaces.scaffold,
          BiliTheme.lightSurfaces.surface,
          const Color(0xFFD5DFEB),
          const Color(0xFFC2CFDF),
          BiliTheme.accent,
        ),
      };
      void rect(double x, double y, double width, double height, Color color) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x * w, y * h, width * w, height * h),
            const Radius.circular(2),
          ),
          Paint()..color = color,
        );
      }

      rect(0, 0, 1, 1, background);
      rect(0, 0, .15, 1, surface);
      rect(.17, 0, .83, .23, surface);
      for (var i = 0; i < 4; i++) {
        rect(.04, .12 + i * .18, .07, .065, i == 0 ? accent : line);
      }
      for (var i = 0; i < 3; i++) {
        rect(.23 + i * .18, .09, .12, .06, i == 0 ? accent : line);
        rect(.22 + i * .255, .34, .215, .4, cover);
        rect(.22 + i * .255, .82, .17, .06, line);
      }
    }

    panel(mode);
    if (mode == AppThemePreference.system) {
      canvas.save();
      canvas.clipPath(
        Path()
          ..moveTo(w * .6, 0)
          ..lineTo(w, 0)
          ..lineTo(w, h)
          ..lineTo(w * .4, h)
          ..close(),
      );
      panel(AppThemePreference.dark);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ThemePreview oldDelegate) => mode != oldDelegate.mode;
}
