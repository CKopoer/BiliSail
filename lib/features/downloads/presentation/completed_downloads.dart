import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/page_back_scope.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../shared/ui/scroll_collapsing_header.dart';
import '../../../shared/ui/workspace_link.dart';
import '../domain/download_models.dart';
import '../domain/offline_library.dart';
import 'download_labels.dart';
import 'download_list_view.dart';
import 'download_local_cover.dart';

class DownloadGroupCard extends StatelessWidget {
  const DownloadGroupCard({
    super.key,
    required this.group,
    required this.narrow,
    required this.library,
    required this.coverLoader,
    required this.coverProvider,
    required this.onOpen,
  });

  final OfflineGroup group;
  final bool narrow;
  final OfflineLibrary library;
  final DownloadCoverLoader coverLoader;
  final ImageProvider<Object>? Function(DownloadTask)? coverProvider;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final task = group.entries.first.task;
    final item = task.item;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (icon, label) = switch (group.kind) {
      OfflineGroupKind.collection => (Icons.video_library_outlined, '合集'),
      OfflineGroupKind.video => (Icons.playlist_play_rounded, '分 P'),
      OfflineGroupKind.season => (
        Icons.movie_outlined,
        item.category(library.workFor(item)).label,
      ),
    };
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: DownloadListView.cardPadding,
          child: Row(
            children: [
              _LocalCover(
                image: coverProvider?.call(task),
                loader: coverLoader,
                narrow: narrow,
                icon: icon,
              ),
              SizedBox(width: narrow ? 12 : 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.primaryContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(icon, color: colors.primary, size: 15),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    label,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(color: colors.primary),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Text(
                          group.count,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          downloadByteText(group.downloadedBytes),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, color: colors.outline),
            ],
          ),
        ),
      ),
    );
  }
}

class DownloadGroupDetails extends StatefulWidget {
  const DownloadGroupDetails({
    super.key,
    required this.group,
    required this.library,
    required this.fileBuilder,
    required this.onBack,
  });

  final OfflineGroup group;
  final OfflineLibrary library;
  final Widget Function(DownloadTask, String, double) fileBuilder;
  final VoidCallback onBack;

  @override
  State<DownloadGroupDetails> createState() => _DownloadGroupDetailsState();
}

typedef _FileRow = ({DownloadTask task, String? heading, String title});

class _DownloadGroupDetailsState extends State<DownloadGroupDetails> {
  final _scroll = HeaderScrollController(
    keepScrollOffset: false,
    coordinateWithHeader: true,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // Each version keeps its own actions. Headings belong to the first file
  // in a section so a long collection still builds one visible row at a time.
  Iterable<_FileRow> _files() sync* {
    final group = widget.group;
    String? previous;
    for (final entry in group.entries) {
      final item = entry.task.item;
      String? heading;
      final String title;
      if (group.kind == OfflineGroupKind.season) {
        if (previous != entry.section) heading = entry.section ?? '未分区';
        previous = entry.section;
        title = item.displayPartTitle;
      } else if (widget.library.isMultipart(group, item)) {
        if (group.kind == OfflineGroupKind.collection &&
            previous != item.workKey) {
          heading = item.video.title;
        }
        previous = item.workKey;
        title = downloadPartLabel(item);
      } else {
        title = item.video.title;
      }
      for (final task in entry.versions) {
        yield (task: task, heading: heading, title: title);
        heading = null;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _scroll.configure(context, active: WorkspaceActivity.isActive(context));
    final theme = Theme.of(context);
    final group = widget.group;
    final files = _files().toList(growable: false);
    final indices = {for (final (i, row) in files.indexed) row.task.id: i};
    return PageBackHandler(
      enabled: true,
      onBack: () {
        widget.onBack();
        return true;
      },
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 20, 10),
            child: Row(
              children: [
                IconButton(
                  autofocus: TelevisionScope.active(context),
                  tooltip: '返回已完成',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: widget.onBack,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        group.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        '已下载 ${group.count} · ${downloadByteText(group.downloadedBytes)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final cardWidth = DownloadListView.cardWidth(bounds.maxWidth);
                return DownloadListView(
                  controller: _scroll,
                  itemCount: files.length,
                  findChildIndexCallback: (key) =>
                      key is ValueKey<String> ? indices[key.value] : null,
                  itemBuilder: (context, index) {
                    final row = files[index];
                    final card = widget.fileBuilder(
                      row.task,
                      row.title,
                      cardWidth,
                    );
                    final heading = row.heading;
                    return Padding(
                      key: ValueKey(row.task.id),
                      padding: const EdgeInsets.only(bottom: 12),
                      child: heading == null
                          ? card
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: 4,
                                    bottom: 10,
                                  ),
                                  child: Text(
                                    heading,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                ),
                                card,
                              ],
                            ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class CompletedDownloadCard extends StatelessWidget {
  const CompletedDownloadCard({
    super.key,
    required this.task,
    required this.title,
    required this.subtitle,
    required this.cardWidth,
    required this.coverLoader,
    required this.coverProvider,
    required this.onPlay,
    required this.onOpenDirectory,
    this.onSaveToPhotos,
    required this.onRemove,
  });

  final DownloadTask task;
  final String title;
  final String? subtitle;
  final double cardWidth;
  final DownloadCoverLoader coverLoader;
  final ImageProvider<Object>? Function(DownloadTask)? coverProvider;
  final VoidCallback? onPlay, onOpenDirectory, onSaveToPhotos;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final format = Text(
      '${downloadFormatText(task)} · ${downloadByteText(task.downloadedBytes)}',
      style: theme.textTheme.bodySmall?.copyWith(
        color: colors.onSurfaceVariant,
      ),
    );
    final narrow = cardWidth < 480;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final inline = cardWidth >= 800 * scale.clamp(1, double.infinity);
    final compact = cardWidth < 310;
    final actions = Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.end,
      children: [
        if (onPlay != null)
          FilledButton.tonalIcon(
            onPressed: onPlay,
            style: compact
                ? FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  )
                : null,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(TelevisionScope.active(context) ? '离线播放' : '播放'),
          ),
        if (task.item.onlineLocation case final location?)
          TextButton.icon(
            onPressed: () => context.openWorkspaceLink(location.toString()),
            style: compact
                ? TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  )
                : null,
            icon: compact
                ? null
                : const Icon(Icons.open_in_new_rounded, size: 18),
            label: const Text('在线观看'),
          ),
        if (onSaveToPhotos case final save?)
          _FileAction(
            icon: Icons.add_photo_alternate_outlined,
            label: '保存到相册',
            compact: narrow,
            onPressed: save,
          ),
        if (onOpenDirectory case final openDirectory?)
          _FileAction(
            icon: Icons.folder_open_outlined,
            label: '打开目录',
            compact: narrow,
            onPressed: openDirectory,
          ),
        _FileAction(
          icon: Icons.delete_outline_rounded,
          label: '删除任务',
          compact: narrow,
          onPressed: onRemove,
        ),
      ],
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: DownloadListView.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _LocalCover(
                  image: coverProvider?.call(task),
                  loader: coverLoader,
                  narrow: narrow,
                ),
                SizedBox(width: narrow ? 12 : 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      if (subtitle case final part?
                          when part.isNotEmpty && part != title) ...[
                        const SizedBox(height: 4),
                        Text(
                          part,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      if (!narrow) ...[const SizedBox(height: 6), format],
                    ],
                  ),
                ),
                if (inline) ...[const SizedBox(width: 12), actions],
              ],
            ),
            if (narrow) ...[const SizedBox(height: 10), format],
            if (task.failure case final failure?)
              Text(
                failure.message,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
            for (final warning in [...task.warnings, ?task.photosWarning])
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('提示：$warning', style: theme.textTheme.bodySmall),
              ),
            if (!inline) ...[
              const SizedBox(height: 10),
              const Divider(),
              const SizedBox(height: 6),
              actions,
            ],
          ],
        ),
      ),
    );
  }
}

class _FileAction extends StatelessWidget {
  const _FileAction({
    required this.icon,
    required this.label,
    required this.compact,
    required this.onPressed,
  });
  final IconData icon;
  final String label;
  final bool compact;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return compact
        ? IconButton(
            tooltip: label,
            icon: Icon(icon, size: 20),
            color: muted,
            onPressed: onPressed,
          )
        : TextButton.icon(
            onPressed: onPressed,
            style: TextButton.styleFrom(foregroundColor: muted),
            icon: Icon(icon, size: 18),
            label: Text(label),
          );
  }
}

class _LocalCover extends StatelessWidget {
  const _LocalCover({
    required this.image,
    required this.loader,
    required this.narrow,
    this.icon = Icons.download_done_rounded,
  });
  final ImageProvider<Object>? image;
  final DownloadCoverLoader loader;
  final bool narrow;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final width = narrow ? 96.0 : 160.0;
    final edge = (width * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(
      1,
      640,
    );
    final placeholder = ColoredBox(
      color: scheme.surfaceContainerHigh,
      child: Icon(icon, color: scheme.primary),
    );
    final local = image;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: width,
        height: narrow ? 54 : 90,
        child: local == null
            ? placeholder
            : DownloadLocalCover(
                loader: loader,
                image: ResizeImage(
                  local,
                  width: edge,
                  height: edge,
                  policy: ResizeImagePolicy.fit,
                ),
                placeholder: placeholder,
              ),
      ),
    );
  }
}
