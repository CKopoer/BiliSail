enum HomeTab {
  home('首页'),
  recommended('推荐'),
  dynamic('动态'),
  mine('我的'),
  popular('热门'),
  live('直播'),
  bangumi('番剧'),
  guochuang('国创'),
  cinema('放映厅'),
  categories('分区'),
  featured('精选'),
  videoDynamic('视频动态'),
  messages('消息'),
  downloads('下载'),
  settings('设置');

  const HomeTab(this.label);
  final String label;

  static const channels = [
    popular,
    live,
    bangumi,
    guochuang,
    cinema,
    categories,
  ];
  static const optional = [
    ...channels,
    featured,
    videoDynamic,
    messages,
    downloads,
    settings,
  ];
}

enum HomeTabBar {
  home('首页顶部'),
  dynamic('动态顶部'),
  bottom('底栏'),
  sidebar('侧边栏');

  const HomeTabBar(this.label);
  final String label;

  static const _narrowPrimary = [
    HomeTab.home,
    HomeTab.featured,
    HomeTab.dynamic,
    HomeTab.mine,
  ];
  static const _widePrimary = [
    HomeTab.home,
    HomeTab.featured,
    HomeTab.dynamic,
    HomeTab.live,
    HomeTab.mine,
  ];
  static const _tools = [HomeTab.messages, HomeTab.downloads, HomeTab.settings];

  List<HomeTab> defaults(bool compact) => switch (this) {
    home when compact => const [HomeTab.recommended, ...HomeTab.channels],
    home => const [
      HomeTab.recommended,
      HomeTab.popular,
      HomeTab.bangumi,
      HomeTab.guochuang,
      HomeTab.cinema,
      HomeTab.categories,
    ],
    dynamic => const [HomeTab.dynamic, HomeTab.videoDynamic],
    bottom when compact => _narrowPrimary,
    bottom => const [..._widePrimary, HomeTab.settings],
    sidebar when compact => const [..._narrowPrimary, ..._tools],
    sidebar => const [..._widePrimary, ..._tools],
  };
}

typedef HomeTabGroup = ({bool compact, HomeTabBar bar});
typedef HomeTabOrders = Map<HomeTabGroup, List<HomeTab>>;
typedef HomeTabChanges = ({
  Map<HomeTab, bool> visibility,
  HomeTabOrders orders,
});

extension HomeTabGroupLabel on HomeTabGroup {
  String get label => '${compact ? '窄屏' : '宽屏'}${bar.label}';
  String get _key => '${compact ? 'compact' : 'wide'}.${bar.name}';
}

/// Store complete orders, including hidden tabs, independently for each bar.
final class HomeTabOrder {
  const HomeTabOrder() : _orders = const {};
  const HomeTabOrder._(this._orders);
  final HomeTabOrders _orders;

  List<HomeTab> operator [](HomeTabGroup group) =>
      _orders[group] ?? group.bar.defaults(group.compact);

  Iterable<HomeTab> visible(
    HomeTabBar bar, {
    required bool compact,
    required Set<HomeTab> hidden,
  }) => this[(compact: compact, bar: bar)].where(
    (tab) => !hidden.contains(tab) || !HomeTab.optional.contains(tab),
  );

  HomeTabOrder withOrder(HomeTabGroup group, Iterable<HomeTab> tabs) {
    final defaults = group.bar.defaults(group.compact);
    return HomeTabOrder._({
      ..._orders,
      group: List.unmodifiable({...tabs.where(defaults.contains), ...defaults}),
    });
  }

  HomeTabOrder updated(HomeTabOrders changes) => changes.entries.fold(
    this,
    (order, entry) => order.withOrder(entry.key, entry.value),
  );

  factory HomeTabOrder.fromJson(Object? json) {
    var order = const HomeTabOrder();
    if (json is! Map<String, Object?>) return order;
    final tabs = HomeTab.values.asNameMap();
    for (final compact in [true, false]) {
      for (final bar in HomeTabBar.values) {
        final group = (compact: compact, bar: bar);
        if (json[group._key] case final List<Object?> names) {
          order = order.withOrder(group, [
            for (final name in names) ?tabs[name],
          ]);
        }
      }
    }
    return order;
  }

  Map<String, List<String>> toJson() => {
    for (final entry in _orders.entries)
      entry.key._key: [for (final tab in entry.value) tab.name],
  };
}
