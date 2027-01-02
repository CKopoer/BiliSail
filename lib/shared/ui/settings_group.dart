import 'package:material_ui/material_ui.dart';

import '../../core/presentation/television_scope.dart';
import 'bili_theme.dart';

/// Allows the settings page to highlight a row even inside a nested editor.
class SettingsRowDecoration extends InheritedWidget {
  const SettingsRowDecoration({
    super.key,
    required this.target,
    required this.decorate,
    required super.child,
  });
  final NamedSetting? target;
  final Widget Function(Widget) decorate;

  static SettingsRowDecoration? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsRowDecoration>();

  @override
  bool updateShouldNotify(SettingsRowDecoration oldWidget) =>
      target != oldWidget.target;
}

class SettingTitleKey extends ValueKey<String> {
  const SettingTitleKey(super.value);
}

abstract interface class NamedSetting {
  String get title;
}

/// One related group of preferences. Rows grow with the user's text scale.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup(this.title, this.children, {super.key});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final decoration = SettingsRowDecoration.maybeOf(context);
    final compact = MediaQuery.sizeOf(context).width < 600;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: BiliSurfaces.of(context).settingsGroup,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: theme.dividerColor),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 14 : 18,
            14,
            compact ? 14 : 18,
            8,
          ),
          child: ListTileTheme(
            data: ListTileThemeData(
              titleTextStyle: theme.textTheme.bodyMedium?.copyWith(
                fontSize: compact ? 15 : 14,
                fontWeight: FontWeight.w500,
              ),
              subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.5,
              ),
              minTileHeight: compact ? 56 : 52,
              minVerticalPadding: 9,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (title.isNotEmpty) ...[
                  Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: compact ? colors.outline : null,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0 &&
                      children[i] is! Text &&
                      children[i] is! SizedBox &&
                      children[i - 1] is! SizedBox)
                    const Divider(height: 1),
                  if (children[i] is Text)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: DefaultTextStyle.merge(
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.5,
                        ),
                        child: decoration?.decorate(children[i]) ?? children[i],
                      ),
                    )
                  else
                    decoration?.decorate(children[i]) ?? children[i],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Keep the control next to its label where space allows, below it otherwise.
class SettingControlRow extends StatelessWidget {
  const SettingControlRow({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.stackOnNarrow = true,
  });
  final String title;
  final String? subtitle;
  final Widget child;
  final bool stackOnNarrow;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final theme = Theme.of(context);
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final stack = bounds.maxWidth < (stackOnNarrow ? 460 : 235) * scale;
      final label = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style:
                ListTileTheme.of(context).titleTextStyle ??
                theme.textTheme.bodyMedium,
          ),
          if (subtitle case final hint?) ...[
            const SizedBox(height: 3),
            Text(
              hint,
              style:
                  ListTileTheme.of(context).subtitleTextStyle ??
                  theme.textTheme.bodySmall,
            ),
          ],
        ],
      );
      return Padding(
        padding: EdgeInsets.symmetric(vertical: stack ? 10 : 7),
        child: stack
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [label, const SizedBox(height: 6), child],
              )
            : Row(
                children: [
                  Expanded(child: label),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: bounds.maxWidth * .57,
                    ),
                    child: child,
                  ),
                ],
              ),
      );
    },
  );
}

class SettingChoice<T extends Object> extends StatelessWidget {
  const SettingChoice({
    super.key,
    required this.title,
    required this.value,
    required this.choices,
    required this.onChanged,
    this.menu = false,
    this.subtitle,
  });
  final String title;
  final String? subtitle;
  final T value;
  final Map<T, String> choices;
  final ValueChanged<T>? onChanged;
  final bool menu;

  Future<void> _choose(BuildContext context, bool sheet) async {
    final T? picked;
    if (sheet) {
      picked = await showModalBottomSheet<T>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .75,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  trailing: CloseButton(
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final e in choices.entries)
                          ListTile(
                            selected: e.key == value,
                            title: Text(e.value),
                            trailing: e.key == value
                                ? const Icon(Icons.check_rounded)
                                : null,
                            onTap: () => Navigator.pop(context, e.key),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      final anchor = context.findRenderObject() as RenderBox;
      final overlay = Navigator.of(context).overlay;
      if (overlay == null) return;
      final box = overlay.context.findRenderObject() as RenderBox;
      final end = anchor.localToGlobal(
        anchor.size.bottomRight(Offset.zero),
        ancestor: box,
      );
      picked = await showMenu<T>(
        context: context,
        semanticLabel: title,
        position: RelativeRect.fromRect(
          Rect.fromLTWH(end.dx, end.dy, 0, 0),
          Offset.zero & box.size,
        ),
        items: [
          for (final e in choices.entries)
            CheckedPopupMenuItem<T>(
              value: e.key,
              checked: e.key == value,
              child: Text(e.value),
            ),
        ],
      );
    }
    if (context.mounted && picked != null) onChanged?.call(picked);
  }

  @override
  Widget build(BuildContext context) {
    final tv = TelevisionScope.active(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (menu && !tv) {
      final sheet =
          theme.platform == TargetPlatform.android ||
          theme.platform == TargetPlatform.iOS;
      return Semantics(
        button: true,
        enabled: onChanged != null,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onChanged == null ? null : () => _choose(context, sheet),
          child: SettingControlRow(
            title: title,
            subtitle: subtitle,
            stackOnNarrow: false,
            child: Container(
              constraints: BoxConstraints(
                minWidth: sheet ? 0 : 152,
                minHeight: sheet ? 42 : 40,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: sheet ? 0 : 10,
                vertical: 6,
              ),
              decoration: sheet
                  ? null
                  : BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.outlineVariant),
                    ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      choices[value] ?? '',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: onChanged == null
                            ? theme.disabledColor
                            : sheet
                            ? colors.onSurfaceVariant
                            : colors.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    sheet ? Icons.chevron_right : Icons.expand_more,
                    size: 18,
                    color: colors.outline,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return SettingControlRow(
      title: title,
      subtitle: subtitle,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Wrap(
            alignment: WrapAlignment.spaceEvenly,
            spacing: 2,
            runSpacing: 3,
            children: [
              for (final e in choices.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: e.key == value,
                  showCheckmark: false,
                  labelStyle: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                    color: onChanged == null
                        ? theme.disabledColor
                        : e.key == value
                        ? colors.primary
                        : colors.onSurfaceVariant,
                    fontWeight: e.key == value
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 7),
                  backgroundColor: colors.surfaceContainerLow,
                  selectedColor: colors.surface,
                  side: BorderSide.none,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(7),
                  ),
                  onSelected: onChanged == null
                      ? null
                      : (_) => onChanged?.call(e.key),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
