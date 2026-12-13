import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/television_scope.dart';
import '../../../domain/video.dart';
import '../../../shared/ui/episode_list.dart';
import '../../../shared/ui/full_text_tooltip.dart';
import '../domain/download_models.dart';

class DownloadCollectionList extends StatefulWidget {
  const DownloadCollectionList({
    super.key,
    required this.groups,
    required this.current,
    required this.selected,
    required this.enabled,
    required this.onSelect,
    required this.loading,
    required this.failed,
    required this.onLoad,
  });

  final List<DownloadVideoGroup> groups;
  final DownloadItem? current;
  final Set<String> selected;
  final bool enabled;
  final void Function(Iterable<DownloadItem>, bool) onSelect;
  final VideoId? loading;
  final Set<VideoId> failed;
  final ValueChanged<DownloadVideoGroup> onLoad;

  @override
  State<DownloadCollectionList> createState() => _DownloadCollectionListState();
}

class _DownloadCollectionListState extends State<DownloadCollectionList> {
  late final _expanded = <VideoId>{
    if (widget.current case final current?) current.video.id,
  };

  @override
  Widget build(BuildContext context) {
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
      1.0,
      double.infinity,
    );
    final height = 48 * scale;
    final compact = MediaQuery.sizeOf(context).width < 480 * scale;
    final rows = <EpisodeRow>[];
    final current = widget.current;
    Object? anchor = current?.video.id;
    for (final group in widget.groups) {
      final expanded = _expanded.contains(group.id);
      rows.add((
        id: group.id,
        height: compact && group.items.length > 1 ? 64 * scale : height,
        build: (_) => _video(group, expanded, compact),
      ));
      if (!expanded || group.items.length < 2) continue;
      for (final item in group.items) {
        if (item.key == current?.key) anchor = item.key;
        final part = item.part;
        final label = 'P${part.page}';
        final title = part.title.trim();
        rows.add((
          id: item.key,
          height: height,
          build: (_) => _choice(
            title.isEmpty || title == label ? label : '$label · $title',
            [item],
            nested: true,
            current: item.key == current?.key,
          ),
        ));
      }
    }
    return SizedBox(
      height: rows.fold<double>(0, (total, row) => total + row.height),
      child: EpisodeList(rows: rows, current: anchor, selection: current?.key),
    );
  }

  Widget _video(DownloadVideoGroup group, bool expanded, bool compact) {
    if (group.items.isEmpty) {
      final loading = widget.loading == group.id;
      return ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        title: Text(group.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: loading
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(
                widget.failed.contains(group.id)
                    ? TelevisionScope.active(context)
                          ? '确认重试'
                          : '点击重试'
                    : '加载分 P',
              ),
        onTap: widget.enabled && widget.loading == null
            ? () {
                _expanded.add(group.id);
                widget.onLoad(group);
              }
            : null,
      );
    }
    final multiple = group.items.length > 1;
    return Row(
      children: [
        Expanded(
          child: _choice(
            group.title,
            group.items,
            current: group.id == widget.current?.video.id,
            compact: compact,
          ),
        ),
        if (multiple)
          IconButton(
            tooltip: expanded ? '收起分 P' : '展开分 P',
            onPressed: () => setState(() {
              if (expanded) {
                _expanded.remove(group.id);
              } else {
                _expanded.add(group.id);
              }
            }),
            icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
          ),
      ],
    );
  }

  Widget _choice(
    String title,
    List<DownloadItem> items, {
    required bool current,
    bool nested = false,
    bool compact = false,
  }) {
    final valid = items.where((item) => item.isValid);
    final count = valid.length;
    final checked = valid
        .where((item) => widget.selected.contains(item.key))
        .length;
    final all = count > 0 && checked == count;
    final counter = items.length > 1
        ? Text(
            '$checked/$count P',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          )
        : null;
    return CheckboxListTile(
      autofocus:
          TelevisionScope.active(context) &&
          current &&
          (nested ||
              items.length == 1 ||
              !_expanded.contains(items.first.video.id)),
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: EdgeInsets.only(left: nested ? 24 : 0, right: 4),
      selected: current,
      title: FullTextTooltip(
        message: title,
        child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      subtitle: compact ? counter : null,
      secondary: compact ? null : counter,
      tristate: items.length > 1,
      value: checked == 0 || all ? all : null,
      onChanged: widget.enabled && count > 0
          ? (_) => widget.onSelect(items, !all)
          : null,
    );
  }
}
