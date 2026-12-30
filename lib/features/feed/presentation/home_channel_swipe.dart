import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/workspace_activity.dart';
import '../../../shared/ui/retained_tab_view.dart';
import '../../../shared/ui/retained_page_layout.dart';
import '../domain/home_channel.dart';

typedef HomeChannelPageBuilder = RetainedTabPageBuilder<HomeChannel>;

/// Each primary destination owns an isolated pager and retains visited pages.
final class HomeChannelSwipe extends StatefulWidget {
  const HomeChannelSwipe({
    super.key,
    required this.channel,
    required this.onChanged,
    required this.pageBuilder,
    this.pageConfiguration,
    this.animateSelection,
    this.channelGroups,
  });

  final HomeChannel channel;
  final ValueChanged<HomeChannel> onChanged;
  final HomeChannelPageBuilder pageBuilder;
  final Object? pageConfiguration;
  final TabSelectionAnimation<HomeChannel>? animateSelection;
  final List<List<HomeChannel>>? channelGroups;

  @override
  State<HomeChannelSwipe> createState() => _HomeChannelSwipeState();
}

final class _HomeChannelSwipeState extends State<HomeChannelSwipe> {
  final _selections = <HomeChannel, HomeChannel>{};
  final _progress = <HomeChannel, TabPagingProgress>{};

  // Reordering a tab to the front must not replace the retained pager.
  HomeChannel _groupId(List<HomeChannel> group) {
    if (group.contains(HomeChannel.recommended)) return HomeChannel.recommended;
    if (group.contains(HomeChannel.dynamic)) return HomeChannel.dynamic;
    return group.first;
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.channel == HomeChannel.ranking
        ? HomeChannel.popular
        : widget.channel;
    final groups = widget.channelGroups ?? [HomeChannel.primaryValues];
    final selectedGroup = _groupId(
      groups.firstWhere((group) => group.contains(selected)),
    );
    _selections[selectedGroup] = selected;
    final sharedProgress = TabPagingScope.maybeOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final (id, group) in groups.map(
          (group) => (_groupId(group), group),
        ))
          if (_selections[id] case final previous?)
            Offstage(
              key: ValueKey(('home-channel-group', id)),
              offstage: id != selectedGroup,
              child: _ChannelGroupActivity(
                selected: id == selectedGroup,
                child: RetainedTabView<HomeChannel>(
                  tabs: group,
                  value: group.contains(previous) ? previous : id,
                  progress: id == selectedGroup && sharedProgress != null
                      ? sharedProgress
                      : _progress.putIfAbsent(id, () => TabPagingProgress(0)),
                  onChanged: (channel) {
                    if (id == selectedGroup &&
                        (context
                                .getInheritedWidgetOfExactType<
                                  WorkspaceActivity
                                >()
                                ?.active ??
                            true)) {
                      widget.onChanged(channel);
                    }
                  },
                  animateSelection: widget.animateSelection,
                  pageBuilder: widget.pageBuilder,
                  pageConfiguration: widget.pageConfiguration,
                  viewKey: const ValueKey('home-channel-swipe'),
                ),
              ),
            ),
      ],
    );
  }

  @override
  void dispose() {
    for (final progress in _progress.values) {
      progress.dispose();
    }
    super.dispose();
  }
}

/// Visibility changes keep the idle pager's configuration and content intact.
class _ChannelGroupActivity extends StatelessWidget {
  const _ChannelGroupActivity({required this.selected, required this.child});

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final active = selected && WorkspaceActivity.isActive(context);
    final visible = selected && WorkspaceActivity.isVisible(context);
    return WorkspaceActivity(
      active: active,
      previewing: visible && !active,
      // Offstage still allows focus on the idle pager's last selected tab.
      child: ExcludeFocus(
        excluding: !active,
        child: RetainedPageLayout(visible: visible, child: child),
      ),
    );
  }
}
