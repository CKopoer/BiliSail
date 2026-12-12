import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/presentation/television_grid_focus.dart';
import '../core/presentation/television_playback_scope.dart';
import '../core/presentation/television_scope.dart';
import '../core/presentation/workspace_activity.dart';
import '../shared/ui/app_dialog.dart';
import 'workspace_navigation.dart';
import 'workspace_tabs.dart';

/// One instance per retained page. Only the visible page may move focus.
class TelevisionWorkspace extends StatefulWidget {
  const TelevisionWorkspace({
    super.key,
    required this.tab,
    required this.openPanel,
    required this.miniPlayer,
    required this.child,
  });

  final WorkspaceTab tab;
  final VoidCallback openPanel;
  final TelevisionMiniPlayerController miniPlayer;
  final Widget child;

  static TelevisionWorkspaceState of(BuildContext context) =>
      context.findAncestorStateOfType<TelevisionWorkspaceState>()!;

  static TelevisionWorkspaceState? get focused => FocusManager
      .instance
      .primaryFocus
      ?.context
      ?.findAncestorStateOfType<TelevisionWorkspaceState>();

  @override
  State<TelevisionWorkspace> createState() => TelevisionWorkspaceState();
}

class TelevisionWorkspaceState extends State<TelevisionWorkspace> {
  final _grid = TelevisionGridController();
  final _links = {
    for (final section in WorkspaceSection.values)
      section: FocusNode(debugLabel: 'TV ${section.name}'),
  };
  final _toolbar = FocusNode(debugLabel: 'TV tools');
  final _channels = FocusNode(debugLabel: 'TV channels');
  final _content = FocusNode(debugLabel: 'TV content');
  final _root = FocusNode(debugLabel: 'TV workspace');
  final _available = ValueNotifier((false, false));
  bool _active = false;
  bool _untouched = true;
  bool _visited = false;
  bool _enabled = false;
  bool _details = false;
  bool _focusPending = false;

  bool get immersive =>
      _enabled && (widget.tab.isPlayback || widget.tab.isFeatured);

  void _toggleDetails() {
    if (!mounted || !_active || !immersive) return;
    setState(() => _details = !_details);
  }

  int _generation = 0;

  WorkspaceSection get _section =>
      sectionForLocation(widget.tab.location, compact: false);

  @override
  void initState() {
    super.initState();
    _grid.onReady = _loaded;
    _grid.onAvailabilityChanged = _updateTools;
  }

  void _updateTools() {
    if (_visible) _available.value = (_grid.hasCards, _grid.canRefresh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled = TelevisionScope.active(context);
    final active = _enabled && WorkspaceActivity.isActive(context);
    if (_active == active) return;
    _active = active;
    _generation++;
    if (!active) {
      FocusManager.instance.removeListener(_recoverFocus);
      _grid.cancelCardActions();
    } else {
      FocusManager.instance.addListener(_recoverFocus);
      _activate();
    }
  }

  // A platform permission activity or a closing route can drop the focused
  // descendant after layout. Only fill an empty scope on the current page.
  void _recoverFocus() {
    if (_active && !_focusPending && _emptyScope) _activate(recover: true);
  }

  bool get _emptyScope {
    final node = FocusManager.instance.primaryFocus;
    return node == null || node is FocusScopeNode;
  }

  @override
  void didUpdateWidget(TelevisionWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab.location != oldWidget.tab.location) {
      _grid.cancelCardActions();
      _generation++;
      // A section change can detach the focused sidebar or content node.
      // Recheck focus after layout, when the new descendants are attached.
      if (_active) _activate();
    }
  }

  bool get _visible =>
      mounted && _active && ModalRoute.isCurrentOf(context) != false;

  void _activate({bool recover = false}) {
    final generation = _generation;
    _focusPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusPending = false;
      if (!_visible || generation != _generation) return;
      if (recover && !_emptyScope) return;
      _updateTools();
      final restored = _visited;
      _visited = true;
      if (_root.hasFocus && !_root.hasPrimaryFocus && !_inSidebar) return;
      if ((restored || _untouched) && _grid.restore(first: !restored)) return;
      if (!widget.tab.isBrowse && _first(_content)) return;
      _sidebar();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _loaded() {
    if (!_visible || !_untouched || (_root.hasFocus && !_inSidebar)) return;
    // Reactivating a retained page also changes availability. A card that
    // handled its own keys may already have a saved anchor.
    _grid.restore();
  }

  bool _focus(FocusNode? node) {
    if (node == null || node.context == null || !node.canRequestFocus) {
      return false;
    }
    node.requestFocus();
    return true;
  }

  bool _first(FocusNode group) => _focus(
    group.traversalDescendants.where((n) => n is! FocusScopeNode).firstOrNull,
  );

  bool _sidebar() =>
      _focus(_links[_section]) || _focus(_links[WorkspaceSection.home]);

  bool get _inSidebar => _links.values.any((node) => node.hasFocus);

  bool back({required bool home}) {
    _untouched = false;
    if (_grid.cancelCardActions()) return true;
    return home && !_inSidebar && _sidebar();
  }

  bool _boundary(TraversalDirection direction) => switch (direction) {
    TraversalDirection.left => _sidebar(),
    TraversalDirection.up =>
      _moveWithinPage(direction) ||
          _first(_channels) ||
          _first(_toolbar) ||
          _sidebar(),
    TraversalDirection.right => _first(_toolbar) || _sidebar(),
    TraversalDirection.down => _moveWithinPage(direction),
  };

  // The nearest controls can be a filter strip or a retry action inside
  // the page. Do not jump over them to the outer channel bar.
  bool _moveWithinPage(TraversalDirection direction) =>
      FocusManager.instance.primaryFocus?.focusInDirection(direction) ?? false;

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!_active || event is KeyUpEvent || event.synthesized) {
      return KeyEventResult.ignored;
    }
    _untouched = false;
    final key = event.logicalKey;
    if (_inSidebar && key == LogicalKeyboardKey.arrowRight) {
      _grid.restore() ||
          _first(_content) ||
          _first(_channels) ||
          _first(_toolbar);
      return KeyEventResult.handled;
    }
    if (_toolbar.hasFocus && key == LogicalKeyboardKey.arrowLeft) {
      _grid.restore() || _first(_content) || _sidebar();
      return KeyEventResult.handled;
    }
    if (_channels.hasFocus &&
        key == LogicalKeyboardKey.arrowDown &&
        (_moveWithinPage(TraversalDirection.down) || _grid.restore())) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  FocusNode link(WorkspaceSection section) => _links[section]!;

  Widget channels(Widget child) =>
      Focus(focusNode: _channels, canRequestFocus: false, child: child);

  Widget content(Widget child) =>
      Focus(focusNode: _content, canRequestFocus: false, child: child);

  Widget tools() => ValueListenableBuilder(
    valueListenable: _available,
    builder: (context, available, _) => Focus(
      focusNode: _toolbar,
      canRequestFocus: false,
      child: SizedBox(
        width: 56,
        child: SingleChildScrollView(
          child: Column(
            children: [
              _action('工作区', Icons.tab, widget.openPanel),
              if (available.$1)
                _action('卡片操作', Icons.more_horiz, _grid.beginCardActions),
              if (available.$2) _action('刷新', Icons.refresh, _grid.refresh),
              if (available.$2 || available.$1)
                _action('回到顶部', Icons.vertical_align_top, () {
                  if (!_grid.scrollToTop()) _grid.restore(first: true);
                }),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _action(String label, IconData icon, VoidCallback action) =>
      IconButton(
        key: ValueKey('tv-$label'),
        tooltip: label,
        onPressed: action,
        constraints: const BoxConstraints.tightFor(width: 48, height: 52),
        icon: Icon(icon),
      );

  Widget prompt() => ValueListenableBuilder(
    valueListenable: _grid.choosingCard,
    builder: (context, choosing, _) => choosing
        ? const Padding(
            padding: EdgeInsets.symmetric(vertical: 4),
            child: Text('选择卡片后按确认打开菜单 · 返回取消'),
          )
        : const SizedBox.shrink(),
  );

  @override
  Widget build(BuildContext context) => TelevisionGridScope(
    controller: _grid,
    onBoundary: _boundary,
    child: Focus(
      focusNode: _root,
      canRequestFocus: false,
      onKeyEvent: _enabled ? _key : null,
      child: TelevisionPlaybackScope(
        enabled: immersive,
        openPanel: widget.openPanel,
        toggleDetails: _toggleDetails,
        showingDetails: _details,
        miniPlayer: widget.miniPlayer,
        child: widget.child,
      ),
    ),
  );

  @override
  void dispose() {
    FocusManager.instance.removeListener(_recoverFocus);
    for (final node in [
      ..._links.values,
      _root,
      _toolbar,
      _channels,
      _content,
    ]) {
      node.dispose();
    }
    _available.dispose();
    _grid.dispose();
    super.dispose();
  }
}

typedef WorkspaceChoice = ({String id, bool close});

enum MiniPlayerChoice { focus, restore, close }

Future<Object?> chooseTelevisionTab(
  BuildContext context, {
  required List<WorkspaceTab> tabs,
  required String current,
  required bool multiple,
  required bool dual,
  required bool hasMiniPlayer,
}) => showAppDialog<Object>(
  context: context,
  requestFocus: true,
  builder: (context) => AlertDialog(
    title: const Text('工作区'),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasMiniPlayer)
              Wrap(
                children: [
                  for (final choice in MiniPlayerChoice.values)
                    TextButton(
                      onPressed: () => Navigator.pop(context, choice),
                      child: Text(switch (choice) {
                        MiniPlayerChoice.focus => '控制小窗',
                        MiniPlayerChoice.restore => '返回主画面',
                        MiniPlayerChoice.close => '关闭小窗',
                      }),
                    ),
                ],
              ),
            for (final tab in tabs)
              Row(
                children: [
                  Expanded(
                    child: ListTile(
                      key: ValueKey('tv-tab-${tab.id}'),
                      autofocus: tab.id == current,
                      selected: tab.id == current,
                      leading: Icon(
                        tab.isPlayback ? Icons.play_circle_outline : Icons.tab,
                      ),
                      title: Text(
                        tab.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () =>
                          Navigator.pop(context, (id: tab.id, close: false)),
                    ),
                  ),
                  if (!tab.pinned && (!dual || tab.isPlayback))
                    IconButton(
                      tooltip: '关闭 ${tab.title}',
                      icon: const Icon(Icons.close),
                      onPressed: () =>
                          Navigator.pop(context, (id: tab.id, close: true)),
                    ),
                ],
              ),
          ],
        ),
      ),
    ),
    actions: [
      if (multiple)
        TextButton(
          onPressed: () => Navigator.pop(context, (id: '', close: false)),
          child: const Text('新建浏览页'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('返回'),
      ),
    ],
  ),
);
