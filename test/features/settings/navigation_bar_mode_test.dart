import 'dart:convert';

import 'package:bilisail/app/router.dart';
import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/memory_settings_repository.dart';

void main() {
  test(
    'navigation bar defaults and copies preserve independent preferences',
    () {
      expect(AppSettings().navigationBarMode, NavigationBarMode.automatic);
      expect(
        const AppSettings.defaults().navigationBarMode,
        NavigationBarMode.automatic,
      );
      for (final mode in NavigationBarMode.values) {
        final settings = AppSettings(
          navigationBarMode: mode,
          sidebarStyle: SidebarStyle.expanded,
          sidebarCollapsed: true,
        ).copyWith(theme: AppThemePreference.dark).normalized();
        expect(settings.navigationBarMode, mode);
        expect(settings.sidebarStyle, SidebarStyle.expanded);
        expect(settings.sidebarCollapsed, isTrue);
      }
    },
  );

  test(
    'legacy and invalid navigation bar preferences fall back to automatic',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = SqliteSettingsRepository(database);
      expect(
        (await repository.load()).navigationBarMode,
        NavigationBarMode.automatic,
      );
      for (final value in [null, 'unknown', 1, true, <String>[]]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 27,
            'navigationBarMode': value,
            'sidebarStyle': 'compact',
            'sidebarCollapsed': true,
            'theme': 'dark',
          }),
        );
        final settings = await repository.load();
        expect(settings.navigationBarMode, NavigationBarMode.automatic);
        expect(settings.sidebarStyle, SidebarStyle.compact);
        expect(settings.sidebarCollapsed, isTrue);
        expect(settings.theme, AppThemePreference.dark);
      }
    },
  );

  test(
    'every navigation bar mode persists and reset restores automatic',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = SqliteSettingsRepository(database);
      for (final mode in NavigationBarMode.values) {
        await repository.save(AppSettings(navigationBarMode: mode));
        expect((await repository.load()).navigationBarMode, mode);
      }
      final snapshot = jsonDecode(
        (await database.readSetting('preferences.v1'))!,
      ) as Map<String, Object?>;
      expect(snapshot['schemaVersion'], greaterThanOrEqualTo(28));
      expect(database.schemaVersion, 4);
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      await container
          .read(settingsControllerProvider.notifier)
          .resetToDefaults();
      expect(
        (await repository.load()).navigationBarMode,
        NavigationBarMode.automatic,
      );
    },
  );

  test('playback tab sidebar defaults off and persists across modes', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = SqliteSettingsRepository(database);
    expect(AppSettings().showSidebarInPlaybackTabs, isFalse);
    expect((await repository.load()).showSidebarInPlaybackTabs, isFalse);
    for (final value in [null, 'true', 1]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 88,
          'showSidebarInPlaybackTabs': ?value,
          'sidebarCollapsed': true,
        }),
      );
      expect((await repository.load()).showSidebarInPlaybackTabs, isFalse);
    }

    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    await controller.setNavigationMode(WorkspaceNavigationMode.multipleTabs);
    await controller.setShowSidebarInPlaybackTabs(true);
    for (final mode in WorkspaceNavigationMode.values) {
      await controller.setNavigationMode(mode);
      final saved = await repository.load();
      expect(saved.showSidebarInPlaybackTabs, isTrue);
      expect(saved.sidebarCollapsed, isTrue);
      expect(saved.autoCollapsePlaybackSidebar, isFalse);
    }
    await controller.setShowSidebarInPlaybackTabs(false);
    expect((await repository.load()).showSidebarInPlaybackTabs, isFalse);
    await controller.setShowSidebarInPlaybackTabs(true);
    await controller.resetToDefaults();
    expect((await repository.load()).showSidebarInPlaybackTabs, isFalse);
  });

  test('home tabs migrate featured, ignore invalid entries and reset independently', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = SqliteSettingsRepository(database);
    expect((await repository.load()).hiddenHomeTabs, isEmpty);
    for (final setting in [
      <String, Object?>{},
      {'showFeaturedNavigation': 'false'},
      {'hiddenHomeTabs': 'popular'},
      {
        'hiddenHomeTabs': [
          false,
          0,
          'unknown',
          'recommended',
          'dynamic',
          'mine',
          'home',
        ],
      },
      {'hiddenHomeTabs': [], 'showFeaturedNavigation': false},
    ]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({'schemaVersion': 64, ...setting}),
      );
      expect((await repository.load()).hiddenHomeTabs, isEmpty);
    }
    await database.writeSetting(
      'preferences.v1',
      jsonEncode({'schemaVersion': 100, 'showFeaturedNavigation': false}),
    );
    expect((await repository.load()).hiddenHomeTabs, {HomeTab.featured});

    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    await controller.setHomeTabs((
      visibility: {HomeTab.live: false},
      orders: {},
    ));
    await controller.setNavigationBarMode(NavigationBarMode.sidebar);
    final saved = await SqliteSettingsRepository(database).load();
    expect(saved.hiddenHomeTabs, {HomeTab.featured, HomeTab.live});
    expect(saved.navigationBarMode, NavigationBarMode.sidebar);
    await controller.setHomeTabs((
      visibility: {HomeTab.featured: true},
      orders: {},
    ));
    expect((await repository.load()).hiddenHomeTabs, {HomeTab.live});

    final hidden = HomeTab.values.toSet();
    final allHidden = saved.copyWith(hiddenHomeTabs: hidden);
    hidden.clear();
    expect(allHidden.hiddenHomeTabs.clear, throwsUnsupportedError);
    await repository.save(allHidden);
    expect((await repository.load()).hiddenHomeTabs, HomeTab.optional.toSet());

    await controller.resetToDefaults();
    expect((await repository.load()).hiddenHomeTabs, isEmpty);
    expect(database.schemaVersion, 4);
  });

  testWidgets('featured switch updates bottom and sidebar navigation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final repository = MemorySettingsRepository()
      ..value = const AppSettings.defaults(
        sidebarStyle: SidebarStyle.automatic,
      );
    final router = createBiliRouter(
      initialLocation: '/settings?section=layout',
      playerBuilder: (_, _, _) => const SizedBox(),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp.router(
          builder: AppNoticeHost.builder,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('home-tab-editor'));
    final toggle = find.byKey(const ValueKey('home-tab-featured'));
    final bottom = find.byKey(const ValueKey('workspace-bottom-featured'));
    final sidebar = find.byKey(const ValueKey('workspace-nav-featured'));

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> toggleFeatured(String bar, {required bool from}) async {
      await tap(open);
      await tap(
        find.descendant(of: find.byType(Dialog), matching: find.text(bar)),
      );
      expect(tester.widget<Switch>(toggle).value, from);
      await tap(toggle);
      expect(tester.widget<Switch>(toggle).value, !from);
      await tap(find.text('确定'));
    }

    expect(bottom, findsOneWidget);
    await toggleFeatured('底栏', from: true);
    expect(bottom, findsNothing);
    expect(
      find.byKey(const ValueKey('workspace-bottom-dynamic')),
      findsOneWidget,
    );
    expect(repository.value.hiddenHomeTabs, {HomeTab.featured});

    for (final width in [1280.0, 1680.0]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
      expect(sidebar, findsNothing);
      expect(
        find.byKey(const ValueKey('workspace-nav-dynamic')),
        findsOneWidget,
      );
    }
    await toggleFeatured('侧边栏', from: false);
    expect(sidebar, findsOneWidget);
    expect(repository.value.hiddenHomeTabs, isEmpty);

    repository.failWrites = true;
    await toggleFeatured('侧边栏', from: true);
    expect(sidebar, findsOneWidget);
    expect(repository.value.hiddenHomeTabs, isEmpty);
    expect(find.text('设置保存失败，请重试'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
