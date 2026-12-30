import '../features/feed/domain/home_channel.dart';
import '../features/settings/domain/app_settings.dart';
import 'workspace_tabs.dart';

/// Native window and task names are independent of the short tab labels.
String workspaceWindowTitle(WorkspaceTab tab) {
  final label = switch (tab) {
    _ when tab.isPlayback || tab.isFeatured =>
      tab.mediaTitle ?? (tab.isVideo || tab.isPgc ? tab.playbackTitle : null),
    _ when tab.isBrowse =>
      _channels[tab.location.queryParameters['channel']]?.label ?? tab.title,
    _ => workspacePageHeading(tab),
  };
  final name = label?.replaceAll(_lineBreaks, ' ').trim();
  return name == null || name.isEmpty ? 'BiliSail' : '$name - BiliSail';
}

final _lineBreaks = RegExp(r'[\x00-\x1f\x7f\u2028\u2029]+');
final _channels = HomeChannel.values.asNameMap();

String workspacePageHeading(WorkspaceTab tab) => switch (tab) {
  _ when tab.isProfile => '个人空间',
  _ when tab.isTopic => '话题',
  _ when tab.isArticle => '专栏',
  _ when tab.isArticleCollection => '文集',
  _ => tab.title,
};

String workspaceMediaTitle(String title, [String? part]) {
  final name = title.trim();
  final suffix = part?.trim() ?? '';
  if (name.isEmpty) return suffix;
  return suffix.isEmpty || suffix == name ? name : '$name · $suffix';
}

/// Product navigation groups are independent of the retained feed pages.
enum WorkspaceSection {
  home('首页'),
  featured('精选'),
  dynamic('动态'),
  live('直播'),
  mine('我的'),
  messages('消息'),
  downloads('下载'),
  settings('设置');

  const WorkspaceSection(this.label);
  final String label;
}

WorkspaceSection sectionForLocation(Uri location, {required bool compact}) {
  if (location.path == '/featured') return WorkspaceSection.featured;
  if (location.path == '/settings') return WorkspaceSection.settings;
  if (location.path == '/messages') return WorkspaceSection.messages;
  if (location.path == '/downloads') return WorkspaceSection.downloads;
  if (const ['/me', '/history'].contains(location.path)) {
    return WorkspaceSection.mine;
  }
  return switch (location.queryParameters['channel']) {
    'dynamic' || 'videoDynamic' => WorkspaceSection.dynamic,
    'live' when !compact => WorkspaceSection.live,
    'watchLater' || 'favorites' => WorkspaceSection.mine,
    _ => WorkspaceSection.home,
  };
}

/// One layout decision for the header, primary destinations and swipe pages.
final class HomeNavigation {
  const HomeNavigation({required this.compact, this.hidden = const {}});

  final bool compact;
  final Set<HomeTab> hidden;

  // Direct links such as "我的关注" can still open a standalone live page.
  bool get liveInHome => compact && !hidden.contains(HomeTab.live);

  WorkspaceSection sectionFor(Uri location) =>
      sectionForLocation(location, compact: liveInHome);

  List<WorkspaceSection> get primary => [
    WorkspaceSection.home,
    if (!hidden.contains(HomeTab.featured)) WorkspaceSection.featured,
    WorkspaceSection.dynamic,
    if (!compact && !hidden.contains(HomeTab.live)) WorkspaceSection.live,
    WorkspaceSection.mine,
  ];

  List<WorkspaceSection> get utilities => [
    if (!hidden.contains(HomeTab.messages)) WorkspaceSection.messages,
    if (!hidden.contains(HomeTab.downloads)) WorkspaceSection.downloads,
    if (!hidden.contains(HomeTab.settings)) WorkspaceSection.settings,
  ];

  List<WorkspaceSection> get bottom => [
    ...primary,
    if (!compact && !hidden.contains(HomeTab.settings))
      WorkspaceSection.settings,
  ];

  List<HomeChannel> channels(WorkspaceSection section) => switch (section) {
    WorkspaceSection.home => [
      HomeChannel.recommended,
      if (!hidden.contains(HomeTab.popular)) HomeChannel.popular,
      if (liveInHome) HomeChannel.live,
      if (!hidden.contains(HomeTab.bangumi)) HomeChannel.bangumi,
      if (!hidden.contains(HomeTab.guochuang)) HomeChannel.guochuang,
      if (!hidden.contains(HomeTab.cinema)) HomeChannel.cinema,
      if (!hidden.contains(HomeTab.categories)) HomeChannel.categories,
    ],
    WorkspaceSection.dynamic => [
      HomeChannel.dynamic,
      if (!hidden.contains(HomeTab.videoDynamic)) HomeChannel.videoDynamic,
    ],
    WorkspaceSection.live => [HomeChannel.live],
    WorkspaceSection.mine => [HomeChannel.watchLater, HomeChannel.favorites],
    WorkspaceSection.featured ||
    WorkspaceSection.messages ||
    WorkspaceSection.downloads ||
    WorkspaceSection.settings => [],
  };

  List<List<HomeChannel>> groups(HomeChannel selected) => [
    channels(WorkspaceSection.home),
    channels(WorkspaceSection.dynamic),
    if (!liveInHome &&
        (selected == HomeChannel.live || !hidden.contains(HomeTab.live)))
      channels(WorkspaceSection.live),
    channels(WorkspaceSection.mine),
  ];

  HomeChannel channelFor(Uri location) {
    final requested = _channels[location.queryParameters['channel']];
    final channel = requested == HomeChannel.ranking
        ? HomeChannel.popular
        : requested;
    final visible = channels(sectionFor(location));
    return channel != null && visible.contains(channel)
        ? channel
        : visible.firstOrNull ?? HomeChannel.recommended;
  }

  /// Returning from settings must not reopen the channel just hidden.
  Uri settingsReturnLocation(Uri origin) {
    final name = origin.queryParameters['channel'];
    if (origin.path != '/' || name == null) return origin;
    final channel = channelFor(origin);
    if (channel.name == name &&
        !(channel == HomeChannel.live && hidden.contains(HomeTab.live))) {
      return origin;
    }
    return Uri(
      path: '/',
      queryParameters: {
        'tab': ?origin.queryParameters['tab'],
        'channel': channel == HomeChannel.dynamic ? 'dynamic' : 'recommended',
      },
    );
  }
}

/// Primary destinations switch immediately; their inner channels still page.
bool shouldAnimateChannelSelection(
  HomeChannel from,
  HomeChannel to, {
  required bool compact,
}) {
  WorkspaceSection section(HomeChannel channel) => sectionForLocation(
    Uri(path: '/', queryParameters: {'channel': channel.name}),
    compact: compact,
  );
  return section(from) == section(to);
}

String settingsFromLocation(Uri source) => Uri(
  path: '/settings',
  queryParameters: {'returnTo': source.toString()},
).toString();
