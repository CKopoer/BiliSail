import '../features/settings/domain/app_settings.dart';

/// An in-memory browsing workspace. Routes remain shareable without tab IDs.
final class WorkspaceTab {
  const WorkspaceTab({
    required this.id,
    required this.location,
    this.pinned = false,
    this.playbackTitle,
    this.mediaTitle,
  });

  final String id;
  final Uri location;
  final bool pinned;
  final String? playbackTitle;

  /// The selected part, episode or feed item can change within one tab.
  final String? mediaTitle;

  bool get isVideo => location.path.startsWith('/video/');
  bool get isPgc => location.path.startsWith('/pgc/');
  bool get isCourse => location.path.startsWith('/course/');
  bool get isLive => location.path.startsWith('/live/');
  bool get isOffline => location.path.startsWith('/offline/');
  bool get isStory =>
      location.pathSegments.length == 2 &&
      location.pathSegments.first == 'story';
  bool get isFeatured => location.path == '/featured';
  bool get isPlayback =>
      isStory || isVideo || isPgc || isCourse || isLive || isOffline;
  bool get isProfile =>
      location.pathSegments.length == 2 &&
      location.pathSegments.first == 'user';
  bool get isTopic =>
      location.pathSegments.length == 2 &&
      location.pathSegments.first == 'topic';
  bool get isDynamicDetail => location.path.startsWith('/dynamic/');
  bool get isArticle =>
      location.path.startsWith('/article/') ||
      location.path.startsWith('/opus/');
  bool get isArticleCollection => location.path.startsWith('/article-list/');
  bool get hasOwnNavigation =>
      isTopic || isDynamicDetail || isArticle || isArticleCollection;
  bool get isBrowse => location.path == '/';
  bool get isAccount => location.path == '/me';
  bool get isMessages => location.path == '/messages';
  bool get isDownloads => location.path == '/downloads';
  bool get isSettings => location.path == '/settings';
  bool get isRoot =>
      isBrowse ||
      isFeatured ||
      isAccount ||
      isMessages ||
      isDownloads ||
      isSettings;

  String get title {
    if (isFeatured || isStory) return '精选';
    if (isBrowse) return pinned ? '首页' : '浏览';
    if (location.path == '/search') {
      final query = location.queryParameters['q'] ?? '';
      return query.isEmpty ? '搜索' : '搜索：$query';
    }
    if (location.path == '/history') return '观看历史';
    if (location.path == '/messages') return '我的消息';
    if (location.path == '/settings') return '设置';
    if (location.path == '/downloads') return '下载';
    if (location.path == '/me') return '我的';
    if (isOffline) return '离线播放';
    if (isVideo) return playbackTitle ?? location.pathSegments.last;
    if (isCourse) return '课程 · ${location.pathSegments.last}';
    if (isPgc) return playbackTitle ?? '影视 · ${location.pathSegments.last}';
    if (isLive) return playbackTitle ?? '直播 · ${location.pathSegments.last}';
    if (isProfile) return '用户主页 · ${location.pathSegments.last}';
    if (isTopic) return '话题 · ${location.pathSegments.last}';
    if (isArticle) return '专栏 · ${location.pathSegments.last}';
    if (isArticleCollection) return '文集 · ${location.pathSegments.last}';
    if (isDynamicDetail) return '动态详情';
    return '浏览';
  }

  Uri get route => location.replace(
    queryParameters: {...location.queryParameters, 'tab': id},
  );
}

typedef _PlaybackVisit = ({Uri location, String? browseOrigin, int depth});

final class WorkspaceTabs {
  // Single/dual mode bounds mounted pages, independently of route history.
  // In multi-tab mode this is the budget for non-playback pages including home.
  static const maximumTabs = 16;
  static const maximumHistory = 64;
  int playbackTabLimit = AppSettings.defaultPlaybackTabLimit;
  final List<WorkspaceTab> _tabs = [
    WorkspaceTab(
      id: 'home',
      location: Uri(path: '/'),
      pinned: true,
    ),
  ];
  // Only a manual move separates the strip from the original retention order.
  // URL reuse and cache eviction must continue to pick the same page.
  List<String>? _retentionOrder;
  String _activeId = 'home';
  int _nextId = 1;
  // Keep only immutable route metadata when evicting a mounted browsing page.
  final List<WorkspaceTab> _backHistory = [];
  final Set<String> _unopenedTabs = {};
  bool _dualMode = false;
  bool _singleMode = false;
  String _browseId = 'home';
  String? _playbackId;
  final List<String> _playbackVisits = [];
  final List<_PlaybackVisit> _playbackHistory = [];
  final List<_PlaybackVisit> _playbackForward = [];
  List<String>? _playbackTraversal;
  ({String id, Uri location, List<WorkspaceTab> history})? _playbackEntry;
  ({
    String tabId,
    String browseId,
    Uri rootLocation,
    List<WorkspaceTab> history,
  })?
  _messagesReturnPoint;

  bool get canReturnFromMessages =>
      active.isMessages && _messagesReturnPoint != null;

  /// Mobile inbox Back restores its entry page, including the root channel.
  bool returnFromMessages() {
    final point = _messagesReturnPoint;
    if (!active.isMessages || point == null) return false;
    _messagesReturnPoint = null;
    updateLocation('home', point.rootLocation);
    final originExists = _tabs.any((tab) => tab.id == point.tabId);
    _browseId = _tabs.any((tab) => tab.id == point.browseId && !tab.isPlayback)
        ? point.browseId
        : 'home';
    _activate(originExists ? point.tabId : 'home');
    _backHistory
      ..clear()
      ..addAll(
        originExists
            ? point.history.where((visit) => _resolveVisit(visit) != null)
            : const <WorkspaceTab>[],
      );
    _trimHistory();
    return true;
  }

  /// Dual mode projects the retained workspace onto a browsing and a playback
  /// slot. Existing tabs survive mode changes; new media reuse one page/session.
  void setDualMode(bool enabled) {
    if (_dualMode == enabled) return;
    _dualMode = enabled;
    if (!enabled) return;
    if (active.isPlayback) {
      _playbackId = activeId;
    } else {
      _browseId = activeId;
    }
    if (!_tabs.any((tab) => tab.id == _playbackId)) {
      _playbackId = latestPlayback?.id;
    }
    if (!_tabs.any((tab) => tab.id == _browseId && !tab.isPlayback)) {
      _browseId = 'home';
    }
  }

  /// Single-page Back consumes visits and releases pages no longer in history.
  /// Mode changes alone retain every page and its playback owner.
  void setSingleMode(bool enabled) {
    _singleMode = enabled;
    if (enabled) _playbackId ??= latestPlayback?.id;
  }

  bool get _sharedPlayer => _singleMode || _dualMode;

  bool atCapacity({required bool playback}) =>
      !_sharedPlayer &&
      (!playback || playbackTabLimit != 0) &&
      _tabs.where((tab) => tab.isPlayback == playback).length >=
          (playback ? playbackTabLimit : maximumTabs);

  List<WorkspaceTab> get visibleTabs => !_dualMode
      ? tabs
      : [
          _tabs.firstWhere((tab) => tab.id == _browseId),
          if (_playbackId case final id?) ..._tabs.where((tab) => tab.id == id),
        ];

  String get browseId => _browseId;
  String? get playbackId => _playbackId;

  /// Most recently visited media page that is still retained in the workspace.
  /// Unlike Back history, this stays bounded by the open pages, not visit count.
  WorkspaceTab? get latestPlayback {
    for (final id in _playbackVisits.reversed) {
      final tab = _tabs
          .where((tab) => tab.id == id && tab.isPlayback)
          .firstOrNull;
      if (tab != null) return tab;
    }
    return null;
  }

  List<Uri> get playbackHistory =>
      List.unmodifiable(_playbackHistory.map((visit) => visit.location));
  Iterable<Uri> get recentPlaybackLocations =>
      _playbackHistory.reversed.map((visit) => visit.location);
  bool get hasPlaybackHistory => _playbackHistory.isNotEmpty;
  bool get canGoBackBrowsing => _browseId != 'home';

  /// Selecting a primary destination leaves the temporary browsing stack.
  bool closeTemporaryBrowsingPages() {
    if (!_dualMode) return false;
    final temporary = _tabs
        .where((tab) => !tab.pinned && !tab.isPlayback)
        .toList();
    if (temporary.isEmpty) return false;
    _browseId = 'home';
    _backHistory.removeWhere((visit) => !visit.pinned && !visit.isPlayback);
    for (final tab in temporary) {
      close(tab.id);
    }
    return true;
  }

  WorkspaceTab? _resolveVisit(WorkspaceTab visit) =>
      _tabs.where((tab) => tab.id == visit.id).firstOrNull ??
      (_sharedPlayer && !visit.isPlayback ? visit : null);

  WorkspaceTab? _previousVisit({
    required bool includePlayback,
    required String leaving,
  }) {
    for (final visit in _backHistory.reversed) {
      if (visit.id == leaving) continue;
      final tab = _resolveVisit(visit);
      if (tab != null && (includePlayback || !tab.isPlayback)) return tab;
    }
    return null;
  }

  void _consumeBackThrough(String id) {
    final index = _backHistory.lastIndexWhere((visit) => visit.id == id);
    _backHistory.removeRange(index < 0 ? 0 : index, _backHistory.length);
  }

  /// In a shared iOS window a detail can return to the player that opened it.
  /// Detached desktop windows keep media out of the browser's history.
  bool goBackBrowsing({bool includePlayback = false}) {
    if (!canGoBackBrowsing) return false;
    final leaving = _browseId;
    final destination =
        _previousVisit(includePlayback: includePlayback, leaving: leaving) ??
        _tabs.first;
    _consumeBackThrough(destination.id);
    _restoreVisit(destination);
    final browse = destination.isPlayback
        ? _previousVisit(includePlayback: false, leaving: leaving) ??
              _tabs.first
        : destination;
    _browseId = browse.id;
    close(leaving);
    if (destination.isPlayback) _mountVisit(browse);
    _trimHistory();
    return true;
  }

  WorkspaceTab? get _playbackBrowseOrigin {
    final id = _playbackHistory.lastOrNull?.browseOrigin;
    if (id == null || _backHistory.lastOrNull?.id != id) return null;
    return _resolveVisit(_backHistory.last);
  }

  void clearPlaybackHistory() {
    _playbackHistory.clear();
    _playbackForward.clear();
    _playbackTraversal = null;
  }

  void clearMediaTitles() {
    for (var index = 0; index < _tabs.length; index++) {
      final tab = _tabs[index];
      if (tab.playbackTitle == null && tab.mediaTitle == null) continue;
      _tabs[index] = WorkspaceTab(
        id: tab.id,
        location: tab.location,
        pinned: tab.pinned,
      );
    }
  }

  bool movePlaybackHistory(String id, {required bool backwards}) {
    if (id != _activeId && (!_dualMode || id != _playbackId)) return false;
    final tab = _tabs
        .where((tab) => tab.id == id && tab.isPlayback)
        .firstOrNull;
    if (tab == null) return false;
    if (id == _playbackId && _movePlaybackSlot(tab, backwards: backwards)) {
      _activate(id);
      return true;
    }
    if (_dualMode) return false;
    // Snapshot the retained media visits for a traversal. Selecting a history
    // item updates the most-recent playback without rearranging this order.
    final order = _playbackTraversal ??= List.of(_playbackVisits);
    final index = order.indexOf(id);
    final next = index + (backwards ? -1 : 1);
    if (index < 0 || next < 0 || next >= order.length) return false;
    _activate(order[next], traversingPlayback: true);
    return true;
  }

  bool _movePlaybackSlot(WorkspaceTab tab, {required bool backwards}) {
    final from = backwards ? _playbackHistory : _playbackForward;
    final to = backwards ? _playbackForward : _playbackHistory;
    if (from.isEmpty || !updateLocation(tab.id, from.last.location)) {
      return false;
    }
    final visit = from.removeLast();
    to.add((
      location: tab.location,
      browseOrigin: visit.browseOrigin,
      depth: visit.depth,
    ));
    return true;
  }

  /// Leave all media visits in single mode; other modes retain playback.
  void returnFromPlayback() {
    if (_dualMode) {
      select(_browseId);
      return;
    }
    if (!_singleMode) {
      acceptRoute(Uri(path: '/'));
      return;
    }
    final visits = [..._backHistory, active];
    final firstMedia = visits.indexWhere((tab) => tab.isPlayback);
    final retained = firstMedia < 0
        ? <WorkspaceTab>[]
        : visits.take(firstMedia).toList();
    final entry = _playbackEntry;
    if (entry != null && _tabs.any((tab) => tab.id == entry.id)) {
      _activeId = entry.id;
      updateLocation(entry.id, entry.location);
      retained
        ..clear()
        ..addAll(entry.history.where((visit) => _resolveVisit(visit) != null));
    } else {
      _restoreVisit(retained.isEmpty ? _tabs.first : retained.removeLast());
    }
    _playbackEntry = null;
    _browseId = _activeId;
    _backHistory
      ..clear()
      ..addAll(retained);
    for (final tab in _tabs.where((tab) => tab.isPlayback).toList()) {
      close(tab.id);
    }
    clearPlaybackHistory();
    _trimHistory();
  }

  List<WorkspaceTab> get tabs => List.unmodifiable(_tabs);
  Iterable<WorkspaceTab> get _retainedTabs {
    final order = _retentionOrder;
    if (order == null) return _tabs;
    final byId = {for (final tab in _tabs) tab.id: tab};
    return order.map((id) => byId[id]).nonNulls;
  }

  void _insertTab(WorkspaceTab tab, {bool afterActive = false}) {
    final order = _retentionOrder;
    if (order != null) {
      order.insert(
        afterActive ? order.indexOf(activeId) + 1 : order.length,
        tab.id,
      );
    }
    _tabs.insert(afterActive ? activeIndex + 1 : _tabs.length, tab);
  }

  /// [targetIndex] is the final strip index, including the fixed root.
  /// Moving a tab is neither a visit nor a request to mount its page.
  bool moveTab(String id, int targetIndex) {
    if (_sharedPlayer || targetIndex <= 0 || targetIndex >= _tabs.length) {
      return false;
    }
    final index = _tabs.indexWhere((tab) => tab.id == id);
    if (index < 0 || index == targetIndex || _tabs[index].pinned) return false;
    _retentionOrder ??= [for (final tab in _tabs) tab.id];
    _tabs.insert(targetIndex, _tabs.removeAt(index));
    return true;
  }

  String get activeId => _activeId;
  int get activeIndex => _tabs.indexWhere((tab) => tab.id == _activeId);
  WorkspaceTab get active => _tabs[activeIndex];

  bool shouldMount(String id) => !_unopenedTabs.contains(id);
  bool get canGoBack {
    if (_singleMode && active.pinned) return false;
    if (_dualMode) return active.isPlayback || canGoBackBrowsing;
    if (_singleMode) return true;
    return _previousVisit(includePlayback: true, leaving: activeId) != null;
  }

  // A visit to an ordinary page followed by a return to the same player
  // must be unwound before an older source change in that player.
  bool get _popMediaFirst =>
      _sharedPlayer &&
      active.isPlayback &&
      hasPlaybackHistory &&
      (!_singleMode || _backHistory.length <= _playbackHistory.last.depth);

  /// Resolves a preview without selecting a page or consuming its history.
  WorkspaceTab? backDestination({
    bool fromMessages = false,
    bool includePlayback = false,
  }) {
    WorkspaceTab rootAt(Uri location) =>
        WorkspaceTab(id: 'home', location: location, pinned: true);
    if (fromMessages && canReturnFromMessages) {
      final point = _messagesReturnPoint;
      if (point == null) return null;
      final origin = _tabs.where((tab) => tab.id == point.tabId).firstOrNull;
      return origin == null || origin.id == 'home'
          ? rootAt(point.rootLocation)
          : origin;
    }
    if (!canGoBack) return null;
    if (_popMediaFirst) {
      final origin = _singleMode || includePlayback
          ? _playbackBrowseOrigin
          : null;
      if (origin != null) return origin;
      return WorkspaceTab(
        id: activeId,
        location: _playbackHistory.last.location,
      );
    }
    if (_dualMode && active.isPlayback) {
      return _tabs.firstWhere((tab) => tab.id == _browseId);
    }
    return _previousVisit(
          includePlayback: !_dualMode || includePlayback,
          leaving: activeId,
        ) ??
        (_dualMode || _singleMode ? _tabs.first : null);
  }

  void _activate(String id, {bool traversingPlayback = false}) {
    _unopenedTabs.remove(id);
    if (id != _activeId) {
      if (!traversingPlayback) _playbackTraversal = null;
      _backHistory.add(active);
      if (!_sharedPlayer && _backHistory.length > maximumHistory) {
        _backHistory.removeRange(0, _backHistory.length - maximumHistory);
      }
      _activeId = id;
    }
    if (active.isPlayback) {
      _rememberPlaybackVisit();
      if (_playbackId != id) {
        _playbackHistory.clear();
        _playbackForward.clear();
      }
      _playbackId = id;
    } else {
      _browseId = id;
    }
  }

  void _rememberPlaybackVisit() {
    _playbackVisits
      ..remove(_activeId)
      ..add(_activeId);
  }

  /// Leave the media slot mounted. Selecting it again re-adds the browser
  /// visit, restoring the exact depth used to order media and page history.
  bool minimizePlayback(String id) {
    if (id != activeId || !active.isPlayback) return false;
    final previous = _dualMode
        ? _tabs.where((tab) => tab.id == _browseId).firstOrNull
        : _previousVisit(includePlayback: false, leaving: id);
    // The root may currently be the autoplay feed. Do not let that feed
    // immediately take playback away from the newly minimized video.
    if ((previous == null || previous.isFeatured) && _tabs.first.isFeatured) {
      _tabs[0] = WorkspaceTab(
        id: 'home',
        location: Uri(path: '/'),
        pinned: true,
      );
    }
    final destination = previous == null || previous.isFeatured
        ? _tabs.first
        : previous;
    _consumeBackThrough(destination.id);
    _restoreVisit(destination);
    _browseId = destination.id;
    _trimHistory();
    return true;
  }

  /// Back traverses visits, rather than the visual order of the tab strip.
  bool goBack({bool includePlayback = false}) {
    if (!canGoBack) return false;
    if (_popMediaFirst) {
      final origin = _singleMode || includePlayback
          ? _playbackBrowseOrigin
          : null;
      if (!_movePlaybackSlot(active, backwards: true)) return false;
      if (origin != null) {
        // A -> profile -> B. Restore A in the hidden slot as B returns to
        // the profile; its next Back can now reveal the original A.
        _consumeBackThrough(origin.id);
        _restoreVisit(origin);
        _browseId = origin.id;
        _trimHistory();
      }
      return true;
    }
    if (_dualMode) {
      return active.isPlayback
          ? close(activeId)
          : goBackBrowsing(includePlayback: includePlayback);
    }
    _trimHistory();
    final leaving = _activeId;
    _playbackTraversal = null;
    final previous =
        _previousVisit(includePlayback: true, leaving: leaving) ?? _tabs.first;
    _consumeBackThrough(previous.id);
    _restoreVisit(previous);
    if (!active.isPlayback) {
      _browseId = _activeId;
    } else if (_playbackId != activeId) {
      _playbackId = activeId;
      clearPlaybackHistory();
    }
    if (active.isPlayback) _rememberPlaybackVisit();
    _trimHistory();
    if (_singleMode && !_backHistory.any((visit) => visit.id == leaving)) {
      close(leaving);
    }
    return true;
  }

  void _trimHistory() {
    while (_backHistory.isNotEmpty && _backHistory.last.id == _activeId) {
      _backHistory.removeLast();
    }
  }

  WorkspaceTab addBrowseTab() {
    if (_dualMode) {
      select(_browseId);
      return active;
    }
    if (_singleMode || atCapacity(playback: false)) return active;
    final tab = WorkspaceTab(
      id: 'tab-${_nextId++}',
      location: Uri(path: '/'),
    );
    _insertTab(tab);
    _activate(tab.id);
    return tab;
  }

  /// Keep the current selection and its visit history until this link is used.
  bool addBackgroundTab(Uri route) {
    if (_sharedPlayer) return false;
    final parameters = {...route.queryParameters}..remove('tab');
    final location = route.replace(queryParameters: parameters);
    final tab = WorkspaceTab(id: 'tab-$_nextId', location: location);
    if (tab.isRoot || atCapacity(playback: tab.isPlayback)) return false;
    _nextId++;
    _insertTab(tab);
    _unopenedTabs.add(tab.id);
    return true;
  }

  /// Playback advancement changes a cached page without recording a visit or
  /// selecting it. A closed page must never be recreated by a late callback.
  bool updateLocation(String id, Uri route, {Uri? expectedLocation}) {
    final index = _tabs.indexWhere((tab) => tab.id == id);
    if (index < 0) return false;
    final previous = _tabs[index];
    if (expectedLocation != null && previous.location != expectedLocation) {
      return false;
    }
    final target = WorkspaceTab(id: '', location: route);
    if (previous.pinned && !target.isRoot) {
      return false;
    }
    if (previous.isPlayback != target.isPlayback &&
        atCapacity(playback: target.isPlayback)) {
      return false;
    }
    final parameters = {...route.queryParameters}..remove('tab');
    final location = route.replace(queryParameters: parameters);
    _tabs[index] = WorkspaceTab(
      id: previous.id,
      location: location,
      pinned: previous.pinned,
      playbackTitle: previous.location.path == route.path
          ? previous.playbackTitle
          : null,
      mediaTitle: previous.location == location ? previous.mediaTitle : null,
    );
    return true;
  }

  /// The title belongs to the media path, independent of its query parameters.
  /// Late responses must not rename a reused or closed playback tab.
  bool updatePlaybackTitle(String id, String title, {required Uri location}) {
    final index = _tabs.indexWhere((tab) => tab.id == id);
    if (index < 0) return false;
    final previous = _tabs[index];
    final value = title.trim();
    if (!(previous.isVideo || previous.isPgc || previous.isLive) ||
        previous.location.path != location.path ||
        value.isEmpty ||
        previous.playbackTitle == value) {
      return false;
    }
    _tabs[index] = WorkspaceTab(
      id: previous.id,
      location: previous.location,
      pinned: previous.pinned,
      playbackTitle: value,
      mediaTitle: previous.mediaTitle,
    );
    return true;
  }

  /// Unlike a tab label, a window title depends on the complete selection,
  /// including cid and ep. Never apply a retained preview's metadata.
  bool updateMediaTitle(String id, String title, {required Uri location}) {
    final index = _tabs.indexWhere((tab) => tab.id == id);
    if (index < 0) return false;
    final previous = _tabs[index];
    final value = title.trim().isEmpty ? null : title.trim();
    if ((!previous.isPlayback && !previous.isFeatured) ||
        previous.location != location ||
        previous.mediaTitle == value) {
      return false;
    }
    _tabs[index] = WorkspaceTab(
      id: id,
      location: location,
      pinned: previous.pinned,
      playbackTitle: previous.playbackTitle,
      mediaTitle: value,
    );
    return true;
  }

  /// Primary destinations select home; explicit feed tabs and detail routes
  /// retain their independent page identities.
  bool acceptRoute(
    Uri route, {
    bool primaryMessages = false,
    bool insertAfterActive = false,
  }) {
    final requestedId = route.queryParameters['tab'];
    final parameters = {...route.queryParameters}..remove('tab');
    final location = route.replace(queryParameters: parameters);
    final target = WorkspaceTab(id: '', location: location);
    if (_singleMode &&
        target.isPlayback &&
        !active.isPlayback &&
        !_backHistory.any((tab) => tab.isPlayback)) {
      _playbackEntry = (
        id: activeId,
        location: active.location,
        history: List.of(_backHistory),
      );
    }
    if (primaryMessages) {
      _messagesReturnPoint = null;
    } else if (target.isMessages && !active.isMessages) {
      final root = _tabs.first;
      _messagesReturnPoint = (
        tabId: activeId,
        browseId: _browseId,
        // A profile opened from the inbox can itself start another chat.
        // Keep a non-inbox root so returning from that profile cannot loop.
        rootLocation: root.isMessages
            ? _messagesReturnPoint?.rootLocation ?? Uri(path: '/')
            : root.location,
        history: List.of(_backHistory),
      );
    }
    if ((target.isRoot && !target.isBrowse) ||
        (target.isBrowse && (requestedId == null || requestedId == 'home'))) {
      _tabs[0] = WorkspaceTab(id: 'home', location: location, pinned: true);
      // Primary destinations share one root identity. Moving between them is
      // a selection, not a visit to a new page in the transient Back stack.
      _activeId = _browseId = 'home';
      if (_singleMode) {
        _backHistory.clear();
        _playbackEntry = null;
      }
      _trimHistory();
      return true;
    }
    if (_sharedPlayer && target.isPlayback && _playbackId != null) {
      final slot = _tabs.firstWhere((tab) => tab.id == _playbackId);
      // Route commits and part/quality updates are not new media visits.
      if (slot.location.path != location.path) {
        _playbackHistory.add((
          location: slot.location,
          browseOrigin: active.isPlayback ? null : activeId,
          depth: _backHistory.length + (active.isPlayback ? 0 : 1),
        ));
        _playbackForward.clear();
      }
      updateLocation(slot.id, location);
      _activate(slot.id);
      return true;
    }
    final known = _tabs.indexWhere((tab) => tab.id == requestedId);
    if (known >= 0 && (!_tabs[known].pinned || target.isRoot)) {
      final previous = _tabs[known];
      if (!updateLocation(previous.id, location)) return false;
      _activate(previous.id);
      return true;
    }
    if (location.path == '/') {
      _tabs[0] = WorkspaceTab(id: 'home', location: location, pinned: true);
      _activate('home');
      return true;
    }
    final existing = _retainedTabs
        .where((tab) => tab.location == location)
        .firstOrNull;
    if (existing != null) {
      _activate(existing.id);
      return true;
    }
    if (atCapacity(playback: target.isPlayback)) return false;
    _makeRoom();
    final tab = WorkspaceTab(id: 'tab-${_nextId++}', location: location);
    _insertTab(tab, afterActive: insertAfterActive);
    _activate(tab.id);
    return true;
  }

  void select(String id) {
    if (_tabs.any((tab) => tab.id == id)) _activate(id);
  }

  void _restoreVisit(WorkspaceTab destination) {
    _mountVisit(destination);
    _activeId = destination.id;
  }

  void _mountVisit(WorkspaceTab destination) {
    if (!_tabs.any((tab) => tab.id == destination.id)) {
      _makeRoom();
      _insertTab(destination);
    }
  }

  void _makeRoom() {
    if (!_sharedPlayer || _tabs.length < maximumTabs) return;
    final evicted = _retainedTabs.firstWhere(
      (tab) =>
          !tab.pinned &&
          tab.id != _activeId &&
          tab.id != _playbackId &&
          tab.id != (_dualMode ? _browseId : _playbackEntry?.id),
    );
    _close(evicted.id, keepVisits: !evicted.isPlayback);
  }

  void cycle({bool backwards = false}) {
    final candidates = visibleTabs;
    final index = candidates.indexWhere((tab) => tab.id == activeId);
    final offset = backwards ? -1 : 1;
    _activate(candidates[(index + offset) % candidates.length].id);
  }

  WorkspaceTab? get destinationAfterClosingActive {
    if (active.pinned || _tabs.length < 2) return null;
    return _tabs[activeIndex > 0 ? activeIndex - 1 : 1];
  }

  bool close(String id) => _close(id, keepVisits: false);

  bool _close(String id, {required bool keepVisits}) {
    if (_dualMode && id == _browseId) return false;
    final index = _tabs.indexWhere((tab) => tab.id == id);
    if (index < 0 || _tabs[index].pinned) return false;
    final wasActive = _activeId == id;
    _tabs.removeAt(index);
    _retentionOrder?.remove(id);
    _unopenedTabs.remove(id);
    _playbackVisits.remove(id);
    _playbackTraversal?.remove(id);
    if (!keepVisits) _backHistory.removeWhere((visit) => visit.id == id);
    if (id == _playbackId) {
      _playbackId = null;
      _playbackEntry = null;
      clearPlaybackHistory();
    }
    if (id == _browseId) _browseId = 'home';
    if (wasActive) {
      _activeId = _dualMode ? _browseId : _tabs[index > 0 ? index - 1 : 0].id;
      _unopenedTabs.remove(_activeId);
      if (active.isPlayback) _rememberPlaybackVisit();
    }
    _trimHistory();
    return true;
  }
}
