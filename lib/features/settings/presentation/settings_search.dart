import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/bili_icons.dart';
import '../../../shared/ui/settings_group.dart';
import '../../../shared/ui/television_text_field.dart';
import '../domain/settings_category.dart';

final _separators = RegExp(r'[\s·／/（）()\-._]+');
String _normalize(String value) =>
    value.toLowerCase().replaceAll(_separators, '');

final class SettingResult implements NamedSetting {
  SettingResult(this.category, this.group, this.title, [String keywords = ''])
    : _name = _normalize(title),
      _terms = _normalize('${category.label} $group $title $keywords');

  final SettingsCategory category;
  final String group, _name, _terms;
  @override
  final String title;

  String get location =>
      category.label == group ? group : '${category.label} › $group';

  static List<SettingResult> search(List<SettingResult> index, String query) {
    final words = query
        .trim()
        .split(RegExp(r'\s+'))
        .map(_normalize)
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.isEmpty) return index;
    final direct = <SettingResult>[];
    final related = <SettingResult>[];
    for (final row in index) {
      if (words.every(row._name.contains)) {
        direct.add(row);
      } else if (words.every(row._terms.contains)) {
        related.add(row);
      }
    }
    return [...direct, ...related];
  }
}

Future<SettingResult?> showSettingsSearch(
  BuildContext context,
  List<SettingResult> index,
) => showAppDialog<SettingResult>(
  context: context,
  builder: (_) => _SettingsSearchDialog(index),
);

class _SettingsSearchDialog extends StatefulWidget {
  const _SettingsSearchDialog(this.index);
  final List<SettingResult> index;

  @override
  State<_SettingsSearchDialog> createState() => _SettingsSearchDialogState();
}

class _SettingsSearchDialogState extends State<_SettingsSearchDialog> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  late List<SettingResult> _results = widget.index;

  void _filter(String query) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _results = SettingResult.search(widget.index, query));
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tv = TelevisionScope.active(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 540,
        height: 560,
        child: CustomScrollView(
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            // In a short landscape window the IME may leave less than one row.
            PinnedHeaderSliver(
              child: Material(
                color:
                    DialogTheme.of(context).backgroundColor ??
                    theme.colorScheme.surfaceContainerHigh,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: tv
                                ? TelevisionTextField(
                                    autofocus: true,
                                    controller: _query,
                                    label: '搜索设置',
                                    onSearch: _filter,
                                  )
                                : TextField(
                                    autofocus: true,
                                    controller: _query,
                                    onChanged: _filter,
                                    textInputAction: TextInputAction.search,
                                    decoration: InputDecoration(
                                      prefixIcon: const Icon(BiliIcons.search),
                                      hintText: '搜索设置',
                                      border: InputBorder.none,
                                      suffixIcon: _query.text.isEmpty
                                          ? null
                                          : IconButton(
                                              tooltip: '清空',
                                              icon: const Icon(Icons.clear),
                                              onPressed: () {
                                                _query.clear();
                                                _filter('');
                                              },
                                            ),
                                    ),
                                  ),
                          ),
                          CloseButton(onPressed: () => Navigator.pop(context)),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                  ],
                ),
              ),
            ),
            if (_results.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text('未找到相关设置', style: theme.textTheme.bodyMedium),
                ),
              )
            else
              SliverList.separated(
                itemCount: _results.length,
                separatorBuilder: (_, _) =>
                    const Divider(height: 1, indent: 20, endIndent: 20),
                itemBuilder: (context, index) {
                  final result = _results[index];
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    title: Text(result.title),
                    subtitle: Text(
                      result.location,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    trailing: Icon(
                      Icons.chevron_right,
                      color: theme.colorScheme.outline,
                      size: 18,
                    ),
                    onTap: () => Navigator.pop(context, result),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
