import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_requests.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/video.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/responsive_card_grid.dart';
import '../../../shared/ui/video_card_interaction_scope.dart';
import '../../../shared/ui/workspace_link.dart';
import '../../video/application/watch_later_queue_registry.dart';
import '../../video/domain/video_actions_repository.dart';
import '../../video/domain/video_card_interactions.dart';
import '../application/favorite_playback_queue.dart';
import '../application/home_controller.dart';
import '../application/watch_later_removal_controller.dart';
import '../domain/home_channel.dart';
import '../domain/home_repository.dart';

bool openWatchLaterQueue(
  BuildContext context,
  WidgetRef ref,
  List<HomeEntry> entries, {
  VideoId? initial,
}) {
  final queue = ref
      .read(watchLaterQueueRegistryProvider)
      .capture(
        scope: ref.read(homeRepositoryProvider).accountScope,
        sessionEpoch: ref.read(sessionEpochProvider)(),
        items: homeQueueItems(
          initial == null ? entries.where((entry) => !entry.isPgc) : entries,
        ),
      );
  if (queue == null) return false;
  final id = initial ?? queue.items.first.video.id;
  if (queue.indexOf(id) < 0) return false;
  context.openWorkspaceLink('/video/${id.value}?queue=${queue.id}');
  return true;
}

final class WatchLaterToolbar extends ConsumerWidget {
  const WatchLaterToolbar({
    super.key,
    required this.tabs,
    required this.section,
    required this.signedIn,
    required this.active,
  });

  final Widget tabs;
  final String section;
  final bool signedIn, active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = signedIn ? ref.watch(homeRepositoryProvider) : null;
    final scope = repository?.accountScope;
    final entries = scope == null
        ? null
        : ref.watch(
            homeControllerProvider((
              channel: HomeChannel.watchLater,
              section: section,
              scope: scope,
              folderId: null,
            )).select((feed) => feed.items.asData?.value),
          );
    final state = scope == null
        ? null
        : ref.watch(watchLaterRemovalProvider(scope));
    final enabled =
        active &&
        WorkspaceActivity.isActive(context) &&
        scope != null &&
        scope.startsWith('user:') &&
        entries != null &&
        state?.busy == false;
    // Even an empty unfinished tab can have completed videos in the full list.
    final canClear =
        enabled &&
        repository is HomeWatchLaterCleanupRepository &&
        (section != '全部' || entries.isNotEmpty);
    final canPlay =
        enabled &&
        entries.any(
          (item) =>
              item.kind == HomeEntryKind.video &&
              !item.isPgc &&
              VideoId(item.bvid ?? '').isValid,
        );
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = cardGridHorizontalInset(constraints.maxWidth);
        final labels =
            constraints.maxWidth - 2 * inset >=
            560 * MediaQuery.textScalerOf(context).scale(14) / 14;
        Widget action(
          String label,
          IconData icon,
          VoidCallback? onPressed, {
          bool danger = false,
          bool busy = false,
        }) {
          final color = danger ? Theme.of(context).colorScheme.error : null;
          final child = busy
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(icon);
          return labels
              ? TextButton.icon(
                  onPressed: onPressed,
                  icon: child,
                  label: Text(label),
                  style: TextButton.styleFrom(
                    foregroundColor: color,
                    minimumSize: const Size(48, 48),
                    visualDensity: VisualDensity.standard,
                  ),
                )
              : IconButton(
                  tooltip: label,
                  icon: child,
                  color: color,
                  onPressed: onPressed,
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  visualDensity: VisualDensity.standard,
                );
        }

        return Padding(
          padding: EdgeInsets.fromLTRB(inset, 8, inset, 0),
          child: Row(
            children: [
              Expanded(child: tabs),
              if (signedIn) ...[
                action(
                  '一键清空',
                  Icons.delete_sweep_outlined,
                  canClear
                      ? () => _confirm(context, ref, scope, WatchLaterClear.all)
                      : null,
                  danger: true,
                  busy: state?.clearing == WatchLaterClear.all,
                ),
                action(
                  '清理已观看',
                  Icons.playlist_remove,
                  canClear
                      ? () => _confirm(
                          context,
                          ref,
                          scope,
                          WatchLaterClear.watched,
                        )
                      : null,
                  busy: state?.clearing == WatchLaterClear.watched,
                ),
                action(
                  '观看全部',
                  Icons.playlist_play,
                  canPlay
                      ? () => openWatchLaterQueue(context, ref, entries)
                      : null,
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirm(
    BuildContext context,
    WidgetRef ref,
    String scope,
    WatchLaterClear mode,
  ) async {
    final epoch = ref.read(sessionEpochProvider)();
    bool current() =>
        WorkspaceActivity.isActive(context) &&
        ref.read(homeRepositoryProvider).accountScope == scope &&
        ref.read(sessionEpochProvider)() == epoch;
    final all = mode == WatchLaterClear.all;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(all ? '清空稍后再看？' : '清理已观看？'),
        content: Text(
          all
              ? '将移除当前账号稍后再看中的全部视频，包括未看完的视频。此操作无法撤销。'
              : '将从当前账号的稍后再看中移除已看完的视频，保留未看完的视频。此操作无法撤销。',
        ),
        actions: [
          TextButton(
            autofocus: TelevisionScope.active(context),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(all ? '确认清空' : '确认清理'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted || !current()) return;
    final operations = VideoCardInteractionScope.maybeOf(context)?.interactions;
    final sync = operations is VideoCardWatchLaterRemovalSync
        ? operations as VideoCardWatchLaterRemovalSync
        : null;
    String message;
    try {
      final cleared = await ref
          .read(watchLaterRemovalProvider(scope).notifier)
          .clear(mode);
      if (!cleared) return;
      sync?.invalidateWatchLaterMembership(clearedAll: all);
      message = all ? '已清空稍后再看' : '已清理已看完的视频';
    } on UnknownWriteOutcome {
      sync?.invalidateWatchLaterMembership(clearedAll: false);
      message = '清理结果暂时无法确认，请刷新稍后再看列表核对';
    } on AppFailure catch (failure) {
      if (failure.kind == AppFailureKind.cancelled) return;
      message = failure.message;
    }
    if (context.mounted && current()) showAppNotice(context, message);
  }
}
