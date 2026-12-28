import '../core/presentation/motion_preferences.dart';

import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:bili_player/bili_player.dart' show PlaybackPhase;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show ProviderContainer, ProviderScope, UncontrolledProviderScope;
import 'package:go_router/go_router.dart';

import '../domain/course_address.dart';
import '../core/platform/macos_application_window.dart';
import '../core/platform/window_caption.dart';
import '../core/platform/window_service.dart';
import '../core/platform/window_size_policy.dart';
import '../features/feed/domain/home_channel.dart';
import '../features/playback/application/playback_manager.dart';
import '../features/playback/presentation/playback_snapshot_builder.dart';
import '../features/search/presentation/search_category_bar.dart';
import '../features/search/presentation/search_entry_header.dart';
import '../core/presentation/workspace_activity.dart';
import '../core/presentation/television_scope.dart';
import '../core/presentation/television_playback_scope.dart';
import '../core/presentation/mobile_playback_status_bar.dart';
import '../core/presentation/page_back_scope.dart';
import '../core/presentation/predictive_back_region.dart';
import '../core/presentation/history_back_region.dart';
import 'workspace_tabs.dart';
import 'television_workspace.dart';
import 'workspace_navigation.dart';
import 'workspace_back_presentation.dart';
import 'platform_defaults.dart';
import '../core/input/input_stroke.dart';
import '../core/input/shortcut_dispatcher.dart';
import '../core/presentation/input_scope.dart';
import 'shortcut_coordinator.dart';
import '../features/settings/domain/shortcut_settings.dart';
import '../features/settings/domain/settings_category.dart';
import '../features/settings/domain/app_settings.dart';
import '../shared/ui/smooth_scroll_behavior.dart';
import '../shared/ui/bili_icons.dart';
import '../shared/ui/bili_theme.dart';
import '../shared/ui/bottom_navigation_scroll_region.dart';
import '../shared/ui/shortcut_hint.dart';
import '../shared/ui/app_notice.dart';
import '../shared/ui/app_transitions.dart';
import '../shared/ui/featured_navigation_scope.dart';
import '../shared/ui/featured_selection_scope.dart';
import '../shared/ui/playback_navigation.dart';
import '../shared/ui/workspace_link.dart';
import '../shared/ui/app_dialog.dart';
import '../shared/ui/paging_tab_strip.dart';
import '../shared/ui/page_tab_style.dart';
import '../shared/ui/page_toolbar.dart';
import '../shared/ui/retained_page_layout.dart';
import '../shared/ui/retained_tab_view.dart';
import '../shared/ui/scroll_collapsing_header.dart';

typedef WorkspacePageBuilder = Widget Function(
  BuildContext context,
  WorkspaceTab tab,
);
typedef WorkspacePageScopeBuilder = Widget Function(
  WorkspaceTab tab,
  Widget child,
  ValueChanged<String> openContentLink,
);
typedef DragRegionBuilder = Widget Function(BuildContext context, Widget child);
typedef WorkspaceWindowBuilder = Widget Function(
  BuildContext context, {
  required Widget child,
  required Widget? playback,
  required String playbackTitle,
  required bool keepPlaybackMounted,
  required Object? activationToken,
  required VoidCallback onClose,
  required VoidCallback onBack,
  required VoidCallback onHome,
  required ValueChanged<Object> onError,
});

/// The preferred player in a two-window workspace and its retained fallback.
class WorkspacePlaybackSelection extends InheritedWidget {
  const WorkspacePlaybackSelection({
    super.key,
    required this.tabId,
    this.fallbackTabId,
    required super.child,
  });
  final String? tabId;
  final String? fallbackTabId;
  static WorkspacePlaybackSelection? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspacePlaybackSelection>();
  static String? of(BuildContext context) => maybeOf(context)?.tabId;
  @override
  bool updateShouldNotify(WorkspacePlaybackSelection oldWidget) =>
      oldWidget.tabId != tabId || oldWidget.fallbackTabId != fallbackTabId;
}

/// Navigation within an existing playback page preserves the selected tab.
final class WorkspacePageNavigation extends InheritedWidget {
  const WorkspacePageNavigation({
    super.key,
    required this.navigate,
    this.location,
    this.updateTitle,
    this.updateMediaTitle,
    required super.child,
  });

  final ValueChanged<Uri> navigate;
  final Uri? location;
  final ValueChanged<String>? updateTitle;
  final ValueChanged<String>? updateMediaTitle;

  static WorkspacePageNavigation? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspacePageNavigation>();

  @override
  bool updateShouldNotify(WorkspacePageNavigation oldWidget) =>
      navigate != oldWidget.navigate ||
      location != oldWidget.location ||
      updateTitle != oldWidget.updateTitle ||
      updateMediaTitle != oldWidget.updateMediaTitle;
}

/// Builds shell navigation inside a page's own provider scope.
final class WorkspacePageHeader extends InheritedWidget {
  const WorkspacePageHeader({
    super.key,
    required this.builder,
    required super.child,
  });

  final WidgetBuilder builder;

  static Widget wrap(BuildContext context, Widget page) {
    final header = context
        .dependOnInheritedWidgetOfExactType<WorkspacePageHeader>();
    return header == null ? page : _withHeader(header.builder(context), page);
  }

  static Widget _withHeader(Widget header, Widget page) => LayoutBuilder(
    builder: (context, constraints) => Column(
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: ClipRect(
            child: OverflowBox(
              // Keep the search field laid out when the keyboard leaves less
              // room than the header and its category bar normally need.
              alignment: Alignment.topCenter,
              maxHeight: double.infinity,
              fit: OverflowBoxFit.deferToChild,
              child: header,
            ),
          ),
        ),
        Expanded(child: page),
      ],
    ),
  );

  @override
  bool updateShouldNotify(WorkspacePageHeader oldWidget) =>
      builder != oldWidget.builder;
}

final class BiliAppShell extends StatefulWidget {
  const BiliAppShell({
    super.key,
    required this.location,
    required this.child,
    this.accountBuilder,
    this.pageBuilder,
    this.pageScopeBuilder,
    this.playbackManager,
    this.windowControlsBuilder,
    this.dragRegionBuilder,
    this.shortcuts = const ShortcutSettings.defaults(),
    this.appIcon = AppIconPreference.bilisail,
    this.navigationMode,
    this.playbackTabLimit = AppSettings.defaultPlaybackTabLimit,
    this.predictiveBackEnabled = true,
    this.closeTabOnMiddleClick = false,
    this.closeTabOnRightClick = false,
    this.closeTabOnDoubleClick = false,
    this.sidebarStyle = AppSettings.defaultSidebarStyle,
    this.wideTabAlignment = AppSettings.defaultWideTabAlignment,
    this.navigationBarBreakpoint = 600,
    this.sidebarExpandedWidth = 1600,
    this.navigationBarMode = NavigationBarMode.automatic,
    this.showFeaturedNavigation = true,
    this.showSidebarInPlaybackTabs = false,
    this.sidebarCollapsed,
    this.defaultDynamicTab = DynamicPageTab.dynamic,
    this.onSidebarCollapsedChanged,
    this.accountIdentity,
    this.playbackWindowBuilder,
    this.onWindowTitleChanged,
    this.onActivateBrowser,
    this.onExitRequested,
  });
  final ShortcutSettings shortcuts;
  final AppIconPreference appIcon;
  final WorkspaceNavigationMode? navigationMode;
  final int playbackTabLimit;
  final bool predictiveBackEnabled;
  final bool closeTabOnMiddleClick;
  final bool closeTabOnRightClick;
  final bool closeTabOnDoubleClick;
  final SidebarStyle sidebarStyle;
  final WideTabAlignment wideTabAlignment;
  final int navigationBarBreakpoint;
  final int sidebarExpandedWidth;
  final NavigationBarMode navigationBarMode;
  final bool showFeaturedNavigation;
  final bool showSidebarInPlaybackTabs;
  final bool? sidebarCollapsed;
  final DynamicPageTab defaultDynamicTab;
  final ValueChanged<bool>? onSidebarCollapsedChanged;
  final Object? accountIdentity;
  final WorkspaceWindowBuilder? playbackWindowBuilder;
  final ValueChanged<String>? onWindowTitleChanged;
  final VoidCallback? onActivateBrowser;
  final Future<void> Function()? onExitRequested;
  final String location;
  final Widget child;
  final WidgetBuilder? accountBuilder;
  final WorkspacePageBuilder? pageBuilder;
  final WorkspacePageScopeBuilder? pageScopeBuilder;
  final PlaybackManager? playbackManager;
  final WidgetBuilder? windowControlsBuilder;
  final DragRegionBuilder? dragRegionBuilder;
  @override
  State<BiliAppShell> createState() => _BiliAppShellState();
}

typedef _TabClick = ({
  String id,
  Offset position,
  Stopwatch age,
  WorkspaceTab origin,
  String route,
});

final class _BiliAppShellState extends State<BiliAppShell>
    with WidgetsBindingObserver {
  static const _bottomNavigationHeight = 52.0;
  static const _bottomNavigationIconSize = 16.0;
  static const _sidebarRailWidth = 76.0;
  static final _navigationButtonStyle = desktopCaptionButtonStyle.copyWith(
    shape: const WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
      ),
    ),
  );
  static const _bottomNavigationLabelStyle = TextStyle(
    fontSize: 11,
    height: 1.2,
  );

  final _workspace = WorkspaceTabs();
  PageArrival? _arrival;
  String? _insertedTab;

  // Only the tab strip mounted for this insertion may animate a new label.
  // A strip rebuilt later (e.g. after a mode change) starts at rest.
  void _markInserted(String id) {
    if (!_multipleTabs || _mobile) return;
    _insertedTab = id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_insertedTab == id) _insertedTab = null;
    });
  }

  final _searchControllers = <String, TextEditingController>{};
  final _categoryScopes = <String, ValueNotifier<ProviderContainer?>>{};
  final _tabKeys = <(String, String, String), GlobalKey>{};
  _TabClick? _tabClick;
  final _pageKeys = <String, GlobalKey>{};
  final _viewStorage = <(String, String), PageStorageBucket>{};
  final _viewIds = <(String, String), String>{};
  int _nextViewId = 0;
  final _searchDrafts = <String, String>{};
  final _pageBack = <String, PageBackController>{};
  final _detailToolbars = <String, PageToolbarController>{};
  final _pagingProgress = <(String, bool), TabPagingProgress>{};
  final _featuredSelection = ValueNotifier(0);
  final _lastChannels = <WorkspaceSection, HomeChannel>{};
  final _lastSections = <HomeChannel, String>{};
  SettingsCategory? _lastSettingsCategory;
  bool _windowFailed = false;
  String? _mainWindowTitle;
  int _windowActivation = 0;
  bool _detachedPlaybackSelected = false;
  bool _exitConfirmationOpen = false;
  final _miniPlayer = TelevisionMiniPlayerController();
  late final _mobileMiniPlayer = MobileMiniPlayerCoordinator(
    minimize: (id) {
      if (!mounted || !_workspace.minimizePlayback(id)) return false;
      setState(() {});
      _commitWorkspace();
      return true;
    },
    restore: (id) {
      if (mounted &&
          _workspace.tabs.any((tab) => tab.id == id && tab.isPlayback)) {
        _selectTab(id);
      }
    },
  );
  bool _localSidebarCollapsed = false;
  bool get _television => TelevisionScope.active(context);
  bool get _sidebarCollapsed =>
      !_television && (widget.sidebarCollapsed ?? _localSidebarCollapsed);
  WorkspaceTab? _gestureSource, _gestureDestination;

  WorkspaceTab _frameTab(BuildContext context) =>
      WorkspaceFrameTab.maybeOf(context) ?? _displayTab;

  bool _frameShowsBack(BuildContext context) {
    final tab = _frameTab(context);
    // The settings origin is handled separately, including in multi-tab mode.
    if (tab.hasOwnNavigation || tab.isSettings) return false;
    return (_dualTabs || _singlePage) &&
        _canGoBack &&
        (!(tab.pinned && tab.isRoot) ||
            (tab.isMessages && _canReturnFromMessages) ||
            (_pageBack[tab.id]?.canGoBack ?? false));
  }

  bool get _android => Theme.of(context).platform == TargetPlatform.android;
  bool get _ios => Theme.of(context).platform == TargetPlatform.iOS;
  bool get _mobile => WindowSizePolicy.isMobile(Theme.of(context).platform);
  bool _compactLayout(double width) =>
      !_television &&
      WindowSizePolicy.compactLayout(
        mobile: _mobile,
        displaySize: WindowSizePolicy.displaySize(View.of(context)),
        availableWidth: width,
      );
  bool get _compactChannels => _compactLayout(_navigationWidth);
  bool get _centerWideTabs =>
      widget.wideTabAlignment == WideTabAlignment.center;
  double get _navigationWidth =>
      MediaQuery.sizeOf(context).width -
      MediaQuery.paddingOf(context).horizontal;
  List<WorkspaceSection> get _primarySections => [
    WorkspaceSection.home,
    if (widget.showFeaturedNavigation) WorkspaceSection.featured,
    WorkspaceSection.dynamic,
    if (!_compactChannels) WorkspaceSection.live,
    WorkspaceSection.mine,
  ];
  List<WorkspaceSection> get _bottomSections => [
    ..._primarySections,
    if (!_compactChannels) WorkspaceSection.settings,
  ];

  bool _usesBottomNavigation(double width) {
    if (_television) return false;
    final compact = _compactLayout(width);
    if (_mobile && compact) return true;
    return switch (widget.navigationBarMode) {
      NavigationBarMode.automatic => width < widget.navigationBarBreakpoint,
      NavigationBarMode.bottom => true,
      NavigationBarMode.sidebar => false,
    };
  }

  bool _wideSidebar(double width) =>
      !_television &&
      width >= WindowSizePolicy.expandedWidth &&
      !_usesBottomNavigation(width);

  bool get _canReturnFromMessages =>
      _mobile && _workspace.canReturnFromMessages;

  bool get _canReturnHome {
    final tab = _displayTab;
    if (_television) {
      return tab.pinned &&
          tab.isRoot &&
          !_canReturnFromMessages &&
          sectionForLocation(tab.location, compact: false) !=
              WorkspaceSection.home;
    }
    if (!tab.pinned ||
        !tab.isRoot ||
        !_usesBottomNavigation(_navigationWidth)) {
      return false;
    }
    final section = sectionForLocation(tab.location, compact: _compactChannels);
    return section != WorkspaceSection.home &&
        _bottomSections.contains(section);
  }

  bool get _desktopDual =>
      _dualTabs && widget.playbackWindowBuilder != null && !_windowFailed;
  WorkspaceTab get _displayTab => _desktopDual
      ? _workspace.tabs.firstWhere((tab) => tab.id == _workspace.browseId)
      : _workspace.active;
  String? get _preferredDesktopPlaybackTab {
    if (!_desktopDual) return null;
    return !_detachedPlaybackSelected && _displayTab.isFeatured
        ? _displayTab.id
        : _workspace.playbackId;
  }

  PageBackController _backFor(String id) => _pageBack.putIfAbsent(
    id,
    () => PageBackController()..addListener(_pageBackChanged),
  );

  void _pageBackChanged() {
    if (mounted) setState(() {});
  }

  bool get _canGoBack {
    if ((_pageBack[_displayTab.id]?.canGoBack ?? false) ||
        _canReturnFromMessages ||
        _canReturnHome) {
      return true;
    }
    if (_mobile && _multipleTabs) return !_displayTab.pinned;
    return _desktopDual ? _workspace.canGoBackBrowsing : _workspace.canGoBack;
  }

  bool _goBackWithinPage() => _pageBack[_displayTab.id]?.goBack() ?? false;

  bool get _backClosesSeparateTab =>
      _multipleTabs && !_canReturnFromMessages && !_canReturnHome;

  bool get _canGestureBack => _backClosesSeparateTab
      ? (_pageBack[_displayTab.id]?.canGoBack ?? false) || !_displayTab.pinned
      : _canGoBack;

  void _closeCurrentTabOrBackWithinPage() {
    if (!_goBackWithinPage()) _closeTab(_workspace.activeId);
  }

  void _gestureBack() => _goBack(closeSeparateTab: true);

  TabPagingProgress _pagingFor(WorkspaceTab tab) {
    final settings = tab.location.path == '/settings';
    final channels = channelsForSection(
      sectionForLocation(tab.location, compact: _compactChannels),
      compact: _compactChannels,
    );
    final index = settings
        ? SettingsCategory.fromName(tab.location.queryParameters['section'])
              .index
        : channels
              .indexWhere(
                (channel) =>
                    channel.name ==
                    (tab.location.queryParameters['channel'] == 'ranking'
                        ? 'popular'
                        : tab.location.queryParameters['channel'] ??
                              'recommended'),
              )
              .clamp(0, channels.isEmpty ? 0 : channels.length - 1);
    return _pagingProgress.putIfAbsent((
      tab.id,
      settings,
    ), () => TabPagingProgress(index.toDouble()));
  }

  WorkspaceNavigationMode get _navigationMode =>
      widget.navigationMode ?? AppSettings.defaultNavigationMode;
  bool get _dualTabs => _navigationMode == WorkspaceNavigationMode.dualTabs;
  bool get _singlePage => _navigationMode == WorkspaceNavigationMode.singlePage;
  bool get _multipleTabs =>
      _navigationMode == WorkspaceNavigationMode.multipleTabs;

  bool get _playerShowsNavigation => switch (Theme.of(context).platform) {
    TargetPlatform.android => _singlePage || _dualTabs,
    // Single/dual mode already has a persistent playback header on iOS.
    TargetPlatform.iOS => _multipleTabs,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _workspace.playbackTabLimit = widget.playbackTabLimit;
    _workspace.setDualMode(_dualTabs);
    _workspace.setSingleMode(_singlePage);
    final uri = Uri.parse(widget.location);
    _workspace.acceptRoute(uri);
    _detachedPlaybackSelected = _workspace.active.isPlayback;
    _rememberSection(_displayTab.location);
    _restoreSearch();
  }

  @override
  void didUpdateWidget(covariant BiliAppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.closeTabOnDoubleClick != oldWidget.closeTabOnDoubleClick ||
        widget.navigationMode != oldWidget.navigationMode ||
        widget.accountIdentity != oldWidget.accountIdentity) {
      _tabClick = null;
    }
    if (widget.navigationMode != oldWidget.navigationMode ||
        widget.accountIdentity != oldWidget.accountIdentity) {
      _arrival = null;
    }
    if (widget.defaultDynamicTab != oldWidget.defaultDynamicTab) {
      _lastChannels.remove(WorkspaceSection.dynamic);
    }
    if (widget.accountIdentity != oldWidget.accountIdentity) {
      for (final scope in _categoryScopes.values) {
        scope.dispose();
      }
      _categoryScopes.clear();
      _tabKeys.clear();
      _viewStorage.clear();
      _viewIds.clear();
      _workspace.clearPlaybackHistory();
      _workspace.clearMediaTitles();
    }
    if (widget.navigationMode != oldWidget.navigationMode) {
      _windowFailed = false;
    }
    _workspace.playbackTabLimit = widget.playbackTabLimit;
    _workspace.setDualMode(_dualTabs);
    _workspace.setSingleMode(_singlePage);
    if (widget.navigationMode != oldWidget.navigationMode) {
      _detachedPlaybackSelected = _workspace.active.isPlayback;
      _revealActiveTab();
    }
    if (widget.location != oldWidget.location) {
      final previous = _displayTab;
      final existing = _workspace.tabs;
      final uri = Uri.parse(widget.location);
      if (!_workspace.acceptRoute(
        uri,
        // Closing a notification's detail should reveal the retained inbox,
        // even when other tabs were already open to its right.
        insertAfterActive:
            _mobile && _multipleTabs && _workspace.active.isMessages,
      )) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _showCapacityNotice(WorkspaceTab(id: '', location: uri).isPlayback);
          context.go(_workspace.active.route.toString());
        });
        return;
      }
      final next = _displayTab;
      final inserted = !existing.any((tab) => tab.id == next.id);
      if (inserted) _markInserted(next.id);
      if (previous.id != next.id || previous.location != next.location) {
        final primary =
            next.isRoot &&
            (!previous.isRoot ||
                sectionForLocation(
                      previous.location,
                      compact: _compactChannels,
                    ) !=
                    sectionForLocation(
                      next.location,
                      compact: _compactChannels,
                    ));
        // In-page updates, paging and restoring an existing tab have their
        // own presentation. Never transition the retained workspace itself.
        _arrival = primary
            ? PageArrival(ContentMotion.label)
            : inserted && !next.isRoot
            ? PageArrival(ContentMotion.heading)
            : null;
      }
      _syncMiniPlayer();
      _prunePages();
      _rememberSection(_displayTab.location, compact: _compactChannels);
      _restoreSearch();
      _revealActiveTab();
      if (_workspace.active.isPlayback) {
        _detachedPlaybackSelected = true;
        _windowActivation++;
      } else if (_workspace.active.isFeatured) {
        _detachedPlaybackSelected = false;
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rememberSection(_displayTab.location, compact: _compactChannels);
    _revealActiveTab();
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (!_desktopDual || event.state != ViewFocusState.focused) return;
    if (event.viewId == View.maybeOf(context)?.viewId) {
      // Restore the browser route so opening the same video raises its window.
      if (_workspace.activeId != _workspace.browseId) {
        _selectTab(_workspace.browseId);
      } else if (_detachedPlaybackSelected) {
        setState(() => _detachedPlaybackSelected = false);
      }
    } else if (_pageKeys[_workspace.playbackId]?.currentContext
        case final playbackContext? when !_detachedPlaybackSelected) {
      if (View.maybeOf(playbackContext)?.viewId == event.viewId) {
        // OS activation changes playback priority without changing the route.
        setState(() => _detachedPlaybackSelected = true);
      }
    }
  }

  void _prunePages() {
    if (_tabClick?.id != _workspace.activeId) _tabClick = null;
    final liveIds = _workspace.tabs.map((tab) => tab.id).toSet();
    _tabKeys.removeWhere(
      (key, _) => !liveIds.contains(key.$1) || !liveIds.contains(key.$3),
    );
    _pageKeys.removeWhere((id, _) => !liveIds.contains(id));
    _viewIds.removeWhere((location, _) => !liveIds.contains(location.$1));
    _searchDrafts.removeWhere((id, _) => !liveIds.contains(id));
    _categoryScopes.removeWhere((id, scope) {
      if (liveIds.contains(id)) return false;
      scope.dispose();
      return true;
    });
    _searchControllers.removeWhere((id, controller) {
      if (liveIds.contains(id)) return false;
      controller.dispose();
      return true;
    });
    _pageBack.removeWhere((id, controller) {
      if (liveIds.contains(id)) return false;
      controller.dispose();
      return true;
    });
    _detailToolbars.removeWhere((id, controller) {
      if (liveIds.contains(id)) return false;
      controller.dispose();
      return true;
    });
    _pagingProgress.removeWhere((key, progress) {
      if (liveIds.contains(key.$1)) return false;
      progress.dispose();
      return true;
    });
  }

  TextEditingController _searchFor(WorkspaceTab tab) =>
      _searchControllers.putIfAbsent(tab.id, () {
        final controller = TextEditingController(
          text: _searchDrafts[tab.id] ?? '',
        );
        controller.addListener(() => _searchDrafts[tab.id] = controller.text);
        return controller;
      });
  void _restoreSearch() {
    final tab = _displayTab;
    final query =
        _searchDrafts[tab.id] ??
        (tab.location.path == '/search'
            ? tab.location.queryParameters['q'] ?? ''
            : '');
    _searchFor(tab).text = query;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _featuredSelection.dispose();
    _miniPlayer.dispose();
    _mobileMiniPlayer.dispose();
    for (final scope in _categoryScopes.values) {
      scope.dispose();
    }
    for (final controller in _searchControllers.values) {
      controller.dispose();
    }
    for (final controller in _pageBack.values) {
      controller.dispose();
    }
    for (final controller in _detailToolbars.values) {
      controller.dispose();
    }
    for (final progress in _pagingProgress.values) {
      progress.dispose();
    }
    super.dispose();
  }

  void _revealActiveTab() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Centering a clicked tab would move it away from the second click.
      if (!mounted || _recentTabClick?.id == _workspace.activeId) return;
      final frame = _viewKey(_displayTab);
      final tabContext =
          _tabKeys[(frame.$1, frame.$2, _workspace.activeId)]?.currentContext;
      if (tabContext != null) {
        Scrollable.ensureVisible(tabContext, alignment: 0.5);
      }
    });
  }

  void _syncMiniPlayer() {
    final tab = _workspace.active;
    if (tab.isPlayback || tab.isFeatured) {
      _mobileMiniPlayer.selectedPlayback(tab.id);
    }
  }

  void _commitWorkspace({String? route, bool returning = false}) {
    _arrival = returning ? PageArrival(ContentMotion.returning) : null;
    _syncMiniPlayer();
    _restoreSearch();
    context.go(route ?? _workspace.active.route.toString());
    _revealActiveTab();
  }

  void _showCapacityNotice(bool playback) {
    final limit = playback
        ? _workspace.playbackTabLimit
        : WorkspaceTabs.maximumTabs;
    final kind = playback ? '播放标签页' : '浏览标签页';
    showAppNotice(context, '最多打开 $limit 个$kind，请先关闭不用的标签');
  }

  void _newTab() {
    if (_dualTabs || _singlePage) return;
    if (_workspace.atCapacity(playback: false)) {
      _showCapacityNotice(false);
      return;
    }
    setState(_workspace.addBrowseTab);
    _markInserted(_workspace.activeId);
    _commitWorkspace();
  }

  void _openContentLink(WorkspaceTab source, String location) {
    context.openWorkspaceLink(location);
    if (!_desktopDual || !source.isPlayback) return;
    final target = WorkspaceTab(id: source.id, location: Uri.parse(location));
    if (target.isPlayback) return;
    // Commit the browse route before transferring focus out of the player.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _desktopDual && !_workspace.active.isPlayback) {
        widget.onActivateBrowser?.call();
      }
    });
  }

  void _openBackgroundTab(Uri location) {
    if (!mounted || _dualTabs || _singlePage) return;
    final playback = WorkspaceTab(id: '', location: location).isPlayback;
    if (_workspace.atCapacity(playback: playback)) {
      _showCapacityNotice(playback);
      return;
    }
    if (_workspace.addBackgroundTab(location)) {
      _markInserted(_workspace.tabs.last.id);
      setState(() {});
    }
  }

  void _selectTab(String id) {
    setState(() {
      _workspace.select(id);
      _detachedPlaybackSelected = _workspace.active.isPlayback;
    });
    _commitWorkspace();
  }

  _TabClick? get _recentTabClick {
    final click = _tabClick;
    return click != null && click.age.elapsed < kDoubleTapTimeout
        ? click
        : null;
  }

  void _tapTab(WorkspaceTab tab, TapUpDetails? tap) {
    final first = _recentTabClick;
    _tabClick = null;
    if (_multipleTabs &&
        !tab.pinned &&
        widget.closeTabOnDoubleClick &&
        tap != null &&
        tap.kind == PointerDeviceKind.mouse) {
      if (first != null &&
          first.id == tab.id &&
          _workspace.activeId == tab.id &&
          first.age.elapsed >= kDoubleTapMinTime &&
          (first.position - tap.globalPosition).distance <= kDoubleTapSlop) {
        _closeDoubleClickedTab(first);
        return;
      }
      _tabClick = (
        id: tab.id,
        position: tap.globalPosition,
        age: GestureBinding.instance.samplingClock.stopwatch()..start(),
        origin: _workspace.active,
        route: widget.location,
      );
    }
    if (_workspace.activeId != tab.id) _selectTab(tab.id);
  }

  void _closeDoubleClickedTab(_TabClick first) {
    // Undo only the visit introduced by the first click. A double-click on
    // the already active tab uses the ordinary close destination.
    final restore =
        first.origin.id != first.id &&
        _workspace.backDestination(includePlayback: true)?.id ==
            first.origin.id &&
        _workspace.goBack();
    _closeTab(first.id);
    if (restore) {
      _commitWorkspace(
        route: _workspace.active.location == first.origin.location
            ? first.route
            : null,
      );
    }
  }

  void _returnToPlayback() {
    final playback = _workspace.latestPlayback;
    if (playback == null) return;
    if (_desktopDual && _workspace.activeId == playback.id) {
      setState(() {
        _detachedPlaybackSelected = true;
        _windowActivation++;
      });
    } else {
      _selectTab(playback.id);
    }
  }

  void _updatePageLocation(WorkspaceTab tab, Uri location) {
    if (!mounted ||
        !_workspace.updateLocation(
          tab.id,
          location,
          expectedLocation: tab.location,
        )) {
      return;
    }
    if (_mobile) {
      final next = WorkspaceTab(id: tab.id, location: location);
      final previousLocation = _viewLocation(tab);
      final nextLocation = _viewLocation(next);
      if (previousLocation != nextLocation) {
        // Advancement replaces content in the mounted player. Retain its
        // owner/fullscreen route while ordinary navigation keeps separate
        // history views. A historical path can receive a fresh identity.
        final viewId = _viewIds.remove(previousLocation);
        if (viewId != null) _viewIds[nextLocation] = viewId;
      }
    }
    setState(() {});
    if (tab.id == _workspace.activeId) _commitWorkspace();
  }

  void _updatePageTitle(WorkspaceTab tab, String title, {bool media = false}) {
    if ((media ? tab.mediaTitle : tab.playbackTitle) == title) return;
    final account = widget.accountIdentity;
    // Metadata can already be available during a retained page's build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || account != widget.accountIdentity) return;
      final update = media
          ? _workspace.updateMediaTitle
          : _workspace.updatePlaybackTitle;
      if (update(tab.id, title, location: tab.location)) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _syncWindowTitle() {
    if (widget.onWindowTitleChanged == null) return;
    final title = workspaceWindowTitle(_displayTab);
    if (_mainWindowTitle == title) return;
    _mainWindowTitle = title;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _mainWindowTitle == title) {
        widget.onWindowTitleChanged?.call(title);
      }
    });
  }

  bool _closeTab(String id) {
    final wasActive = id == _workspace.activeId;
    if (!_workspace.close(id)) return false;
    _tabKeys.removeWhere((key, _) => key.$1 == id || key.$3 == id);
    _searchDrafts.remove(id);
    _prunePages();
    setState(() {});
    if (wasActive) _commitWorkspace();
    return true;
  }

  bool _goBack({bool closeSeparateTab = false}) {
    if (_goBackWithinPage()) return true;
    if (_television &&
        TelevisionWorkspace.focused?.back(
              home: _displayTab.pinned && _displayTab.isBrowse && !_canGoBack,
            ) ==
            true) {
      return true;
    }
    if (_canReturnHome) {
      _selectSection(WorkspaceSection.home, compact: true);
      return true;
    }
    if (_mobile && !_television && _displayTab.isPlayback) {
      final next = _backClosesSeparateTab
          ? _workspace.destinationAfterClosingActive
          : _workspace.backDestination(includePlayback: _ios);
      if (next != null &&
          !next.isPlayback &&
          !next.isFeatured &&
          _mobileMiniPlayer.onBack?.call() == true) {
        return true;
      }
    }
    if ((_mobile || closeSeparateTab) && _backClosesSeparateTab) {
      return _closeTab(_displayTab.id);
    }
    if (!(_canReturnFromMessages
        ? _workspace.returnFromMessages()
        : _desktopDual
        ? _workspace.goBackBrowsing()
        : _workspace.goBack(includePlayback: _ios))) {
      return false;
    }
    _prunePages();
    setState(() {});
    _commitWorkspace(
      returning: !closeSeparateTab && _gestureSource == null && !_multipleTabs,
    );
    return true;
  }

  Future<void> _confirmAndroidExit() async {
    if (_exitConfirmationOpen) return;
    _exitConfirmationOpen = true;
    final location = widget.location;
    try {
      final exit =
          _television ||
          (await showAppDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('退出哔帆？'),
                  content: const Text('确定要退出应用吗？'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('退出'),
                    ),
                  ],
                ),
              ) ??
              false);
      if (exit && mounted && widget.location == location && !_canGoBack) {
        try {
          await widget.onExitRequested?.call();
        } finally {
          // Even a partial cleanup leaves this engine unsuitable for relaunch.
          await WindowService.finishAndroidTask();
        }
      }
    } finally {
      _exitConfirmationOpen = false;
    }
  }

  void _closePlaybackWindow() {
    final id = _workspace.playbackId;
    if (id == null) return;
    _closeTab(id);
    widget.onActivateBrowser?.call();
  }

  Future<void> _openTelevisionPanel() async {
    final active = _displayTab;
    final account = widget.accountIdentity;
    final choice = await chooseTelevisionTab(
      context,
      tabs: List.unmodifiable(_workspace.tabs),
      current: active.id,
      multiple: _multipleTabs,
      dual: _dualTabs,
      hasMiniPlayer: _miniPlayer.active,
    );
    if (!mounted ||
        choice == null ||
        widget.accountIdentity != account ||
        _displayTab.id != active.id) {
      return;
    }
    if (choice is MiniPlayerChoice) {
      switch (choice) {
        case MiniPlayerChoice.focus:
          _miniPlayer.focus();
        case MiniPlayerChoice.restore:
          _miniPlayer.restore();
        case MiniPlayerChoice.close:
          _miniPlayer.close();
      }
      return;
    }
    if (choice is! WorkspaceChoice) return;
    if (choice.id.isEmpty) {
      _newTab();
      return;
    }
    if (!_workspace.tabs.any((t) => t.id == choice.id)) return;
    if (choice.close) {
      _closeTab(choice.id);
    } else if (choice.id != active.id) {
      _selectTab(choice.id);
    }
  }

  void _playbackWindowBack() {
    final id = _workspace.playbackId;
    if (id == null) return;
    if (_pageBack[id]?.goBack() ?? false) return;
    _workspace.select(id);
    if (!_workspace.goBack()) return;
    _prunePages();
    setState(() {});
    _commitWorkspace();
    if (!_workspace.active.isPlayback) widget.onActivateBrowser?.call();
  }

  void _playbackWindowError(Object error) {
    if (!mounted || _windowFailed) return;
    setState(() => _windowFailed = true);
    showAppNotice(context, '独立播放窗口未能打开，已保留当前播放页面，请重试或切换导航模式');
  }

  void _playbackHome() {
    _workspace.returnFromPlayback();
    _prunePages();
    setState(() {});
    _commitWorkspace();
    if (_desktopDual) widget.onActivateBrowser?.call();
  }

  bool _movePlaybackHistory(String id, {required bool backwards}) {
    if (!_workspace.movePlaybackHistory(id, backwards: backwards)) {
      return false;
    }
    setState(() {});
    _commitWorkspace();
    return true;
  }

  void _cycleTabs({bool backwards = false}) {
    if (_singlePage) return;
    if (_desktopDual) {
      setState(() {
        _detachedPlaybackSelected = _workspace.playbackId != null;
        _windowActivation++;
      });
      return;
    }
    setState(() => _workspace.cycle(backwards: backwards));
    _commitWorkspace();
  }

  void _search(String input) {
    final query = input.trim();
    if (query.isEmpty) return;
    final course = CourseAddress.parse(Uri.tryParse(query));
    context.go(
      course?.location ??
          Uri(path: '/search', queryParameters: {'q': query}).toString(),
    );
  }

  void _selectChannel(HomeChannel channel) {
    _lastChannels[sectionForLocation(
          Uri(path: '/', queryParameters: {'channel': channel.name}),
          compact: _compactChannels,
        )] =
        channel;
    final tab = _displayTab.isBrowse ? _displayTab : _workspace.tabs.first;
    context.go(
      Uri(
        path: '/',
        queryParameters: {
          'channel': channel.name,
          'tab': tab.id,
          'section': ?_lastSections[channel],
        },
      ).toString(),
    );
  }

  void _rememberSection(Uri location, {bool compact = false}) {
    if (location.path == '/settings') {
      final section = location.queryParameters['section'];
      _lastSettingsCategory = section == null
          ? null
          : SettingsCategory.fromName(section);
      return;
    }
    if (location.path != '/') return;
    final requestedChannel =
        HomeChannel.values
            .where((value) => value.name == location.queryParameters['channel'])
            .firstOrNull ??
        HomeChannel.recommended;
    final channel = requestedChannel == HomeChannel.ranking
        ? HomeChannel.popular
        : requestedChannel;
    _lastChannels[sectionForLocation(location, compact: compact)] = channel;
    final section = location.queryParameters['section'];
    if (section != null && channel.sections.contains(section)) {
      _lastSections[channel] = section;
    } else if (channel == HomeChannel.live) {
      _lastSections[channel] = channel.sections.first;
    } else if (requestedChannel == HomeChannel.ranking) {
      _lastSections[channel] = '排行榜';
    }
  }

  void _selectLiveSection(String section) {
    _lastSections[HomeChannel.live] = section;
    final tab = _displayTab.isBrowse ? _displayTab : _workspace.tabs.first;
    context.go(
      Uri(
        path: '/',
        queryParameters: {
          'channel': HomeChannel.live.name,
          'section': section,
          'tab': tab.id,
        },
      ).toString(),
    );
  }

  CommandOutcome _workspaceCommand(Object command, InputStroke stroke) {
    if (stroke.phase == InputPhase.up) return CommandOutcome.noOp;
    InputScope.of<Object>(context)?.dispatcher.beforeNavigation();
    switch (command) {
      case ShortcutAction.newTab:
        _newTab();
      case ShortcutAction.closeTab:
        if (_desktopDual || _singlePage) {
          _goBack();
        } else {
          _closeCurrentTabOrBackWithinPage();
        }
      case ShortcutAction.nextTab:
        _cycleTabs();
      case ShortcutAction.previousTab:
        _cycleTabs(backwards: true);
      case ShortcutAction.switchPlaybackWindow:
        if (_workspace.playbackId == null) return CommandOutcome.noOp;
        _returnToPlayback();
    }
    return CommandOutcome.completed;
  }

  @override
  Widget build(BuildContext context) {
    _syncWindowTitle();
    final dispatcher = InputScope.of<Object>(context)?.dispatcher;
    if (dispatcher is ShortcutCoordinator) {
      dispatcher.configure(widget.shortcuts);
    }
    // Keyboard resizing changes geometry, not the cached pages' configuration.
    final pages = WorkspaceLinkScope(
      openBackground: _dualTabs || _singlePage ? null : _openBackgroundTab,
      child: FeaturedSelectionScope(
        notifier: _featuredSelection,
        child: Builder(builder: _pages),
      ),
    );
    final main = CommandTargetScope<Object>(
      scope: CommandScope.workspace,
      commands: {
        for (final command in <Object>[
          ShortcutAction.newTab,
          ShortcutAction.closeTab,
          ShortcutAction.nextTab,
          ShortcutAction.previousTab,
          if (_desktopDual) ShortcutAction.switchPlaybackWindow,
        ])
          command: (stroke) => _workspaceCommand(command, stroke),
      },
      child: PopScope<Object?>(
        canPop: !_android && !_canGoBack,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_goBack() && _android) _confirmAndroidExit();
        },
        child: Focus(
          // On Android an empty focus scope lets the first direction key
          // offer TV recovery when device detection was inconclusive.
          autofocus: TelevisionScope.maybeOf(context) == null,
          child: (_mobile
              ? pages
              : _workspaceFrame(context, _displayTab, pages)),
        ),
      ),
    );
    final windowBuilder = widget.playbackWindowBuilder;
    final localBack = _pageBack[_displayTab.id]?.canGoBack ?? false;
    final destination = _canReturnHome
        ? null
        : _mobile && _backClosesSeparateTab
        ? _workspace.destinationAfterClosingActive
        : _workspace.backDestination(
            fromMessages: _canReturnFromMessages,
            includePlayback: _ios,
          );
    final canPreview =
        _mobile &&
        widget.pageBuilder != null &&
        destination != null &&
        _workspace.shouldMount(destination.id) &&
        _workspace.tabs
            .where((tab) => tab.id == destination.id)
            .expand(_viewsForTab)
            .any((view) => view.location == destination.location);
    final presented = HistoryBackRegion(
      enabled: _canGestureBack,
      identity: (
        _backIdentity(_displayTab),
        _desktopDual ? _workspace.browseId : destination?.id,
        destination?.location,
        localBack,
      ),
      // A local dismissal may become unavailable before the shell rebuilds.
      // Its gesture must never fall through and close the underlying page.
      onBack: _ios && localBack ? _goBackWithinPage : _gestureBack,
      iosPreviewAvailable: _ios && !localBack && canPreview,
      iosTransitionBuilder: (progress, previewing, child) =>
          WorkspaceBackPresentation(
            progress: progress,
            edge: Directionality.of(context) == TextDirection.rtl
                ? SwipeEdge.right
                : SwipeEdge.left,
            source: previewing ? _displayTab : null,
            destination: previewing ? destination : null,
            child: child,
          ),
      child: _withBackPreview(context, main, canPreview ? destination : null),
    );
    final frame = _mobile && !_television
        ? MobileMiniPlayerHost(
            controller: _mobileMiniPlayer,
            bottomBar:
                _usesBottomNavigation(_navigationWidth) &&
                    _hasBottomBar(_displayTab)
                ? _bottomNavigationHeight
                : 0,
            child: presented,
          )
        : presented;
    if (windowBuilder == null) return frame;
    final playback = _desktopDual
        ? _workspace.tabs
              .where((tab) => tab.id == _workspace.playbackId)
              .firstOrNull
        : null;
    return windowBuilder(
      context,
      child: frame,
      playbackTitle: playback == null
          ? 'BiliSail'
          : workspaceWindowTitle(playback),
      keepPlaybackMounted:
          playback != null && _pageKeys[playback.id]?.currentContext != null,
      playback: playback == null
          ? null
          : HistoryBackRegion(
              enabled: true,
              identity: (
                _backIdentity(playback),
                _pageBack[playback.id]?.canGoBack ?? false,
              ),
              onBack: _playbackWindowBack,
              child: _page(context, playback, active: true),
            ),
      activationToken: _windowActivation,
      onClose: _closePlaybackWindow,
      onBack: _playbackWindowBack,
      onHome: _playbackHome,
      onError: _playbackWindowError,
    );
  }

  bool _hasBottomBar(WorkspaceTab tab) =>
      !tab.isPlayback &&
      !tab.isProfile &&
      !tab.hasOwnNavigation &&
      !(_pageBack[tab.id]?.hidesBottomNavigation ?? false);

  Widget _workspaceFrame(
    BuildContext context,
    WorkspaceTab tab,
    Widget pages,
  ) => PageArrivalScope(
    arrival: tab.id == _displayTab.id && tab.location == _displayTab.location
        ? _arrival
        : null,
    child: _frameContent(tab, pages),
  );

  Widget _frameContent(WorkspaceTab tab, Widget pages) => WorkspaceFrameTab(
    tab: tab,
    child: TelevisionWorkspace(
      tab: tab,
      openPanel: _openTelevisionPanel,
      miniPlayer: _miniPlayer,
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor:
              (_android || _compactChannels) && !_wideSidebar(_navigationWidth)
              ? Theme.of(context).colorScheme.surface
              : null,
          floatingActionButton:
              _usesBottomNavigation(_navigationWidth) &&
                  _dualTabs &&
                  !_desktopDual &&
                  !tab.isPlayback &&
                  !tab.hasOwnNavigation &&
                  _workspace.playbackId != null &&
                  !(_gestureDestination?.id == tab.id &&
                      (_gestureSource?.isPlayback ?? false) &&
                      !_workspace.hasPlaybackHistory)
              ? ListenableBuilder(
                  listenable: _mobileMiniPlayer,
                  builder: (context, child) => _mobileMiniPlayer.floating
                      ? const SizedBox.shrink()
                      : child!,
                  child: FloatingActionButton.small(
                    tooltip: '返回播放',
                    onPressed: () => _selectTab(_workspace.playbackId!),
                    child: const Icon(Icons.play_arrow_rounded),
                  ),
                )
              : null,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final availableWidth = constraints
                  .deflate(MediaQuery.paddingOf(context))
                  .maxWidth;
              final compact = _usesBottomNavigation(availableWidth);
              final tv = TelevisionWorkspace.of(context);
              final immersive = tv.immersive;
              final playbackTab = _multipleTabs && tab.isPlayback;
              final sidebarLayout =
                  !compact &&
                  !immersive &&
                  (!playbackTab || widget.showSidebarInPlaybackTabs);
              // TV already reserves the configured overscan margin around the
              // workspace. Keep the browse header level with the rail logo.
              final tvBrowse =
                  _television &&
                  (tab.isBrowse || tab.location.path == '/search');
              final bottomNavigation = compact && _hasBottomBar(tab);
              final extended = _television
                  ? availableWidth >= 900
                  : switch (widget.sidebarStyle) {
                      SidebarStyle.automatic =>
                        availableWidth >= widget.sidebarExpandedWidth,
                      SidebarStyle.expanded => true,
                      SidebarStyle.compact => false,
                    };
              final playback = _workspace.latestPlayback;
              final macCaption = MacOSMainCaption.of(context);
              final nativeCaption = macCaption?.buttons;
              final integrated = _wideSidebar(availableWidth);
              final details = integrated && tab.hasOwnNavigation
                  ? _detailToolbars.putIfAbsent(
                      tab.id,
                      PageToolbarController.new,
                    )
                  : null;
              final headerBack =
                  integrated &&
                  switch (tab) {
                    _ when tab.isSettings =>
                      _pageBack[tab.id]?.canGoBack ?? false,
                    _ when tab.hasOwnNavigation || tab.isProfile => true,
                    _ => _frameShowsBack(context),
                  };
              final mobileLandscape =
                  _mobile &&
                  MediaQuery.orientationOf(context) == Orientation.landscape;
              final showSidebarToggle =
                  !integrated &&
                  !_television &&
                  sidebarLayout &&
                  (!mobileLandscape || _sidebarCollapsed);
              final showPlaybackReturn =
                  !integrated &&
                  sidebarLayout &&
                  !tab.isPlayback &&
                  (!mobileLandscape || playback != null);
              final tools = [
                if (showSidebarToggle) _sidebarToggle(),
                if (showPlaybackReturn)
                  _returnToPlaybackButton(enabled: playback != null),
              ];
              final navigationTools = tools.isEmpty
                  ? null
                  : Row(mainAxisSize: MainAxisSize.min, children: tools);
              final theme = Theme.of(context);
              final header = [
                if (_multipleTabs)
                  _tabStrip(
                    context,
                    navigationTools: navigationTools,
                    showTrailingSidebarToggle:
                        playbackTab && sidebarLayout && integrated,
                    nativeCaption: nativeCaption,
                  ),
                if (sidebarLayout && integrated && !playbackTab)
                  _integratedHeader(
                    context,
                    tab,
                    width: availableWidth,
                    nativeCaption: nativeCaption,
                    hasPlayback: playback != null,
                    headerBack: headerBack,
                    details: details,
                  )
                else if (_dualTabs || _singlePage) ...[
                  if (!_android && widget.windowControlsBuilder != null)
                    _dualWindowCaption(
                      context,
                      navigationTools: navigationTools,
                    )
                  else if (!_android && !_desktopDual && tab.isPlayback)
                    Padding(
                      padding: EdgeInsets.only(left: nativeCaption?.width ?? 0),
                      child: _playbackHeader(
                        context,
                        navigationTools: navigationTools,
                      ),
                    )
                  else if (navigationTools != null)
                    SizedBox(
                      key: const ValueKey('workspace-sidebar-toolbar'),
                      height: desktopCaptionHeight,
                      child: Row(
                        children: [
                          if (nativeCaption != null)
                            SizedBox(width: nativeCaption.width),
                          navigationTools,
                          if (nativeCaption != null)
                            Expanded(child: _dragArea(context)),
                        ],
                      ),
                    )
                  else if (nativeCaption != null && !nativeCaption.isEmpty)
                    SizedBox(
                      height: nativeCaption.height,
                      child: _dragArea(context),
                    ),
                ],
              ];
              return BottomNavigationScrollRegion(
                destination: (tab.id, tab.location),
                navigation: bottomNavigation
                    ? _bottomNavigation(context)
                    : null,
                navigationHeight: _bottomNavigationHeight,
                // Scaffold removes the keyboard insets from its body's MediaQuery.
                keyboardOpen: View.of(context).viewInsets.bottom > 0,
                manualToggle: tab.isFeatured,
                featuredSidebarNavigation:
                    sidebarLayout && (tab.isFeatured || tab.isStory)
                    ? (
                        placement: FeaturedNavigationPlacement.sidebar,
                        visible: !_sidebarCollapsed,
                        onToggle: _toggleSidebar,
                      )
                    : null,
                // Paint behind the top inset while keeping the workspace inside it.
                frameBuilder: (_, body, featuredBottomCollapsed) =>
                    MobilePlaybackStatusBar(
                      enabled: tab.isPlayback || featuredBottomCollapsed,
                      compactDisplayOnly: !featuredBottomCollapsed,
                      builder: (_) => SafeArea(
                        minimum: immersive
                            ? EdgeInsets.zero
                            : macCaption == null
                            ? TelevisionScope.safeInsets(context)
                            : EdgeInsets.only(top: macCaption.topInset),
                        left: !immersive,
                        right: !immersive,
                        top: !immersive,
                        // Frameless mobile pages paint through the gesture area.
                        // The visible navigation bar or the page owns its inset.
                        bottom:
                            !immersive &&
                            (!_mobile || _television || sidebarLayout),
                        child: Column(
                          children: [
                            if (!_television) ...header,
                            Expanded(child: body),
                            if (_television && !immersive) tv.prompt(),
                          ],
                        ),
                      ),
                    ),
                child: Row(
                  key: const ValueKey('workspace-body'),
                  children: [
                    _sidebarRegion(
                      context,
                      enabled: sidebarLayout,
                      extended: extended,
                    ),
                    Expanded(
                      // Switching to playback hides the browsing frame without
                      // changing the animation targets for the sidebar or gap.
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: _sidebarCollapsed ? 16 : 0),
                        duration:
                            !sidebarLayout ||
                                _television ||
                                shouldReduceMotion(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 240),
                        curve: Curves.easeInOutCubic,
                        builder: (_, gap, child) => Padding(
                          padding: sidebarLayout
                              ? EdgeInsets.fromLTRB(
                                  gap,
                                  tvBrowse || integrated ? 0 : 12,
                                  16,
                                  tvBrowse ? 0 : 16,
                                )
                              : EdgeInsets.zero,
                          child: child,
                        ),
                        child: ClipRRect(
                          key: const ValueKey('workspace-content-clip'),
                          borderRadius: !sidebarLayout
                              ? BorderRadius.zero
                              : BorderRadius.circular(18),
                          child: ColoredBox(
                            color: theme.colorScheme.surface,
                            // Switching a retained root restores dense image
                            // lists. Keep that content stationary while the
                            // bottom bar animates its selected destination.
                            child: RepaintBoundary(
                              key: const ValueKey('workspace-primary-content'),
                              child: ScrollHeaderRegion(
                                enabled: compact,
                                child: ScrollHeaderLayout(
                                  enabled: compact,
                                  header:
                                      compact &&
                                          tab.location.path != '/search' &&
                                          !tab.isPlayback &&
                                          !tab.isProfile &&
                                          !tab.hasOwnNavigation &&
                                          !tab.isMessages &&
                                          sectionForLocation(
                                                tab.location,
                                                compact: _compactChannels,
                                              ) ==
                                              WorkspaceSection.home
                                      ? _tools(context)
                                      : const SizedBox.shrink(),
                                  child: WorkspacePageHeader._withHeader(
                                    !integrated &&
                                            tab.location.path != '/search' &&
                                            !tab.isPlayback &&
                                            !tab.isProfile &&
                                            !tab.hasOwnNavigation &&
                                            !tab.isMessages &&
                                            !tab.isFeatured
                                        ? LayoutBuilder(
                                            builder: (context, bounds) =>
                                                _navigationHeader(
                                                  context,
                                                  bounds,
                                                  _television
                                                      ? tv.channels(
                                                          _channelBar(
                                                                context,
                                                                compact: false,
                                                              ) ??
                                                              const SizedBox.shrink(),
                                                        )
                                                      : _channelBar(
                                                          context,
                                                          compact: compact,
                                                        ),
                                                  showTools: compact
                                                      ? false
                                                      : null,
                                                  compact: compact,
                                                ),
                                          )
                                        : const SizedBox.shrink(),
                                    PageToolbarLeading(
                                      integrated: integrated,
                                      centerTabs: integrated && _centerWideTabs,
                                      hasHeaderBack: headerBack,
                                      details: details,
                                      leading:
                                          !integrated &&
                                              tab.isMessages &&
                                              _frameShowsBack(context) &&
                                              widget.windowControlsBuilder ==
                                                  null
                                          ? _backButton()
                                          : null,
                                      child: tv.content(pages),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_television && !immersive) tv.tools(),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    ),
  );

  Widget _dragArea(BuildContext context) {
    const area = SizedBox.expand();
    final caption = MacOSMainCaption.of(context);
    if (caption == null) {
      return widget.dragRegionBuilder?.call(context, area) ?? area;
    }
    final window = WindowServiceScope.maybeOf(context);
    if (caption.buttons.isEmpty || window == null) return area;
    return GestureDetector(
      key: const ValueKey('macos-main-drag'),
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => window.startDraggingPlaybackWindow(),
      child: area,
    );
  }

  Widget _integratedHeader(
    BuildContext context,
    WorkspaceTab tab, {
    required double width,
    required Size? nativeCaption,
    required bool hasPlayback,
    required bool headerBack,
    required PageToolbarController? details,
  }) {
    final search = tab.location.path == '/search';
    final playback = tab.isPlayback;
    final playbackActions =
        playback && !_multipleTabs && !_playerShowsNavigation;
    final showTools =
        !playback &&
        !tab.isAccount &&
        (!tab.isBrowse || _navigationToolsVisible(context, compact: false));
    final controls = _multipleTabs ? null : widget.windowControlsBuilder;
    final embeddedDual = playbackActions && _dualTabs && controls == null;
    final leading = _multipleTabs ? 0.0 : nativeCaption?.width ?? 0;
    final inset = leading > 0
        ? leading
        : (_sidebarRailWidth - desktopCaptionButtonWidth) / 2;
    final draggable =
        !_multipleTabs && (widget.dragRegionBuilder != null || leading > 0);
    // Reserve the same width for every leading action, including a signed-out
    // account, so the search animation keeps the toolbar's true center.
    final actions = [
      _sidebarToggle(),
      if (embeddedDual && !_ios)
        IconButton(
          tooltip: '返回上一视频',
          onPressed: _playbackWindowBack,
          style: _navigationButtonStyle,
          icon: const Icon(Icons.arrow_back_rounded, size: 18),
        )
      else if (playback ? playbackActions : headerBack)
        _backButton(caption: true, closeSeparateTab: _usesGestureBack(tab)),
      if (playbackActions) _homeButton(caption: true),
      if (!playback && (!_mobile || hasPlayback))
        _returnToPlaybackButton(enabled: hasPlayback),
      if (widget.accountBuilder case final builder? when showTools)
        Center(child: builder(context)),
    ];
    final centerX =
        width / 2 - inset - desktopCaptionButtonWidth * actions.length;
    Widget center(BuildContext context, {bool allowSearch = true}) {
      final tabs = switch (tab) {
        _ when search => _searchCategories(tab),
        _ when tab.isBrowse => _channelBar(
          context,
          compact: false,
          integrated: true,
        ),
        _ => null,
      };
      final centered = tabs == null || _centerWideTabs;
      final navigation =
          tabs ?? _pageHeading(context, tab, title: details?.title);
      if (!showTools || !allowSearch) {
        return CustomSingleChildLayout(
          delegate: ToolbarLayout(
            centerX,
            centered: centered,
            ellipsize: playback,
          ),
          child: navigation,
        );
      }
      return SizedBox(
        key: const ValueKey('workspace-common-tools'),
        child: SearchEntryHeader(
          key: ValueKey(('search-entry', tab.id)),
          controller: _searchFor(tab),
          onSearch: _search,
          navigation: navigation,
          integrated: true,
          alignNavigationLeft: !centered,
          toolbarCenterX: centerX,
        ),
      );
    }

    return Material(
      key: const ValueKey('workspace-integrated-header'),
      type: MaterialType.transparency,
      child: SizedBox(
        height: _mobile ? 52 : desktopCaptionHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (draggable) _dragArea(context),
            Row(
              children: [
                SizedBox(width: inset),
                for (final action in actions)
                  SizedBox(width: desktopCaptionButtonWidth, child: action),
                Expanded(
                  child: details == null
                      ? center(context)
                      : ListenableBuilder(
                          key: ValueKey(tab.id),
                          listenable: details,
                          builder: (context, _) => Row(
                            children: [
                              Expanded(
                                child: LayoutBuilder(
                                  // Reserve the minimum search slot (140)
                                  // only if 100 remains for the page title.
                                  builder: (context, bounds) => center(
                                    context,
                                    allowSearch: bounds.maxWidth >= 240,
                                  ),
                                ),
                              ),
                              ...details.actions,
                            ],
                          ),
                        ),
                ),
                // A real drag target even when the channel strip overflows.
                if (draggable) const SizedBox(width: 36),
                if (showTools) ?_interfaceModeShortcut(context),
                if (embeddedDual)
                  IconButton(
                    tooltip: '关闭播放',
                    style: _navigationButtonStyle,
                    onPressed: _closePlaybackWindow,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                const SizedBox(width: 10),
                if (controls != null)
                  SizedBox(height: double.infinity, child: controls(context)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _pageHeading(BuildContext context, WorkspaceTab tab, {String? title}) {
    final theme = Theme.of(context);
    // The label is part of the draggable caption, including over long titles.
    return IgnorePointer(
      child: ContentTransition.arrival(
        part: ArrivalPart.header,
        child: Row(
          key: const ValueKey('workspace-page-heading'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              switch (tab) {
                _ when tab.isFeatured || tab.isStory =>
                  Icons.video_collection_rounded,
                _ when tab.isPlayback => Icons.play_circle_rounded,
                _ => _tabIcon(tab),
              },
              color: theme.colorScheme.primary,
              size: 18,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                title ?? workspacePageHeading(tab),
                key: ValueKey(
                  tab.isFeatured || tab.isPlayback
                      ? 'workspace-media-title'
                      : 'workspace-page-title',
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dualWindowCaption(BuildContext context, {Widget? navigationTools}) =>
      SizedBox(
        key: const ValueKey('dual-window-caption'),
        height: desktopCaptionHeight,
        child: Row(
          children: [
            ?navigationTools,
            if (_frameShowsBack(context)) _backButton(caption: true),
            if (!_android && _frameTab(context).isPlayback)
              _homeButton(caption: true),
            Expanded(
              child:
                  widget.dragRegionBuilder?.call(
                    context,
                    const Padding(
                      padding: EdgeInsets.only(left: 14),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '哔帆',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: desktopCaptionTextStyle,
                        ),
                      ),
                    ),
                  ) ??
                  const SizedBox.expand(),
            ),
            widget.windowControlsBuilder!(context),
          ],
        ),
      );

  Widget _playbackHeader(BuildContext context, {Widget? navigationTools}) =>
      SizedBox(
        key: const ValueKey('workspace-playback-header'),
        height: 44,
        child: Row(
          children: [
            ?navigationTools,
            if (_singlePage || _ios)
              _backButton()
            else
              IconButton(
                tooltip: '返回上一视频',
                onPressed: _playbackWindowBack,
                icon: const Icon(Icons.arrow_back),
              ),
            _homeButton(),
            Expanded(
              child: Text(
                _frameTab(context).title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!_singlePage)
              IconButton(
                tooltip: '关闭播放',
                onPressed: _closePlaybackWindow,
                icon: const Icon(Icons.close),
              ),
          ],
        ),
      );

  Object _backIdentity(WorkspaceTab tab) =>
      (widget.accountIdentity, widget.navigationMode, tab.id, tab.location);

  Widget _withBackPreview(
    BuildContext context,
    Widget child,
    WorkspaceTab? destination,
  ) {
    if (!_android || _desktopDual || widget.pageBuilder == null) return child;
    return LayoutBuilder(
      builder: (context, constraints) => PredictiveBackRegion(
        // Match the frame's navigation layout after SafeArea consumes padding.
        enabled:
            widget.predictiveBackEnabled &&
            destination != null &&
            _usesBottomNavigation(
              constraints.maxWidth - MediaQuery.paddingOf(context).horizontal,
            ) &&
            !(_pageBack[_displayTab.id]?.canGoBack ?? false),
        identity: _backIdentity(_displayTab),
        destinationIdentity: destination == null
            ? null
            : _backIdentity(destination),
        onStart: () {
          _gestureSource = _displayTab;
          _gestureDestination = destination;
          return destination != null;
        },
        onEnd: () {
          _gestureSource = null;
          _gestureDestination = null;
        },
        onBack: _goBack,
        builder: (context, progress, edge, previewing) =>
            WorkspaceBackPresentation(
              progress: progress,
              edge: edge,
              source: previewing ? _gestureSource : null,
              destination: previewing ? _gestureDestination : null,
              child: child,
            ),
      ),
    );
  }

  (String, String) _viewLocation(WorkspaceTab tab) =>
      (tab.id, tab.isRoot ? 'root' : tab.location.path);

  (String, String) _viewKey(WorkspaceTab tab) => (
    tab.id,
    !_mobile
        ? 'slot'
        : _viewIds.putIfAbsent(
            _viewLocation(tab),
            () => 'view-${_nextViewId++}',
          ),
  );

  List<WorkspaceTab> _viewsForTab(WorkspaceTab tab) {
    if (!_mobile || tab.id != _workspace.playbackId) {
      return [tab];
    }
    final views = <WorkspaceTab>[tab];
    final paths = {tab.location.path};
    final budget = WorkspaceTabs.maximumTabs - _workspace.tabs.length;
    if (budget <= 0) return views;
    for (final location in _workspace.recentPlaybackLocations.take(budget)) {
      if (paths.add(location.path)) {
        views.add(WorkspaceTab(id: tab.id, location: location));
      }
    }
    return views.reversed.toList();
  }

  Widget _pages(BuildContext context) {
    final builder = widget.pageBuilder;
    if (builder == null) {
      return _mobile
          ? _workspaceFrame(
              context,
              _displayTab,
              PageBackScope(
                controller: _backFor(_workspace.activeId),
                child: widget.child,
              ),
            )
          : PageBackScope(
              controller: _backFor(_workspace.activeId),
              child: widget.child,
            );
    }
    final liveLocations = {
      for (final tab in _workspace.tabs)
        for (final view in _viewsForTab(tab)) _viewLocation(view),
    };
    _viewIds.removeWhere((location, _) => !liveLocations.contains(location));
    final liveViews = {
      for (final tab in _workspace.tabs)
        for (final view in _viewsForTab(tab)) _viewKey(view),
    };
    _tabKeys.removeWhere((key, _) => !liveViews.contains((key.$1, key.$2)));
    _viewStorage.removeWhere((key, _) => !liveViews.contains(key));
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(child: widget.child),
        for (final tab in _workspace.tabs)
          if (_workspace.shouldMount(tab.id) &&
              (!_desktopDual || tab.id != _workspace.playbackId))
            _page(context, tab, active: tab.id == _displayTab.id),
      ],
    );
  }

  Widget _page(BuildContext context, WorkspaceTab tab, {required bool active}) {
    final back = WorkspaceBackPresentation.maybeOf(context);
    final previewsTab = back?.destination?.id == tab.id;
    final preferredPlayback = _preferredDesktopPlaybackTab;
    final content = Builder(
      builder: (context) => Stack(
        fit: StackFit.expand,
        children: [
          for (final view in _viewsForTab(tab))
            _locationView(context, tab, view, active: active, back: back),
        ],
      ),
    );
    return Offstage(
      key: _pageKeys.putIfAbsent(tab.id, GlobalKey.new),
      offstage: !active && !previewsTab,
      child: FocusScope(
        canRequestFocus: active,
        skipTraversal: !active,
        child: WorkspaceActivity(
          active: active,
          previewing: previewsTab && !active,
          child: WorkspacePlaybackSelection(
            tabId: preferredPlayback,
            fallbackTabId:
                _desktopDual && preferredPlayback != _workspace.playbackId
                ? _workspace.playbackId
                : null,
            child:
                widget.pageScopeBuilder?.call(
                  tab,
                  content,
                  (location) => _openContentLink(tab, location),
                ) ??
                content,
          ),
        ),
      ),
    );
  }

  Widget _locationView(
    BuildContext context,
    WorkspaceTab tab,
    WorkspaceTab view, {
    required bool active,
    required WorkspaceBackPresentation? back,
  }) {
    final selected = _viewKey(tab) == _viewKey(view);
    final incoming = back?.matches(back.destination, view) ?? false;
    final outgoing = back?.matches(back.source, view) ?? false;
    final current = active && selected;
    final key = _viewKey(view);
    final detached = _desktopDual && tab.id == _workspace.playbackId;
    return Offstage(
      key: ValueKey(('workspace-view', key)),
      offstage: !current && !incoming,
      child: PredictiveBackPageTransition(
        progress: incoming || outgoing
            ? back!.progress
            : kAlwaysDismissedAnimation,
        edge: back?.edge ?? SwipeEdge.left,
        incoming: incoming,
        child: IgnorePointer(
          ignoring: !current,
          child: ExcludeSemantics(
            excluding: !current,
            child: FocusScope(
              canRequestFocus: current,
              skipTraversal: !current,
              child: WorkspaceActivity(
                active: current,
                previewing: incoming && !current,
                child: WorkspaceMediaPermission(
                  allowed: selected,
                  child: PageStorage(
                    bucket: _viewStorage.putIfAbsent(
                      key,
                      PageStorageBucket.new,
                    ),
                    child: WorkspacePageHeader(
                      builder: (context) => _searchHeader(context, view),
                      child: WorkspacePageNavigation(
                        location: view.location,
                        navigate: (location) =>
                            _updatePageLocation(view, location),
                        updateTitle: (title) => _updatePageTitle(view, title),
                        updateMediaTitle: (title) =>
                            _updatePageTitle(view, title, media: true),
                        child: TabPagingScope(
                          progress: _pagingFor(view),
                          child: PageBackScope(
                            controller: _backFor(tab.id),
                            child: Builder(
                              builder: (context) {
                                final page =
                                    widget.pageBuilder?.call(context, view) ??
                                    widget.child;
                                return PlaybackNavigation(
                                  mobile:
                                      _mobile &&
                                          !_television &&
                                          tab.isPlayback &&
                                          !tab.isStory
                                      ? (
                                          tab: tab.id,
                                          coordinator: _mobileMiniPlayer,
                                        )
                                      : null,
                                  onBack: detached
                                      ? _playbackWindowBack
                                      : _usesGestureBack(view)
                                      ? _gestureBack
                                      : _goBack,
                                  onHome: _playbackHome,
                                  onHistory: ({required backwards}) =>
                                      _movePlaybackHistory(
                                        tab.id,
                                        backwards: backwards,
                                      ),
                                  showInPlayer: _playerShowsNavigation,
                                  replacesWindowButtons:
                                      detached &&
                                      playbackWindowUsesPlayerNavigation(
                                        Theme.of(context).platform,
                                      ),
                                  child: RetainedPageLayout(
                                    visible: WorkspaceActivity.isVisible(
                                      context,
                                    ),
                                    child: _mobile
                                        ? _workspaceFrame(context, view, page)
                                        : page,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _selectSection(WorkspaceSection section, {required bool compact}) {
    final reselectingFeatured =
        _workspace.active.isFeatured &&
        (!_desktopDual || !_detachedPlaybackSelected);
    if (_workspace.closeTemporaryBrowsingPages()) {
      _prunePages();
      setState(() {});
    }
    switch (section) {
      case WorkspaceSection.featured:
        if (reselectingFeatured) {
          _featuredSelection.value++;
        } else if (_desktopDual && _displayTab.isFeatured) {
          // The browser may already show Featured while the detached player
          // has priority. Return playback ownership without refreshing it.
          _selectTab(_displayTab.id);
        } else {
          context.go('/featured');
        }
      case WorkspaceSection.home:
        final channels = channelsForSection(section, compact: _compactChannels);
        final previous = _lastChannels[section];
        _selectChannel(
          previous != null && channels.contains(previous)
              ? previous
              : channels.first,
        );
      case WorkspaceSection.dynamic:
        _selectChannel(
          _lastChannels[section] ??
              switch (widget.defaultDynamicTab) {
                DynamicPageTab.dynamic => HomeChannel.dynamic,
                DynamicPageTab.videoDynamic => HomeChannel.videoDynamic,
              },
        );
      case WorkspaceSection.live:
        _selectChannel(HomeChannel.live);
      case WorkspaceSection.mine:
        context.go('/me');
      case WorkspaceSection.messages:
        if (_ios) {
          setState(
            () => _workspace.acceptRoute(
              Uri(path: '/messages'),
              primaryMessages: true,
            ),
          );
        }
        context.go('/messages');
      case WorkspaceSection.downloads:
        context.go('/downloads');
      case WorkspaceSection.settings:
        context.go(
          Uri(
            path: '/settings',
            queryParameters: {
              if (_lastSettingsCategory case final category?)
                'section': category.name,
            },
          ).toString(),
        );
    }
  }

  IconData _sectionIcon(WorkspaceSection section, {bool selected = false}) =>
      switch (section) {
        WorkspaceSection.featured => Icons.video_collection_outlined,
        WorkspaceSection.home =>
          selected ? Icons.home_rounded : Icons.home_outlined,
        WorkspaceSection.dynamic => Icons.rss_feed_rounded,
        WorkspaceSection.live =>
          selected ? Icons.live_tv_rounded : Icons.live_tv_outlined,
        WorkspaceSection.mine =>
          selected ? Icons.person_rounded : Icons.person_outline_rounded,
        WorkspaceSection.messages => Icons.chat_bubble_outline_rounded,
        WorkspaceSection.downloads => Icons.file_download_outlined,
        WorkspaceSection.settings => Icons.tune_rounded,
      };

  void _toggleSidebar() {
    if (_television) return;
    final collapsed = !_sidebarCollapsed;
    if (widget.sidebarCollapsed == null) {
      setState(() => _localSidebarCollapsed = collapsed);
    }
    widget.onSidebarCollapsedChanged?.call(collapsed);
  }

  Widget _sidebarToggle() => IconButton(
    key: const ValueKey('workspace-sidebar-toggle'),
    tooltip: shortcutHint(
      widget.shortcuts,
      ShortcutAction.toggleSidebar,
      _sidebarCollapsed ? '展开侧栏' : '收起侧栏',
    ),
    style: _navigationButtonStyle,
    onPressed: _toggleSidebar,
    icon: AnimatedRotation(
      turns: _sidebarCollapsed ? .5 : 0,
      duration: shouldReduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.easeInOutCubic,
      child: const Icon(Icons.menu_open_rounded, size: 18),
    ),
  );

  Widget _returnToPlaybackButton({required bool enabled}) => IconButton(
    key: const ValueKey('workspace-return-to-playback'),
    tooltip: '回到播放页',
    style: _navigationButtonStyle,
    onPressed: enabled ? _returnToPlayback : null,
    icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
  );

  Widget _sidebarRegion(
    BuildContext context, {
    required bool enabled,
    required bool extended,
  }) {
    final visible = enabled && !_sidebarCollapsed;
    final width = extended ? 164.0 : _sidebarRailWidth;
    final target = _sidebarCollapsed ? 0.0 : width;
    final reduceMotion = shouldReduceMotion(context);
    final region = TweenAnimationBuilder<double>(
      tween: Tween(begin: target, end: target),
      duration: !enabled || reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.easeInOutCubic,
      child: ExcludeFocus(
        excluding: !visible,
        child: ExcludeSemantics(
          excluding: !visible,
          child: IgnorePointer(
            ignoring: !visible,
            child: _sideNavigation(context, extended: extended),
          ),
        ),
      ),
      builder: (context, animatedWidth, child) {
        final currentWidth = !enabled
            ? 0.0
            : reduceMotion
            ? target
            : animatedWidth;
        return SizedBox(
          key: const ValueKey('workspace-sidebar-region'),
          width: currentWidth,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: width,
              maxWidth: width,
              child: Offstage(
                offstage: currentWidth == 0,
                child: Opacity(
                  opacity: (currentWidth / width).clamp(0, 1),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
    return CommandTargetScope<Object>(
      scope: CommandScope.workspace,
      active: enabled && WorkspaceActivity.isActive(context),
      commands: {
        ShortcutAction.toggleSidebar: (stroke) {
          if (stroke.phase == InputPhase.up) return CommandOutcome.noOp;
          _toggleSidebar();
          return CommandOutcome.completed;
        },
      },
      child: region,
    );
  }

  Widget _sideNavigation(BuildContext context, {required bool extended}) {
    final colors = Theme.of(context).colorScheme;
    final section = sectionForLocation(
      _frameTab(context).location,
      compact: _compactChannels,
    );
    if (_television) {
      final tv = TelevisionWorkspace.of(context);
      return SingleChildScrollView(
        key: const ValueKey('workspace-side-navigation'),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Image.asset(
                widget.appIcon.asset,
                width: 36,
                height: 36,
                semanticLabel: '哔帆',
              ),
            ),
            for (final item in [
              ..._primarySections,
              WorkspaceSection.messages,
              WorkspaceSection.downloads,
              WorkspaceSection.settings,
            ])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Material(
                  color: section == item && !_frameTab(context).isPlayback
                      ? colors.primaryContainer
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    key: ValueKey('workspace-nav-${item.name}'),
                    focusNode: tv.link(item),
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _selectSection(item, compact: false),
                    child: Semantics(
                      selected:
                          section == item && !_frameTab(context).isPlayback,
                      button: true,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (extended) ...[
                              Icon(
                                _sectionIcon(item, selected: item == section),
                                size: 21,
                              ),
                              const SizedBox(width: 10),
                            ],
                            Flexible(
                              child: Text(
                                item.label,
                                style: const TextStyle(fontSize: 18),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    Widget entry(
      String label,
      IconData icon,
      bool selected,
      VoidCallback onTap, {
      Key? key,
      bool iconOnly = false,
    }) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Tooltip(
        message: label,
        child: _SelectionSurface(
          selected: selected,
          color: colors.primaryContainer,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Semantics(
              label: iconOnly ? label : null,
              selected: selected,
              button: true,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: extended ? 14 : 4,
                  vertical: iconOnly ? 8 : 13,
                ),
                child: iconOnly
                    ? Center(
                        child: Icon(
                          icon,
                          size: 21,
                          color: selected
                              ? colors.primary
                              : colors.onSurfaceVariant,
                        ),
                      )
                    : extended
                    ? Row(
                        children: [
                          Icon(
                            icon,
                            size: 21,
                            color: selected
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: selected
                                    ? colors.primary
                                    : colors.onSurface,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          Icon(
                            icon,
                            size: 21,
                            color: selected
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              height: 17 / 12,
                              color: selected
                                  ? colors.primary
                                  : Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.color,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compactTools = constraints.maxHeight < 430;
        return Column(
          key: const ValueKey('workspace-side-navigation'),
          children: [
            Expanded(
              child: ListView(
                key: const ValueKey('workspace-primary-navigation'),
                padding: const EdgeInsets.only(top: 8),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Image.asset(
                          widget.appIcon.asset,
                          key: const ValueKey('workspace-brand-logo'),
                          width: 36,
                          height: 36,
                          excludeFromSemantics: true,
                        ),
                        if (extended) ...[
                          const SizedBox(width: 9),
                          Flexible(
                            child: Text(
                              '哔帆',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  for (final item in _primarySections)
                    entry(
                      item.label,
                      _sectionIcon(
                        item,
                        selected:
                            !_frameTab(context).isPlayback && section == item,
                      ),
                      !_frameTab(context).isPlayback && section == item,
                      () => _selectSection(item, compact: _compactChannels),
                      key: ValueKey('workspace-nav-${item.name}'),
                    ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * 0.75,
              ),
              // Extremely short windows retain access to every utility while
              // leaving the primary navigation its own scrollable region.
              child: SingleChildScrollView(
                key: const ValueKey('workspace-utility-navigation'),
                reverse: true,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 20),
                        child: Divider(height: 16),
                      ),
                      entry(
                        '消息',
                        _sectionIcon(WorkspaceSection.messages),
                        section == WorkspaceSection.messages,
                        () => _selectSection(
                          WorkspaceSection.messages,
                          compact: false,
                        ),
                        key: const ValueKey('workspace-nav-messages'),
                        iconOnly: compactTools,
                      ),
                      entry(
                        '下载',
                        _sectionIcon(WorkspaceSection.downloads),
                        section == WorkspaceSection.downloads,
                        () => _selectSection(
                          WorkspaceSection.downloads,
                          compact: false,
                        ),
                        key: const ValueKey('workspace-nav-downloads'),
                        iconOnly: compactTools,
                      ),
                      entry(
                        '设置',
                        _sectionIcon(WorkspaceSection.settings),
                        section == WorkspaceSection.settings,
                        () => _selectSection(
                          WorkspaceSection.settings,
                          compact: false,
                        ),
                        key: const ValueKey('workspace-nav-settings'),
                        iconOnly: compactTools,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _bottomNavigation(BuildContext context) {
    final sections = _bottomSections;
    final tab = _frameTab(context);
    final selected = sectionForLocation(
      tab.location,
      compact: _compactChannels,
    );
    if (!sections.contains(selected)) {
      return _unselectedBottomNavigation(context, sections);
    }
    // A highlighted group can include other pages, such as history under
    // Mine. Featured explicitly refreshes when re-selected.
    final atSelectedDestination = switch (selected) {
      WorkspaceSection.featured => false,
      WorkspaceSection.mine => tab.isAccount,
      WorkspaceSection.settings => tab.isSettings,
      _ => tab.isBrowse,
    };
    return NavigationBar(
      key: const ValueKey('workspace-bottom-navigation'),
      animationDuration: shouldReduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      height: _bottomNavigationHeight,
      labelPadding: EdgeInsets.zero,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final colors = Theme.of(context).colorScheme;
        return _bottomNavigationLabelStyle.copyWith(
          color: states.contains(WidgetState.selected)
              ? colors.onSurface
              : colors.onSurfaceVariant,
        );
      }),
      selectedIndex: sections.indexOf(selected),
      onDestinationSelected: (index) {
        if (sections[index] != selected || !atSelectedDestination) {
          _selectSection(sections[index], compact: true);
        }
      },
      destinations: [
        for (final item in sections)
          NavigationDestination(
            key: ValueKey('workspace-bottom-${item.name}'),
            icon: Icon(_sectionIcon(item), size: _bottomNavigationIconSize),
            selectedIcon: Icon(
              _sectionIcon(item, selected: true),
              size: _bottomNavigationIconSize,
            ),
            label: item.label,
          ),
      ],
    );
  }

  Widget _unselectedBottomNavigation(
    BuildContext context,
    List<WorkspaceSection> sections,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final barTheme = NavigationBarTheme.of(context);
    return Material(
      key: const ValueKey('workspace-bottom-navigation'),
      color: barTheme.backgroundColor ?? colors.surface,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: _bottomNavigationHeight,
          child: Row(
            children: [
              for (final section in sections)
                Expanded(
                  child: Tooltip(
                    message: section.label,
                    child: Semantics(
                      selected: false,
                      button: true,
                      label: section.label,
                      child: InkWell(
                        key: ValueKey('workspace-bottom-${section.name}'),
                        onTap: () => _selectSection(section, compact: true),
                        child: Center(
                          child: ExcludeSemantics(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Keep NavigationDestination's indicator slot
                                // even when no primary destination is selected.
                                Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    const NavigationIndicator(
                                      animation: kAlwaysDismissedAnimation,
                                    ),
                                    Icon(
                                      _sectionIcon(section),
                                      size: _bottomNavigationIconSize,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                                MediaQuery.withClampedTextScaling(
                                  // Match NavigationDestination's label limit.
                                  maxScaleFactor: 1.3,
                                  child: Text(
                                    section.label,
                                    style: _bottomNavigationLabelStyle.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabStrip(
    BuildContext context, {
    Widget? navigationTools,
    required bool showTrailingSidebarToggle,
    Size? nativeCaption,
  }) {
    return ColoredBox(
      color: BiliSurfaces.of(context).tabStrip,
      child: SizedBox(
        key: const ValueKey('workspace-tabs-toolbar'),
        height:
            navigationTools != null ||
                workspaceHeaderVisibleForPlatform(Theme.of(context).platform)
            ? desktopCaptionHeight
            : 42,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _dragArea(context),
            Row(
              children: [
                if (nativeCaption != null) SizedBox(width: nativeCaption.width),
                ?navigationTools,
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: _horizontalTabs(
                          key: const ValueKey('workspace-tab-strip'),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final tab in _workspace.visibleTabs)
                                _tab(context, tab),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 42,
                        child: IconButton(
                          key: const ValueKey('new-workspace-tab'),
                          tooltip: shortcutHint(
                            widget.shortcuts,
                            ShortcutAction.newTab,
                            '新建标签页',
                          ),
                          onPressed: _newTab,
                          icon: const Icon(Icons.add, size: 18),
                        ),
                      ),
                    ],
                  ),
                ),
                // Keep the tabs in place when switching to a playback tab.
                if (showTrailingSidebarToggle) _sidebarToggle(),
                const SizedBox(width: 24),
                if (widget.windowControlsBuilder case final builder?
                    when workspaceHeaderVisible)
                  builder(context),
              ],
            ),
          ],
        ),
      ),
    );
  }

  bool _usesGestureBack(WorkspaceTab tab) =>
      tab.isTopic || tab.isArticle || tab.isArticleCollection;

  Widget _backButton({bool caption = false, bool closeSeparateTab = false}) =>
      IconButton(
        key: const ValueKey('workspace-back'),
        tooltip: '返回上一页',
        onPressed: closeSeparateTab
            ? (_canGestureBack ? _gestureBack : null)
            : (_canGoBack ? _goBack : null),
        style: caption ? _navigationButtonStyle : null,
        icon: caption
            ? const Icon(Icons.arrow_back_rounded, size: 18)
            : const Icon(Icons.arrow_back, size: 20),
      );

  Widget _homeButton({bool caption = false}) => IconButton(
    key: const ValueKey('workspace-playback-home'),
    tooltip: '回到主页',
    onPressed: _playbackHome,
    style: caption ? _navigationButtonStyle : null,
    icon: Icon(Icons.home_outlined, size: caption ? 18 : 20),
  );

  Widget _horizontalTabs({
    required Key key,
    required Widget child,
    EdgeInsetsGeometry padding = EdgeInsets.zero,
  }) => ScrollConfiguration(
    behavior: const SmoothScrollBehavior(horizontalMouseWheel: true),
    child: SingleChildScrollView(
      key: key,
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: child,
    ),
  );

  Widget _tab(BuildContext context, WorkspaceTab tab) {
    final selected = tab.id == _frameTab(context).id;
    // Desktop has one persistent strip. Mobile keeps a separate strip per
    // retained view, including both sides of a back gesture.
    final owner = _viewKey(_mobile ? _frameTab(context) : tab);
    final canCloseWithMouse = !_singlePage && !_dualTabs && !tab.pinned;
    final colors = Theme.of(context).colorScheme;
    TapUpDetails? pointerTap;
    return Padding(
      key: _tabKeys.putIfAbsent((owner.$1, owner.$2, tab.id), GlobalKey.new),
      padding: const EdgeInsets.only(left: 3, top: 4),
      child: GestureDetector(
        supportedDevices: const {PointerDeviceKind.mouse},
        onTertiaryTapUp: canCloseWithMouse && widget.closeTabOnMiddleClick
            ? (_) => _closeTab(tab.id)
            : null,
        onSecondaryTapUp: canCloseWithMouse && widget.closeTabOnRightClick
            ? (_) => _closeTab(tab.id)
            : null,
        child: _SelectionSurface(
          selected: selected,
          color: colors.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
          child: InkWell(
            key: ValueKey('workspace-tab-${tab.id}'),
            // InkWell reports accepted pointer taps before onTap. Keyboard
            // and accessibility activation invoke onTap directly.
            onTapUp: (details) => pointerTap = details,
            onTap: () {
              final tap = pointerTap;
              pointerTap = null;
              _tapTab(tab, tap);
            },
            borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
            child: Semantics(
              selected: selected,
              button: true,
              child: SizedBox(
                width: tab.pinned ? 116 : 176,
                height: 38,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Icon(_tabIcon(tab), size: 15),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ContentTransition(
                        identity: tab.id,
                        motion: ContentMotion.label,
                        animateOnMount: _insertedTab == tab.id,
                        child: Text(
                          _dualTabs && !tab.isPlayback
                              ? '浏览 · ${tab.title}'
                              : tab.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                    if (widget.playbackManager case final manager?
                        when tab.isPlayback &&
                            WorkspaceActivity.isVisible(context))
                      _TabSoundButton(manager: manager, tab: tab),
                    if (!tab.pinned && (!_dualTabs || tab.isPlayback))
                      IconButton(
                        key: ValueKey('close-workspace-tab-${tab.id}'),
                        tooltip: '关闭${tab.title}',
                        onPressed: () => _closeTab(tab.id),
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.close, size: 13),
                      )
                    else
                      const SizedBox(width: 12),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  IconData _tabIcon(WorkspaceTab tab) => switch (tab.location.path) {
    '/'
        when sectionForLocation(tab.location, compact: false) ==
            WorkspaceSection.dynamic =>
      _sectionIcon(WorkspaceSection.dynamic),
    '/featured' => _sectionIcon(WorkspaceSection.featured),
    '/me' => _sectionIcon(WorkspaceSection.mine),
    '/messages' => _sectionIcon(WorkspaceSection.messages),
    '/downloads' => _sectionIcon(WorkspaceSection.downloads),
    '/search' => BiliIcons.search,
    '/history' => BiliIcons.history,
    '/settings' => _sectionIcon(WorkspaceSection.settings),
    _ when tab.isTopic => Icons.tag_rounded,
    _ when tab.isDynamicDetail => _sectionIcon(WorkspaceSection.dynamic),
    _ when tab.isArticle => Icons.article_outlined,
    _ when tab.isArticleCollection => Icons.library_books_outlined,
    _ =>
      tab.isProfile
          ? Icons.person_outline
          : tab.isPlayback
          ? BiliIcons.playCount
          : BiliIcons.home,
  };

  Widget? _channelBar(
    BuildContext context, {
    required bool compact,
    bool integrated = false,
  }) {
    final active = _frameTab(context);
    if (active.location.path == '/history' ||
        active.location.path == '/downloads' ||
        active.location.path == '/messages' ||
        active.location.path == '/settings' ||
        active.location.path == '/me') {
      return null;
    }
    if (!_compactChannels &&
        active.location.queryParameters['channel'] == 'live') {
      return ContentTransition.arrival(
        part: ArrivalPart.header,
        child: _liveSectionBar(context, integrated: integrated),
      );
    }
    final selected = active.isBrowse
        ? HomeChannel.primaryValues
              .where(
                (channel) =>
                    channel.name ==
                    (active.location.queryParameters['channel'] == 'ranking'
                        ? 'popular'
                        : active.location.queryParameters['channel'] ??
                              'recommended'),
              )
              .firstOrNull
        : null;
    final section = sectionForLocation(
      active.location,
      compact: _compactChannels,
    );
    final tabs = channelsForSection(section, compact: _compactChannels);
    final equalWidthTabs = compact && section == WorkspaceSection.dynamic;
    final strip = SizedBox(
      height: PageTabStyle.barHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final buttonStyle = integrated
              ? PageTabStyle.integratedButtonStyle(context)
              : PageTabStyle.buttonStyle(context, fontSize: 14);
          return _horizontalTabs(
            key: const ValueKey('home-channel-strip'),
            padding: equalWidthTabs
                ? EdgeInsets.zero
                : const EdgeInsets.symmetric(horizontal: 10),
            child: PagingTabStrip<HomeChannel>(
              tabs: tabs,
              value: selected,
              progress: _pagingFor(active),
              onSelected: _selectChannel,
              itemKey: (channel) => ValueKey('channel-${channel.name}'),
              spacing: integrated
                  ? 1
                  : equalWidthTabs
                  ? 0
                  : 3,
              filledSelection: integrated,
              unselectedColor: integrated
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : null,
              buttonStyle: buttonStyle.copyWith(
                fixedSize: equalWidthTabs
                    ? WidgetStatePropertyAll(
                        Size.fromWidth(constraints.maxWidth / tabs.length),
                      )
                    : null,
              ),
              labelBuilder: (context, channel) => PageTabStyle.label(
                channel.label,
                icon: integrated ? null : _channelIcon(channel),
              ),
            ),
          );
        },
      ),
    );
    return ContentTransition.arrival(part: ArrivalPart.header, child: strip);
  }

  Widget _liveSectionBar(BuildContext context, {required bool integrated}) {
    final sections = HomeChannel.live.sections;
    final requested = _frameTab(context).location.queryParameters['section'];
    final selected = sections.contains(requested) ? requested : sections.first;
    return SizedBox(
      height: PageTabStyle.barHeight,
      child: _horizontalTabs(
        key: const ValueKey('workspace-live-section-strip'),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: PagingTabStrip<String>(
          tabs: sections,
          value: selected,
          onSelected: _selectLiveSection,
          itemKey: (section) => ValueKey('workspace-live-section-$section'),
          buttonStyle: integrated
              ? PageTabStyle.integratedButtonStyle(context)
              : PageTabStyle.buttonStyle(context, fontSize: 14),
          filledSelection: integrated,
          unselectedColor: integrated
              ? Theme.of(context).colorScheme.onSurfaceVariant
              : null,
          labelBuilder: (context, section) => PageTabStyle.label(
            section,
            icon: integrated
                ? null
                : switch (section) {
                    '我的关注' => Icons.favorite_border_rounded,
                    '观看记录' => Icons.history_rounded,
                    _ => Icons.live_tv_outlined,
                  },
          ),
        ),
      ),
    );
  }

  ValueNotifier<ProviderContainer?> _categoryScope(String id) =>
      _categoryScopes.putIfAbsent(id, () => ValueNotifier(null));

  Widget _searchCategories(WorkspaceTab tab) {
    const categories = SearchCategoryBar(integrated: true);
    // Mobile frames already live in the page's provider scope. On desktop
    // only the active header sits outside the retained stack of pages.
    if (_mobile) return categories;
    return ValueListenableBuilder(
      valueListenable: _categoryScope(tab.id),
      builder: (_, container, _) => container == null
          ? const SizedBox.shrink()
          : UncontrolledProviderScope(container: container, child: categories),
    );
  }

  Widget _searchHeader(BuildContext context, WorkspaceTab tab) {
    if (_wideSidebar(_navigationWidth)) {
      if (!_mobile) {
        final scope = _categoryScope(tab.id);
        final container = ProviderScope.containerOf(context);
        if (!identical(scope.value, container)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                context.mounted &&
                identical(_categoryScopes[tab.id], scope)) {
              scope.value = container;
            }
          });
        }
      }
      return const SizedBox.shrink();
    }
    return LayoutBuilder(
      builder: (context, constraints) => _navigationHeader(
        context,
        constraints,
        const SearchCategoryBar(),
        showTools: true,
      ),
    );
  }

  bool _navigationToolsVisible(BuildContext context, {required bool compact}) =>
      switch (sectionForLocation(_frameTab(context).location, compact: false)) {
        WorkspaceSection.dynamic => !compact,
        WorkspaceSection.mine ||
        WorkspaceSection.messages ||
        WorkspaceSection.downloads ||
        WorkspaceSection.settings => false,
        _ => true,
      };

  Widget _navigationHeader(
    BuildContext context,
    BoxConstraints constraints,
    Widget? navigation, {
    bool? showTools,
    bool compact = false,
  }) {
    if (!(showTools ?? _navigationToolsVisible(context, compact: compact))) {
      if (navigation == null &&
          (_dualTabs || _singlePage) &&
          widget.windowControlsBuilder == null &&
          _frameShowsBack(context) &&
          _frameTab(context).location.path != '/me') {
        return SizedBox(
          key: const ValueKey('workspace-page-back-header'),
          height: 42,
          child: Align(alignment: Alignment.centerLeft, child: _backButton()),
        );
      }
      return navigation ?? const SizedBox.shrink();
    }
    if (_television) return _tools(context, navigation: navigation);
    return compact || constraints.maxWidth < 760
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [_tools(context), ?navigation],
          )
        : _tools(context, navigation: navigation, inlineNavigation: true);
  }

  IconData _channelIcon(HomeChannel channel) => switch (channel) {
    HomeChannel.recommended => BiliIcons.home,
    HomeChannel.popular => Icons.local_fire_department_outlined,
    HomeChannel.dynamic => Icons.rss_feed_rounded,
    HomeChannel.videoDynamic => Icons.video_library_outlined,
    HomeChannel.bangumi => Icons.live_tv_outlined,
    HomeChannel.guochuang => Icons.animation_outlined,
    HomeChannel.live => Icons.live_tv,
    HomeChannel.cinema => Icons.movie_outlined,
    HomeChannel.categories => BiliIcons.categories,
    HomeChannel.ranking => BiliIcons.ranking,
    HomeChannel.watchLater => BiliIcons.watchLater,
    HomeChannel.favorites => BiliIcons.favorite,
  };

  Widget? _interfaceModeShortcut(BuildContext context) {
    final scope = TelevisionScope.maybeOf(context);
    if (scope == null || !scope.showModeShortcut) return null;
    return IconButton(
      key: const ValueKey('interface-mode-shortcut'),
      tooltip: '界面模式',
      autofocus: !scope.enabled && ModalRoute.isCurrentOf(context) != false,
      onPressed: scope.chooseMode,
      icon: const Icon(Icons.devices),
    );
  }

  Widget _tools(
    BuildContext context, {
    Widget? navigation,
    bool inlineNavigation = false,
  }) => SizedBox(
    key: const ValueKey('workspace-common-tools'),
    child: SearchEntryHeader(
      key: ValueKey(('search-entry', _frameTab(context).id)),
      controller: _searchFor(_frameTab(context)),
      onSearch: _search,
      navigation: navigation,
      inlineNavigation: inlineNavigation,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_frameShowsBack(context) && widget.windowControlsBuilder == null)
            _backButton(),
          if (widget.accountBuilder case final builder?) ...[
            builder(context),
            const SizedBox(width: 5),
          ],
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 5),
          ?_interfaceModeShortcut(context),
          if (_frameTab(context).location.path != '/' &&
              _frameTab(context).location.path != '/search' &&
              !_compactChannels) ...[
            _tool('观看历史', BiliIcons.history, '/history'),
            _tool('下载', Icons.download_outlined, '/downloads'),
            _tool('设置', BiliIcons.settings, '/settings'),
          ],
        ],
      ),
    ),
  );
  Widget _tool(String tooltip, IconData icon, String route) => IconButton(
    tooltip: tooltip,
    onPressed: () => route == '/settings'
        ? _selectSection(WorkspaceSection.settings, compact: false)
        : context.go(route),
    constraints: const BoxConstraints.tightFor(width: 34, height: 34),
    padding: EdgeInsets.zero,
    icon: Icon(icon, size: 18),
  );
}

// Rounded Material surfaces apply color changes immediately. Tween only the
// fill so the InkWell, focus and pointer targets stay in place.
class _SelectionSurface extends StatelessWidget {
  const _SelectionSurface({
    required this.selected,
    required this.color,
    required this.borderRadius,
    required this.child,
  });

  final bool selected;
  final Color color;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = AppTransitionScope.durationOf(context);
    final target = selected ? 1.0 : 0.0;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: target),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (_, progress, child) {
        final value = duration == Duration.zero ? target : progress;
        return Material(
          color: value == 0
              ? Colors.transparent
              : color.withValues(alpha: color.a * value),
          borderRadius: borderRadius,
          child: child,
        );
      },
      child: child,
    );
  }
}

class _TabSoundButton extends StatelessWidget {
  const _TabSoundButton({required this.manager, required this.tab});

  final PlaybackManager manager;
  final WorkspaceTab tab;

  @override
  Widget build(BuildContext context) => StreamBuilder<void>(
    stream: manager.sessionChanges,
    builder: (context, _) {
      final session = manager.sessionFor(tab.id);
      if (session == null) return const SizedBox.shrink();
      return PlaybackSnapshotBuilder(
        snapshots: session.snapshots,
        select: (snapshot) =>
            (snapshot.phase == PlaybackPhase.playing, snapshot.volume == 0),
        builder: (context, snapshot) {
          if (snapshot.phase != PlaybackPhase.playing) {
            return const SizedBox.shrink();
          }
          final muted = snapshot.volume == 0;
          return IconButton(
            tooltip: muted ? '取消标签页静音' : '将标签页静音',
            onPressed: () => session.toggleMute(tabOnly: true),
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            padding: EdgeInsets.zero,
            icon: Icon(
              muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
              size: 16,
            ),
          );
        },
      );
    },
  );
}
