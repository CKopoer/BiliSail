import 'dart:convert';

import 'package:bilisail/app/router.dart';
import 'package:bilisail/app/workspace_navigation.dart';
import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/presentation/home_tab_settings.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/material_tooltip_finder.dart';
import '../../support/memory_settings_repository.dart';

void main() {
  const narrow = (compact: true, bar: HomeTabBar.home);
  const wide = (compact: false, bar: HomeTabBar.home);
  const rail = (compact: false, bar: HomeTabBar.sidebar);
  const bottom = (compact: true, bar: HomeTabBar.bottom);

  test('old snapshots and malformed lists keep only valid tabs once', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = SqliteSettingsRepository(db);
    await db.writeSetting(
      'preferences.v1',
      jsonEncode({
        'schemaVersion': 101,
        'hiddenHomeTabs': ['live', 'home', 'recommended', 'dynamic', 'mine'],
      }),
    );
    final previous = await repo.load();
    expect(previous.hiddenHomeTabs, {HomeTab.live});
    expect(previous.homeTabOrder[narrow], HomeTabBar.home.defaults(true));
    await db.writeSetting(
      'preferences.v1',
      jsonEncode({
        'schemaVersion': 102,
        'homeTabOrder': {
          'compact.home': [
            'live',
            0,
            null,
            'unknown',
            'live',
            'mine',
            'cinema',
          ],
          'wide.home': ['live', 'home', 'videoDynamic'],
          'compact.bottom': false,
          'wide.sidebar': ['settings', 'live', 'popular'],
        },
      }),
    );
    final order = (await repo.load()).homeTabOrder;
    expect(order[narrow], [
      HomeTab.live,
      HomeTab.cinema,
      HomeTab.recommended,
      HomeTab.popular,
      HomeTab.bangumi,
      HomeTab.guochuang,
      HomeTab.categories,
    ]);
    expect(order[wide], HomeTabBar.home.defaults(false));
    expect(order[bottom], HomeTabBar.bottom.defaults(true));
    expect(order[rail].take(2), [HomeTab.settings, HomeTab.live]);
    expect(order[rail], isNot(contains(HomeTab.popular)));
    expect(order[narrow].clear, throwsUnsupportedError);
    expect(order[bottom].clear, throwsUnsupportedError);
  });

  test(
    'each layout and bar persists separately, including hidden positions',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = SqliteSettingsRepository(db);
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final changes = {
        for (final compact in [true, false])
          for (final bar in HomeTabBar.values)
            (compact: compact, bar: bar): bar
                .defaults(compact)
                .reversed
                .toList(),
      };
      await controller.setHomeTabs((
        visibility: {HomeTab.live: false, HomeTab.mine: false},
        orders: changes,
      ));
      final saved = await SqliteSettingsRepository(db).load();
      expect(saved.hiddenHomeTabs, {HomeTab.live});
      for (final entry in changes.entries) {
        expect(saved.homeTabOrder[entry.key], entry.value);
      }
      for (final compact in [true, false]) {
        final nav = HomeNavigation(
          compact: compact,
          hidden: saved.hiddenHomeTabs,
          order: saved.homeTabOrder,
        );
        expect(nav.sidebar.first, WorkspaceSection.settings);
        expect(nav.bottom.last, WorkspaceSection.home);
        expect(nav.sidebar, isNot(contains(WorkspaceSection.live)));
        expect(nav.bottom, isNot(contains(WorkspaceSection.live)));
        expect(
          nav.channels(WorkspaceSection.home),
          isNot(contains(HomeChannel.live)),
        );
        expect(nav.channels(WorkspaceSection.dynamic), [
          HomeChannel.videoDynamic,
          HomeChannel.dynamic,
        ]);
        expect(nav.channelFor(Uri.parse('/')), HomeChannel.recommended);
        expect(nav.channelFor(Uri.parse('/me')), HomeChannel.watchLater);
      }
      await controller.setHomeTabs((
        visibility: {HomeTab.live: true},
        orders: {},
      ));
      final restored = (await repo.load()).homeTabOrder;
      expect(restored[narrow], changes[narrow]);
      expect(restored[rail], changes[rail]);
      await controller.resetToDefaults();
      expect((await repo.load()).homeTabOrder.toJson(), isEmpty);
      expect(db.schemaVersion, 4);
    },
  );

  testWidgets('each tab has one shared switch across the bars it belongs to', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 960);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final changes = <HomeTabChanges>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeTabSettings(
            order: const HomeTabOrder(),
            hidden: const {},
            onChanged: changes.add,
          ),
        ),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.byKey(const ValueKey('home-tab-editor')));
    final hidden = <HomeTab>{};
    for (final compact in [true, false]) {
      await tap(find.text(compact ? '窄屏' : '宽屏'));
      for (final bar in HomeTabBar.values) {
        await tap(find.text(bar.label));
        for (final tab in bar.defaults(compact)) {
          final toggle = find.byKey(ValueKey('home-tab-${tab.name}'));
          final control = tester.widget<Switch>(toggle);
          expect(control.value, !hidden.contains(tab));
          if (HomeTab.optional.contains(tab)) {
            expect(control.onChanged, isNotNull);
            if (hidden.add(tab)) await tap(toggle);
          } else {
            expect(control.onChanged, isNull);
          }
        }
      }
    }
    expect(hidden, HomeTab.optional.toSet());
    await tap(find.text('确定'));
    expect(changes.single.visibility, {for (final tab in hidden) tab: false});
    expect(changes.single.orders, isEmpty);
  });

  testWidgets('a narrow large-text editor can reach and move the last tab', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final changes = <HomeTabChanges>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: 1.8,
          maxScaleFactor: 1.8,
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: HomeTabSettings(
              order: const HomeTabOrder(),
              hidden: const {HomeTab.categories},
              onChanged: changes.add,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('home-tab-editor')));
    await tester.pumpAndSettle();
    final move = findMaterialTooltip('上移分区');
    await tester.scrollUntilVisible(
      move,
      120,
      scrollable: find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('home-tab-categories'));
    expect(tester.widget<Switch>(toggle).value, isFalse);
    expect(tester.getCenter(toggle).dx, greaterThan(tester.getCenter(move).dx));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(move);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(changes.single.orders[narrow]?.last, HomeTab.cinema);
    expect(changes.single.visibility, {HomeTab.categories: true});
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'drag, change layout, cancel, reset and roll back a failed save',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final repo = _CountingRepository()
        ..value = AppSettings(hiddenHomeTabs: {HomeTab.popular});
      final router = createBiliRouter(
        initialLocation: '/settings?section=layout',
        playerBuilder: (_, _, _) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repo)],
          child: MaterialApp.router(
            builder: AppNoticeHost.builder,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      final open = find.byKey(const ValueKey('home-tab-editor'));
      Finder inDialog(String text) =>
          find.descendant(of: find.byType(Dialog), matching: find.text(text));
      Finder handle(String name) => find.byKey(ValueKey('home-tab-drag-$name'));
      Finder toggle(String name) => find.byKey(ValueKey('home-tab-$name'));
      Switch control(String name) => tester.widget<Switch>(toggle(name));
      Future<void> drag(String from, String to) async {
        final start = tester.getCenter(handle(from));
        final delta = tester.getCenter(handle(to)) - start;
        await tester.timedDragFrom(
          start,
          delta + Offset(0, delta.dy.sign * 10),
          const Duration(milliseconds: 480),
        );
        await tester.pumpAndSettle();
      }

      await tap(open);
      expect(control('popular').value, isFalse);
      expect(control('recommended').value, isTrue);
      expect(control('recommended').onChanged, isNull);
      await tap(toggle('live'));
      expect(control('live').value, isFalse);
      await drag('live', 'recommended');
      expect(control('live').value, isFalse);
      expect(
        tester.getTopLeft(handle('live')).dy,
        lessThan(tester.getTopLeft(handle('recommended')).dy),
      );
      await tap(inDialog('宽屏'));
      expect(handle('live'), findsNothing);
      expect(control('popular').value, isFalse);
      await tap(inDialog('侧边栏'));
      expect(control('live').value, isFalse);
      for (final fixed in ['home', 'dynamic', 'mine']) {
        expect(control(fixed).value, isTrue);
        expect(control(fixed).onChanged, isNull);
      }
      await tap(inDialog('底栏'));
      expect(control('live').value, isFalse);
      await tap(inDialog('侧边栏'));
      await drag('home', 'dynamic');
      expect(repo.writes, 0);
      expect(repo.value.hiddenHomeTabs, {HomeTab.popular});
      expect(repo.value.homeTabOrder.toJson(), isEmpty);
      await tap(inDialog('确定'));
      expect(repo.writes, 1);
      expect(repo.value.hiddenHomeTabs, {HomeTab.popular, HomeTab.live});
      expect(repo.value.homeTabOrder[narrow].first, HomeTab.live);
      expect(repo.value.homeTabOrder[wide].first, HomeTab.recommended);
      expect(repo.value.homeTabOrder[rail].take(3), [
        HomeTab.featured,
        HomeTab.dynamic,
        HomeTab.home,
      ]);
      await tap(open);
      await tap(toggle('live'));
      await tap(inDialog('重置顺序'));
      await tap(inDialog('取消'));
      expect(repo.writes, 1);
      expect(repo.value.hiddenHomeTabs, contains(HomeTab.live));
      expect(repo.value.homeTabOrder[narrow].first, HomeTab.live);
      await tap(open);
      await tap(inDialog('重置顺序'));
      expect(control('live').value, isFalse);
      await tap(inDialog('确定'));
      expect(repo.value.homeTabOrder[narrow].first, HomeTab.recommended);
      expect(repo.value.homeTabOrder[rail].first, HomeTab.featured);
      expect(repo.value.hiddenHomeTabs, contains(HomeTab.live));
      await tap(open);
      await tap(toggle('live'));
      await tap(toggle('live'));
      await tap(inDialog('确定'));
      expect(repo.writes, 2);
      repo.failWrites = true;
      await tap(open);
      await tap(toggle('live'));
      await tap(findMaterialTooltip('下移推荐'));
      await tap(inDialog('确定'));
      expect(repo.writes, 3);
      expect(find.text('设置保存失败，请重试'), findsOneWidget);
      await tap(open);
      expect(control('live').value, isFalse);
      expect(
        tester.getTopLeft(handle('recommended')).dy,
        lessThan(tester.getTopLeft(handle('popular')).dy),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _CountingRepository extends MemorySettingsRepository {
  int writes = 0;

  @override
  Future<void> save(AppSettings settings) {
    writes++;
    return super.save(settings);
  }
}
