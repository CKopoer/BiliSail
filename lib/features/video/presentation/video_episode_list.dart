import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/video.dart';
import '../../../shared/ui/episode_list.dart';
import '../application/video_controller.dart';

String _partTitle(VideoPart part) =>
    part.title.trim().isEmpty ? 'P${part.page}' : part.title;

typedef VideoEpisodeItem = ({
  VideoId id,
  String title,
  List<VideoPart> parts,
  int? partCount,
});

class VideoCollectionPicker extends StatelessWidget {
  const VideoCollectionPicker({
    super.key,
    required this.video,
    required this.selected,
    required this.onSelect,
    this.collection,
    this.reversed = false,
  });
  final VideoDetail video;
  final VideoPart selected;
  final VideoCollection? collection;
  final bool reversed;
  final void Function(VideoId, VideoPart?) onSelect;

  static bool available(VideoDetail video) =>
      video.parts.length > 1 || video.collection?.entries.isNotEmpty == true;

  @override
  Widget build(BuildContext context) {
    final current = video.summary.id;
    final entries = (collection ?? video.collection)?.entries ?? const [];
    if (entries.isEmpty) {
      final height = episodeTitleHeight(context);
      return EpisodeList(
        current: selected.cid,
        rows: [
          for (final part in video.parts)
            (
              id: part.cid,
              height: height,
              build: (_) => EpisodeTitle(
                _partTitle(part),
                selected: part.cid == selected.cid,
                onTap: () => onSelect(current, part),
              ),
            ),
        ],
      );
    }
    return VideoEpisodeList(
      current: current,
      cid: selected.cid,
      onSelect: onSelect,
      items: [
        if (video.parts.length > 1 &&
            !entries.any((entry) => entry.id == current))
          (
            id: current,
            title: video.summary.title,
            parts: video.parts,
            partCount: video.parts.length,
          ),
        for (final entry in reversed ? entries.reversed : entries)
          (
            id: entry.id,
            title: entry.title,
            parts: entry.id == current ? video.parts : entry.parts,
            partCount: null,
          ),
      ],
    );
  }
}

/// Playlist cards and the in-player title list share part discovery and selection.
class VideoEpisodeList extends StatefulWidget {
  const VideoEpisodeList({
    super.key,
    required this.items,
    required this.current,
    required this.cid,
    required this.onSelect,
    this.allowUnknownPartExpansion = true,
    this.headerBuilder,
    this.headerHeight,
    this.leading,
    this.trailing,
    this.onScroll,
    this.listKey,
  });

  final List<VideoEpisodeItem> items;
  final VideoId current;
  final String? cid;
  final void Function(VideoId, VideoPart?) onSelect;
  final bool allowUnknownPartExpansion;
  final Widget Function(int index, Widget? expandButton, int? partCount)?
  headerBuilder;
  final double? headerHeight;
  final Widget? leading, trailing;
  final ValueChanged<ScrollNotification>? onScroll;
  final Key? listKey;

  @override
  State<VideoEpisodeList> createState() => _VideoEpisodeListState();
}

class _VideoEpisodeListState extends State<VideoEpisodeList> {
  late VideoId? _expanded = widget.current;
  final _partCounts = <VideoId, int>{};

  bool _canExpand(int? count) => count == null || count <= 0
      ? widget.allowUnknownPartExpansion
      : count > 1;

  @override
  void didUpdateWidget(VideoEpisodeList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_partCounts.isNotEmpty && !identical(widget.items, oldWidget.items)) {
      final ids = widget.items.map((item) => item.id).toSet();
      _partCounts.removeWhere((id, _) => !ids.contains(id));
    }
    if (oldWidget.current != widget.current || oldWidget.cid != widget.cid) {
      _expanded = widget.current;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.cid == null) return _list(null, null);
    return Consumer(
      builder: (context, ref, _) {
        final entry = widget.items
            .where((item) => item.id == _expanded)
            .firstOrNull;
        if (entry != null &&
            entry.id != widget.current &&
            entry.parts.isEmpty &&
            _canExpand(_partCounts[entry.id] ?? entry.partCount)) {
          final provider = videoDetailProvider(entry.id);
          final detail = ref.watch(provider);
          final parts = detail.asData?.value.parts;
          if (parts != null && parts.isNotEmpty) {
            _partCounts[entry.id] = parts.length;
          }
          return _list(
            parts,
            detail.hasError
                ? EpisodeTitle(
                    '分 P 加载失败，点击重试',
                    nested: true,
                    onTap: () => ref.invalidate(provider),
                  )
                : const Center(child: LinearProgressIndicator()),
          );
        }
        return _list(null, null);
      },
    );
  }

  Widget _list(List<VideoPart>? loaded, Widget? status) {
    final height = episodeTitleHeight(context);
    final headerHeight = widget.headerHeight ?? height;
    final rows = <EpisodeRow>[];
    Object current = widget.current;
    if (widget.leading case final leading?) {
      rows.add((id: 'previous', height: headerHeight, build: (_) => leading));
    }
    for (var i = 0; i < widget.items.length; i++) {
      final index = i;
      final item = widget.items[i];
      final selected = item.id == widget.current;
      final expanded = item.id == _expanded;
      final parts = expanded && loaded != null ? loaded : item.parts;
      if (selected && parts.isNotEmpty) {
        _partCounts[item.id] = parts.length;
      }
      final count = parts.isNotEmpty
          ? parts.length
          : _partCounts[item.id] ?? item.partCount;
      final expandable = (!selected || parts.isNotEmpty) && _canExpand(count);
      rows.add((
        id: item.id,
        height: headerHeight,
        build: (_) {
          final button = expandable
              ? SizedBox.square(
                  dimension: 32,
                  child: IconButton(
                    tooltip: expanded ? '收起分 P' : '展开分 P',
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        setState(() => _expanded = expanded ? null : item.id),
                    icon: Icon(
                      expanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                    ),
                  ),
                )
              : null;
          return widget.headerBuilder?.call(index, button, count) ??
              EpisodeTitle(
                item.title,
                selected: selected,
                trailing: button,
                onTap: () => widget.onSelect(
                  item.id,
                  selected ? null : parts.firstOrNull,
                ),
              );
        },
      ));
      if (!expanded || !expandable) continue;
      if (parts.isEmpty) {
        rows.add((
          id: (item.id, 'status'),
          height: height,
          build: (_) => loaded == null && status != null
              ? status
              : const EpisodeTitle('暂无分 P', nested: true),
        ));
      }
      for (final part in parts) {
        final id = (item.id, part.cid);
        final playing = selected && part.cid == widget.cid;
        if (playing) current = id;
        rows.add((
          id: id,
          height: height,
          build: (_) => EpisodeTitle(
            _partTitle(part),
            nested: true,
            selected: playing,
            onTap: () => widget.onSelect(item.id, part),
          ),
        ));
      }
    }
    if (widget.trailing case final trailing?) {
      rows.add((id: 'next', height: headerHeight, build: (_) => trailing));
    }
    return EpisodeList(
      rows: rows,
      current: current,
      selection: (widget.current, widget.cid),
      listKey: widget.listKey,
      onScroll: widget.onScroll,
    );
  }
}
