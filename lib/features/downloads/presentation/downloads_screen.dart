import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:path/path.dart' as p;

import '../../../core/presentation/television_scope.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../domain/app_failure.dart';
import '../../../shared/ui/app_transitions.dart';
import '../../../shared/ui/app_cover_image.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/page_tab_style.dart';
import '../../../shared/ui/page_toolbar.dart';
import '../../../shared/ui/paging_tab_strip.dart';
import '../../../shared/ui/scroll_collapsing_header.dart';
import '../../../shared/ui/smooth_scroll_behavior.dart';
import '../../../shared/ui/state_view.dart';
import '../../../shared/ui/television_text_field.dart';
import '../application/download_controller.dart';
import '../domain/download_models.dart';
import '../domain/offline_library.dart';
import 'completed_downloads.dart';
import 'download_destination_dialog.dart';
import 'download_labels.dart';
import 'download_list_view.dart';
import 'download_local_cover.dart';

final class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({
    super.key,
    this.onPlay,
    this.onOpenDirectory,
    this.allowCustomDirectory = false,
    this.coverProvider,
    this.showHeading = true,
  });

  final ValueChanged<DownloadTask>? onPlay;
  final Future<void> Function(String)? onOpenDirectory;
  final bool allowCustomDirectory;
  final ImageProvider<Object>? Function(DownloadTask)? coverProvider;
  final bool showHeading;

  @override
  Widget build(BuildContext context) => TickerMode(
    enabled: WorkspaceActivity.isVisible(context),
    child: _DownloadsContent(this),
  );
}

final class _DownloadsContent extends ConsumerStatefulWidget {
  const _DownloadsContent(this.screen);

  final DownloadsScreen screen;

  @override
  ConsumerState<_DownloadsContent> createState() => _DownloadsScreenState();
}

typedef _DownloadRow = ({String id, OfflineGroup? folder});

final class _DownloadsScreenState extends ConsumerState<_DownloadsContent> {
  final _searchController = TextEditingController();
  final _returnAnchor = FocusNode(canRequestFocus: false);
  int? _folderIndex;
  final _scrollController = HeaderScrollController();
  final _coverLoader = DownloadCoverLoader();
  bool _completed = false;
  DownloadCategory _category = DownloadCategory.all;
  String _query = '';
  String _normalizedQuery = '';
  DownloadQueueStructure? _shownStructure;
  bool _shownCompleted = false;
  DownloadCategory _shownCategory = DownloadCategory.all;
  String _shownQuery = '';
  (String, String)? _openFolder;
  OfflineLibrary? _shownLibrary;
  List<_DownloadRow> _shown = const [];
  Map<String, int> _shownIndices = const {};

  List<_DownloadRow> _shownEntries(
    DownloadQueueStructure structure,
    OfflineLibrary? library,
  ) {
    if (identical(_shownStructure, structure) &&
        identical(_shownLibrary, library) &&
        _shownCompleted == _completed &&
        _shownCategory == _category &&
        _shownQuery == _normalizedQuery) {
      return _shown;
    }
    _shownStructure = structure;
    _shownLibrary = library;
    _shownCompleted = _completed;
    _shownCategory = _category;
    _shownQuery = _normalizedQuery;
    final group = _completed ? structure.completed : structure.queued;
    final filterCategory = _completed && _category != DownloadCategory.all;
    final rows = <_DownloadRow>[];
    final seen = <String>{};
    for (final entry in group) {
      if (filterCategory && entry.category != _category) continue;
      final work = library?.find(entry.id)?.group;
      final folder = work != null && work.showFolder ? work : null;
      if (folder != null && seen.contains(folder.id)) continue;
      if (_normalizedQuery.isNotEmpty &&
          !entry.searchText.contains(_normalizedQuery) &&
          !(folder?.title.toLowerCase().contains(_normalizedQuery) ?? false)) {
        continue;
      }
      if (folder != null) seen.add(folder.id);
      rows.add((id: folder?.id ?? entry.id, folder: folder));
    }
    _shown = rows;
    _shownIndices = {
      for (var index = 0; index < _shown.length; index++)
        _shown[index].id: index + 3,
    };
    return _shown;
  }

  DownloadTask? _task(String id) =>
      ref.read(downloadQueueIndexProvider).tasksById[id];

  void _filter(String text) {
    if (_query == text) return;
    setState(() {
      _query = text;
      _normalizedQuery = text.trim().toLowerCase();
    });
  }

  @override
  void dispose() {
    _returnAnchor.dispose();
    _coverLoader.dispose();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } on AppFailure catch (error) {
      if (mounted) _notice(error.message);
    } catch (_) {
      if (mounted) _notice('操作失败，请重试');
    }
  }

  void _notice(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _remove(DownloadTask task) async {
    final source = ref.read(downloadSourceRepositoryProvider);
    final epoch = source.sessionEpoch;
    final deleteFiles = await showAppDialog<bool>(
      context: context,
      builder: (_) => _DeleteTaskDialog(task: task),
    );
    if (deleteFiles == null ||
        !mounted ||
        _task(task.id)?.scope != task.scope ||
        ref.read(downloadSourceRepositoryProvider).sessionEpoch != epoch) {
      return;
    }
    await _run(
      () => ref
          .read(downloadControllerProvider.notifier)
          .remove(task.id, deleteFiles: deleteFiles),
    );
  }

  Widget _fileCard(
    DownloadTask task,
    String title,
    double cardWidth, {
    String? subtitle,
  }) {
    final screen = widget.screen;
    final id = task.id;
    return CompletedDownloadCard(
      task: task,
      title: title,
      subtitle: subtitle,
      cardWidth: cardWidth,
      coverLoader: _coverLoader,
      coverProvider: screen.coverProvider,
      onPlay: screen.onPlay == null
          ? null
          : () {
              final current = _task(id);
              if (current != null) screen.onPlay?.call(current);
            },
      onOpenDirectory: screen.onOpenDirectory == null
          ? null
          : () => _run(() async {
              final current = _task(id);
              if (current != null) {
                await screen.onOpenDirectory?.call(current.directory);
              }
            }),
      onRemove: () {
        final current = _task(id);
        if (current != null) _remove(current);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = widget.screen;
    final tv = TelevisionScope.active(context);
    final source = tv ? ref.watch(downloadSourceRepositoryProvider) : null;
    final epoch = source?.sessionEpoch;
    _scrollController.configure(
      context,
      active: WorkspaceActivity.isActive(context),
    );
    final (initialized, failure, ordinaryFallback) = ref.watch(
      downloadControllerProvider.select(
        (state) =>
            (state.initialized, state.failure, state.hasOrdinaryFallback),
      ),
    );
    final structure = ref.watch(
      downloadQueueIndexProvider.select((index) => index.structure),
    );
    final controller = ref.read(downloadControllerProvider.notifier);
    // The repository exposes only the current account's queue.
    final scope = structure.completed.firstOrNull?.scope;
    final library = _completed && scope != null
        ? ref.watch(offlineLibraryProvider(scope))
        : null;
    if (_openFolder != null) {
      final folder = library?.groups
          .where(
            (group) => (scope, group.id) == _openFolder && group.showFolder,
          )
          .firstOrNull;
      if (folder != null && library != null) {
        return DownloadGroupDetails(
          group: folder,
          library: library,
          fileBuilder: _fileCard,
          onBack: () => setState(() => _openFolder = null),
        );
      }
      // Removed, regrouped or no longer visible after an account switch.
      _openFolder = null;
    }
    final shown = _shownEntries(structure, library);
    final restore = tv && shown.isNotEmpty
        ? _folderIndex?.clamp(0, shown.length - 1)
        : null;
    _folderIndex = null;
    if (restore != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            _openFolder != null ||
            !WorkspaceActivity.isActive(context) ||
            ModalRoute.isCurrentOf(context) == false) {
          return;
        }
        _returnAnchor.traversalDescendants.firstOrNull?.requestFocus();
      });
    }
    final activeCount = structure.activeCount;
    final resumableCount = structure.resumableCount;

    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            // The TV rail already identifies Downloads. Keep search left of
            // refresh/settings and the destructive actions on the far right.
            final standalone = screen.showHeading && !tv;
            final integrated =
                standalone && PageToolbarLeading.integratedOf(context);
            final showHeading = standalone && !integrated;
            final actionsInHeading = showHeading && constraints.maxWidth >= 600;
            final actions = [
              IconButton(
                tooltip: '刷新下载',
                onPressed: () => _run(controller.refresh),
                icon: const Icon(Icons.refresh_rounded),
              ),
              IconButton(
                tooltip: '下载设置',
                onPressed: () => showAppDialog<void>(
                  context: context,
                  builder: (_) => _DownloadSettingsDialog(
                    preferences: ref
                        .read(downloadControllerProvider)
                        .preferences,
                    allowCustomDirectory: screen.allowCustomDirectory,
                  ),
                ),
                icon: const Icon(Icons.settings_outlined),
              ),
            ];
            final tabs = ContentTransition.arrival(
              part: ArrivalPart.header,
              child: ScrollConfiguration(
                behavior: const SmoothScrollBehavior(
                  horizontalMouseWheel: true,
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: PagingTabStrip<bool>(
                    tabs: const [false, true],
                    value: _completed,
                    onSelected: (value) => setState(() => _completed = value),
                    filledSelection: integrated,
                    spacing: integrated ? 1 : 3,
                    unselectedColor: integrated
                        ? theme.colorScheme.onSurfaceVariant
                        : null,
                    buttonStyle: integrated
                        ? PageTabStyle.integratedButtonStyle(context)
                        : PageTabStyle.buttonStyle(context),
                    labelBuilder: (context, completedTab) => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        PageTabStyle.label(
                          completedTab ? '已完成' : '队列',
                          icon: completedTab
                              ? Icons.download_done_rounded
                              : Icons.downloading_rounded,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${completedTab ? structure.completed.length : structure.queued.length}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showHeading)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text('下载', style: theme.textTheme.titleLarge),
                        ),
                        if (actionsInHeading) ...actions,
                      ],
                    ),
                  ),
                SizedBox(
                  height: integrated
                      ? PageTabStyle.integratedBarHeight
                      : PageTabStyle.barHeight,
                  child: Row(
                    children: [
                      Expanded(
                        child: integrated
                            ? CustomSingleChildLayout(
                                delegate: ToolbarLayout.tabs(
                                  context,
                                  constraints.maxWidth,
                                ),
                                child: tabs,
                              )
                            : tabs,
                      ),
                      if (tv) ...[
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth < 460 ? 48 : 140,
                          ),
                          child: TelevisionTextField(
                            controller: _searchController,
                            label: _completed ? '搜索合集、标题或分集' : '搜索标题或分集',
                            autofocus: restore == null,
                            onSearch: _filter,
                            stillCurrent: () =>
                                mounted &&
                                ref
                                        .read(downloadSourceRepositoryProvider)
                                        .sessionEpoch ==
                                    epoch,
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      if (!actionsInHeading) ...[
                        ...actions,
                        const SizedBox(width: 12),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        const Divider(height: 1),
        AppReveal(
          child: !_completed
              ? null
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: PagingTabStrip<DownloadCategory>(
                    tabs: DownloadCategory.values,
                    value: _category,
                    buttonStyle: PageTabStyle.buttonStyle(
                      context,
                      fontSize: 14,
                    ),
                    onSelected: (category) =>
                        setState(() => _category = category),
                    labelBuilder: (_, category) => Text(category.label),
                  ),
                ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cardWidth = DownloadListView.cardWidth(
                constraints.maxWidth,
              );
              final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
              return DownloadListView(
                key: const PageStorageKey('download-overview'),
                reuseExtents: _completed,
                controller: _scrollController,
                itemCount: shown.length + 3,
                findChildIndexCallback: (key) => switch (key) {
                  ValueKey<int>(:final value) => value,
                  ValueKey<String>(:final value) => _shownIndices[value],
                  _ => null,
                },
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return LayoutBuilder(
                      key: const ValueKey(0),
                      builder: (context, constraints) {
                        final search = ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 360),
                          child: TextField(
                            controller: _searchController,
                            onChanged: _filter,
                            decoration: InputDecoration(
                              prefixIcon: const Icon(Icons.search, size: 20),
                              hintText: _completed ? '搜索合集、标题或分集' : '搜索标题或分集',
                            ),
                          ),
                        );
                        final actions = Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            OutlinedButton.icon(
                              onPressed: activeCount == 0
                                  ? null
                                  : () => _run(controller.pauseAll),
                              icon: const Icon(Icons.pause_rounded, size: 18),
                              label: const Text('全部暂停'),
                            ),
                            OutlinedButton.icon(
                              onPressed: resumableCount == 0
                                  ? null
                                  : () => _run(controller.resumeAll),
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                              ),
                              label: const Text('全部继续'),
                            ),
                          ],
                        );
                        if (tv) {
                          return _completed ? const SizedBox.shrink() : actions;
                        }
                        final textScale =
                            MediaQuery.textScalerOf(context).scale(14) / 14;
                        if (_completed) {
                          return Align(
                            alignment: Alignment.centerLeft,
                            child: search,
                          );
                        }
                        if (constraints.maxWidth >= 720 * textScale) {
                          return Row(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: search,
                                ),
                              ),
                              const SizedBox(width: 16),
                              actions,
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: search,
                            ),
                            const SizedBox(height: 8),
                            actions,
                          ],
                        );
                      },
                    );
                  }
                  if (index == 1) {
                    return const _DownloadTransferredLabel(key: ValueKey(1));
                  }
                  if (index == 2) {
                    return Column(
                      key: const ValueKey(2),
                      children: [
                        if (!_completed && ordinaryFallback)
                          const Text('部分下载已切回普通线路，可能消耗通用流量'),
                        if (!initialized)
                          const SizedBox(
                            height: 260,
                            child: StateView.loading(),
                          )
                        else if (failure != null)
                          SizedBox(
                            height: 180,
                            child: StateView.error(
                              message: failure.message,
                              onAction: () => _run(controller.refresh),
                            ),
                          ),
                        if (initialized && shown.isEmpty)
                          SizedBox(
                            height: 240,
                            child: StateView.empty(
                              message: _query.isNotEmpty
                                  ? '没有匹配的下载任务'
                                  : _completed
                                  ? _category == DownloadCategory.all
                                        ? '还没有已完成的下载'
                                        : '还没有已完成的${_category.label}下载'
                                  : '还没有下载任务',
                              icon: Icons.download_outlined,
                            ),
                          ),
                      ],
                    );
                  }
                  final row = shown[index - 3];
                  final id = row.id;
                  Widget padded(Widget child) => Padding(
                    key: ValueKey(id),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: tv
                        ? Focus(
                            canRequestFocus: false,
                            focusNode: index - 3 == restore
                                ? _returnAnchor
                                : null,
                            child: child,
                          )
                        : child,
                  );
                  if (row.folder case final folder? when library != null) {
                    return padded(
                      DownloadGroupCard(
                        group: folder,
                        narrow: cardWidth < 480,
                        library: library,
                        coverLoader: _coverLoader,
                        coverProvider: screen.coverProvider,
                        onOpen: () {
                          if (tv) _folderIndex = index - 3;
                          FocusScope.of(context).unfocus();
                          setState(
                            () => _openFolder = (
                              folder.entries.first.task.scope,
                              folder.id,
                            ),
                          );
                        },
                      ),
                    );
                  }
                  if (library != null) {
                    final task = _task(id);
                    if (task == null) return const SizedBox.shrink();
                    final item = task.item;
                    final group = library.find(id)?.group;
                    final subtitle =
                        group != null && library.isMultipart(group, item)
                        ? downloadPartLabel(item)
                        : item.part.title;
                    return padded(
                      _fileCard(
                        task,
                        item.video.title,
                        cardWidth,
                        subtitle: subtitle,
                      ),
                    );
                  }
                  return padded(
                    _DownloadTaskRow(
                      id: id,
                      narrow: cardWidth < 480,
                      inlineActions: cardWidth >= 640 * textScale,
                      onPause: () => _run(() => controller.pause(id)),
                      onResume: () => _run(() => controller.resume(id)),
                      onRemove: () {
                        final task = _task(id);
                        if (task != null) _remove(task);
                      },
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

final class _DownloadTransferredLabel extends ConsumerWidget {
  const _DownloadTransferredLabel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transferred = ref.watch(
      downloadQueueIndexProvider.select((index) => index.transferredBytes),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 16),
      child: Text(
        '已传输 ${downloadByteText(transferred)}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

final class _DownloadTaskRow extends ConsumerWidget {
  const _DownloadTaskRow({
    required this.id,
    required this.narrow,
    required this.inlineActions,
    required this.onPause,
    required this.onResume,
    required this.onRemove,
  });

  final String id;
  final bool narrow, inlineActions;
  final VoidCallback onPause, onResume, onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final details = ref.watch(
      downloadQueueIndexProvider.select((index) {
        final task = index.tasksById[id];
        return task == null ? null : _DownloadCardDetails(task);
      }),
    );
    if (details == null) return const SizedBox.shrink();
    return _DownloadTaskCard(
      task: details.task,
      narrow: narrow,
      inlineActions: inlineActions,
      onPause: onPause,
      onResume: onResume,
      onRemove: onRemove,
    );
  }
}

/// A byte or speed update has no effect on the card's static content.
final class _DownloadCardDetails {
  const _DownloadCardDetails(this.task);

  final DownloadTask task;

  Object get _fields => (
    task.id,
    task.scope,
    task.directory,
    task.item,
    task.selection,
    task.video,
    task.audioQuality,
    task.status,
    task.failure,
  );

  @override
  bool operator ==(Object other) =>
      other is _DownloadCardDetails &&
      _fields == other._fields &&
      listEquals(task.warnings, other.task.warnings);

  @override
  int get hashCode => Object.hash(_fields, Object.hashAll(task.warnings));
}

final class _DownloadTaskCard extends StatelessWidget {
  const _DownloadTaskCard({
    required this.task,
    required this.narrow,
    required this.inlineActions,
    required this.onPause,
    required this.onResume,
    required this.onRemove,
  });

  final DownloadTask task;
  final bool narrow, inlineActions;
  final VoidCallback onPause, onResume, onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = switch (task.status) {
      DownloadStatus.queued => '等待下载',
      DownloadStatus.resolving => '解析中',
      DownloadStatus.downloading => '下载中',
      DownloadStatus.verifying => '正在保存',
      DownloadStatus.muxing => '合并中',
      DownloadStatus.paused => '已暂停',
      DownloadStatus.failed => '下载失败',
      DownloadStatus.completed => '已完成',
    };
    final statusIcon = switch (task.status) {
      DownloadStatus.queued => Icons.schedule_rounded,
      DownloadStatus.resolving => Icons.link_rounded,
      DownloadStatus.downloading => Icons.downloading_rounded,
      DownloadStatus.verifying => Icons.fact_check_outlined,
      DownloadStatus.muxing => Icons.merge_rounded,
      DownloadStatus.paused => Icons.pause_rounded,
      DownloadStatus.failed => Icons.error_outline_rounded,
      DownloadStatus.completed => Icons.check_circle_outline_rounded,
    };
    final statusColor = switch (task.status) {
      DownloadStatus.failed => scheme.error,
      DownloadStatus.paused || DownloadStatus.queued => scheme.onSurfaceVariant,
      _ => scheme.primary,
    };
    final statusBackground = switch (task.status) {
      DownloadStatus.failed => scheme.errorContainer,
      DownloadStatus.paused ||
      DownloadStatus.queued => scheme.surfaceContainerHigh,
      _ => scheme.primaryContainer,
    };
    final coverWidth = narrow ? 96.0 : 160.0;
    final coverPlaceholder = ColoredBox(
      color: scheme.surfaceContainerHigh,
      child: Icon(Icons.download_done_rounded, color: scheme.primary),
    );
    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: coverWidth,
        height: narrow ? 54 : 90,
        child: task.item.video.coverUrl.isEmpty
            ? coverPlaceholder
            : AppCoverImage(
                url: task.item.video.coverUrl,
                errorBuilder: (_, _, _) => ColoredBox(
                  color: scheme.surfaceContainerHigh,
                  child: const Icon(Icons.movie_outlined),
                ),
              ),
      ),
    );
    final transferDetails = _DownloadTransferDetails(
      taskId: task.id,
      showSpeed: task.status == DownloadStatus.downloading,
      badge: ContentTransition(
        identity: task.status,
        motion: ContentMotion.label,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: statusBackground,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(statusIcon, size: 14, color: statusColor),
                const SizedBox(width: 5),
                Text(
                  status,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: statusColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 4,
      alignment: WrapAlignment.end,
      children: [
        if (task.active)
          TextButton.icon(
            onPressed: onPause,
            icon: const Icon(Icons.pause_rounded, size: 18),
            label: const Text('暂停'),
          ),
        if (task.status == DownloadStatus.paused ||
            task.status == DownloadStatus.failed)
          TextButton.icon(
            onPressed: onResume,
            icon: Icon(
              task.status == DownloadStatus.failed
                  ? Icons.refresh_rounded
                  : Icons.play_arrow_rounded,
              size: 18,
            ),
            label: Text(task.status == DownloadStatus.failed ? '重试' : '继续'),
          ),
        TextButton.icon(
          onPressed: onRemove,
          style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
          icon: const Icon(Icons.delete_outline_rounded, size: 18),
          label: const Text('删除任务'),
        ),
      ],
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: DownloadListView.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                cover,
                SizedBox(width: narrow ? 12 : 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.item.video.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        task.item.part.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                      if (!narrow) ...[
                        const SizedBox(height: 10),
                        _DownloadFormatLabels(task: task),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (narrow) ...[
              const SizedBox(height: 12),
              _DownloadFormatLabels(task: task),
            ],
            const SizedBox(height: 12),
            if (inlineActions)
              Row(
                children: [
                  Expanded(child: transferDetails),
                  const SizedBox(width: 12),
                  actions,
                ],
              )
            else
              transferDetails,
            const SizedBox(height: 10),
            _DownloadProgressIndicator(
              taskId: task.id,
              status: task.status,
              color: statusColor,
            ),
            if (task.failure case final failure?) ...[
              const SizedBox(height: 10),
              Text(
                failure.message,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ],
            for (final warning in task.warnings)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('提示：$warning', style: theme.textTheme.bodySmall),
              ),
            if (!inlineActions) ...[
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 6),
              Align(alignment: Alignment.centerRight, child: actions),
            ],
          ],
        ),
      ),
    );
  }
}

final class _DownloadTransferDetails extends ConsumerWidget {
  const _DownloadTransferDetails({
    required this.taskId,
    required this.showSpeed,
    required this.badge,
  });

  final String taskId;
  final bool showSpeed;
  final Widget badge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (downloaded, total, speed) = ref.watch(
      downloadQueueIndexProvider.select((index) {
        final task = index.tasksById[taskId];
        return (
          task?.downloadedBytes ?? 0,
          task?.totalBytes,
          showSpeed ? task?.bytesPerSecond ?? 0 : 0,
        );
      }),
    );
    final theme = Theme.of(context);
    final bytes = downloadByteText(downloaded);
    return Wrap(
      spacing: 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        badge,
        Text(
          total == null ? bytes : '$bytes / ${downloadByteText(total)}',
          style: theme.textTheme.bodySmall,
        ),
        if (speed > 0)
          Text(
            '${downloadByteText(speed)}/s',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
      ],
    );
  }
}

final class _DownloadProgressIndicator extends ConsumerWidget {
  const _DownloadProgressIndicator({
    required this.taskId,
    required this.status,
    required this.color,
  });

  final String taskId;
  final DownloadStatus status;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(
      downloadQueueIndexProvider.select((index) {
        final task = index.tasksById[taskId];
        return status == DownloadStatus.muxing
            ? task?.muxProgress
            : task?.progress;
      }),
    );
    return LinearProgressIndicator(
      minHeight: 4,
      borderRadius: BorderRadius.circular(4),
      color: color,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      value:
          progress ??
          switch (status) {
            DownloadStatus.resolving ||
            DownloadStatus.downloading ||
            DownloadStatus.verifying ||
            DownloadStatus.muxing => null,
            _ => 0,
          },
    );
  }
}

final class _DownloadFormatLabels extends StatelessWidget {
  const _DownloadFormatLabels({required this.task});

  final DownloadTask task;

  @override
  Widget build(BuildContext context) => Text(
    downloadFormatText(task),
    style: Theme.of(context).textTheme.bodySmall,
  );
}

final class _DeleteTaskDialog extends StatefulWidget {
  const _DeleteTaskDialog({required this.task});
  final DownloadTask task;
  @override
  State<_DeleteTaskDialog> createState() => _DeleteTaskDialogState();
}

final class _DeleteTaskDialogState extends State<_DeleteTaskDialog> {
  bool _deleteFiles = false;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('删除下载任务'),
    scrollable: TelevisionScope.active(context),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.task.item.video.title} · ${widget.task.item.part.title}',
          ),
          const SizedBox(height: 12),
          if (TelevisionScope.active(context))
            Text(_deleteFiles ? '将移除记录并删除对应文件，无法撤销' : '仅移除任务记录，保留下载文件'),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('同时删除已下载文件'),
            value: _deleteFiles,
            onChanged: (value) => setState(() => _deleteFiles = value ?? false),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        autofocus: TelevisionScope.active(context),
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _deleteFiles),
        child: const Text('删除任务'),
      ),
    ],
  );
}

final class _DownloadSettingsDialog extends ConsumerStatefulWidget {
  const _DownloadSettingsDialog({
    required this.preferences,
    required this.allowCustomDirectory,
  });
  final DownloadPreferences preferences;
  final bool allowCustomDirectory;
  @override
  ConsumerState<_DownloadSettingsDialog> createState() =>
      _DownloadSettingsDialogState();
}

final class _DownloadSettingsDialogState
    extends ConsumerState<_DownloadSettingsDialog> {
  late int _concurrency = widget.preferences.concurrency.clamp(1, 3);
  late final TextEditingController _directory = TextEditingController(
    text: widget.preferences.directory ?? '',
  );
  bool _picking = false;
  bool _saving = false;
  VoidCallback? _discardSelection;
  String? _error;

  @override
  void dispose() {
    _discardSelection?.call();
    _directory.dispose();
    super.dispose();
  }

  Future<void> _pickDirectory(DownloadDirectoryChooser picker) async {
    if (_picking || _saving) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final current = _directory.text.trimLeft();
      final selected = await picker.pick(
        View.of(context).viewId,
        p.isAbsolute(current) ? current : null,
      );
      if (selected == null) return;
      if (picker.discard case final discard?) {
        if (!mounted) {
          await discard(selected);
          return;
        }
        _discardSelection = () => unawaited(discard(selected));
      }
      if (mounted) _directory.text = selected;
    } on AppFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    if (_picking || _saving) return;
    // Trailing spaces can be part of a directory name returned by the picker.
    final value = _directory.text.trimLeft();
    if (widget.allowCustomDirectory &&
        value.isNotEmpty &&
        !p.isAbsolute(value)) {
      setState(() => _error = '请输入绝对路径');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(downloadControllerProvider.notifier)
          .updatePreferences(
            DownloadPreferences(
              concurrency: _concurrency,
              directory: widget.allowCustomDirectory && value.isNotEmpty
                  ? value
                  : null,
            ),
          );
      if (mounted) Navigator.pop(context);
    } on AppFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _directoryField() {
    final picker = ref.watch(downloadDirectoryPickerProvider);
    final busy = _saving || _picking;
    final choose = picker == null || busy ? null : () => _pickDirectory(picker);
    if (picker?.pickerOnly ?? false) {
      // Show a folder name, not the provider's internal sandbox path.
      final selected = _directory.text;
      return ListTile(
        contentPadding: EdgeInsets.zero,
        enabled: !busy,
        onTap: choose,
        leading: const Icon(Icons.folder_open),
        title: const Text('自定义下载目录'),
        subtitle: Text(selected.isEmpty ? '点击选择文件夹' : p.basename(selected)),
        trailing: selected.isEmpty
            ? null
            : IconButton(
                tooltip: '恢复默认目录',
                onPressed: busy
                    ? null
                    : () => setState(() {
                        _directory.clear();
                        _error = null;
                      }),
                icon: const Icon(Icons.clear),
              ),
      );
    }
    return TextField(
      controller: _directory,
      readOnly: busy,
      decoration: InputDecoration(
        labelText: '自定义下载目录',
        hintText: '留空使用默认目录',
        suffixIcon: picker == null
            ? null
            : IconButton(
                tooltip: '选择下载目录',
                onPressed: choose,
                icon: const Icon(Icons.folder_open),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('下载设置'),
    scrollable: true,
    content: SizedBox(
      width: 400,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('同时下载任务数'),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('1')),
              ButtonSegment(value: 2, label: Text('2')),
              ButtonSegment(value: 3, label: Text('3')),
            ],
            selected: {_concurrency},
            onSelectionChanged: _saving
                ? null
                : (value) => setState(() => _concurrency = value.first),
          ),
          const SizedBox(height: 16),
          if (ref.watch(publicDownloadStorageProvider) != null)
            TextButton.icon(
              onPressed: _saving
                  ? null
                  : () async {
                      try {
                        await chooseDownloadDestination(
                          context,
                          ref,
                          force: true,
                        );
                      } on AppFailure catch (e) {
                        if (mounted) setState(() => _error = e.message);
                      }
                    },
              icon: const Icon(Icons.folder_open),
              label: const Text('公共下载位置（更改仅影响新任务）'),
            )
          else if (ref.watch(autoImportDownloadsToPhotosProvider))
            const Text('默认保存在「文件」中 BiliSail 的离线文件夹。更改目录只影响新任务。兼容的合并视频会另存到相册。')
          else
            const Text('默认保存在应用的离线文件夹。目录变更只影响之后新增的任务。'),
          if (widget.allowCustomDirectory) ...[
            const SizedBox(height: 12),
            if (TelevisionScope.active(context))
              TelevisionTextField(controller: _directory, label: '自定义下载目录')
            else
              _directoryField(),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        autofocus: TelevisionScope.active(context),
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _saving || _picking ? null : _save,
        child: Text(_saving ? '保存中…' : '保存'),
      ),
    ],
  );
}
