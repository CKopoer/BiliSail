import 'dart:convert';

import 'package:bilisail/app/platform_defaults.dart';
import 'package:bilisail/core/platform/window_service.dart';
import 'package:bilisail/core/presentation/window_orientation_host.dart';
import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/memory_settings_repository.dart';
import '../../support/settings_snapshot.dart';

void main() {
  test(
    'fullscreen direction is independent and survives upgrade and reload',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = SqliteSettingsRepository(database);
      for (final invalid in [null, 1, true, 'invalid', <String>[]]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 99,
            'orientation': 'landscape',
            'fullScreenDirection': ?invalid,
          }),
        );
        final restored = await repository.load();
        expect(restored.orientation, AppOrientationPreference.landscape);
        expect(restored.fullScreenDirection, FullScreenDirection.automatic);
      }
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      for (final direction in FullScreenDirection.values) {
        await controller.setFullScreenDirection(direction);
        await controller.setTheme(AppThemePreference.dark);
        final saved = await repository.load();
        expect(saved.fullScreenDirection, direction);
        expect(saved.orientation, AppOrientationPreference.landscape);
      }
      await controller.resetToDefaults();
      expect(
        (await repository.load()).fullScreenDirection,
        FullScreenDirection.automatic,
      );
    },
  );

  testWidgets(
    'mobile fullscreen direction saves and rolls back on failure',
    (tester) async {
      final repository = MemorySettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(
            builder: AppNoticeHost.builder,
            home: Scaffold(
              body: SettingsScreen(category: SettingsCategory.playback),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.text('全屏方向');
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '横屏'));
      await tester.pumpAndSettle();
      expect(
        repository.value.fullScreenDirection,
        FullScreenDirection.landscape,
      );
      repository.failWrites = true;
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '按视频方向'));
      await tester.pumpAndSettle();
      expect(find.text('设置保存失败，请重试'), findsOneWidget);
      expect(find.text('横屏'), findsOneWidget);
      expect(
        repository.value.fullScreenDirection,
        FullScreenDirection.landscape,
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  test(
    'Android TV defaults to landscape but keeps valid saved directions',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final tv = SqliteSettingsRepository(
        database,
        defaultOrientation: orientationForPlatform(
          TargetPlatform.android,
          television: true,
        ),
      );
      expect((await tv.load()).orientation, AppOrientationPreference.landscape);
      for (final platform in TargetPlatform.values) {
        expect(
          orientationForPlatform(platform, television: false),
          AppOrientationPreference.automatic,
        );
        if (platform != TargetPlatform.android) {
          expect(
            orientationForPlatform(platform, television: true),
            AppOrientationPreference.automatic,
          );
        }
      }
      for (final value in [
        null,
        'broken',
        'automatic',
        'portrait',
        'landscape',
      ]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({'schemaVersion': 75, 'orientation': ?value}),
        );
        expect((await tv.load()).orientation, switch (value) {
          'automatic' => AppOrientationPreference.automatic,
          'portrait' => AppOrientationPreference.portrait,
          _ => AppOrientationPreference.landscape,
        });
      }
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(tv),
          settingsDefaultsProvider.overrideWithValue(tv.defaults),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final settings = container.read(settingsControllerProvider.notifier);
      await settings.setOrientation(AppOrientationPreference.portrait);
      await settings.setAndroidInterfaceMode(AndroidInterfaceMode.standard);
      expect((await tv.load()).orientation, AppOrientationPreference.portrait);
      await settings.resetToDefaults();
      expect((await tv.load()).orientation, AppOrientationPreference.landscape);
    },
  );

  testWidgets(
    'automatic on a 540 dp TV follows Android and respects fixed choices',
    (tester) async {
      final applied = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          applied.add(call.arguments);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final window = _MobileWindow();
      const display = Size(960, 540);
      await window.updateDisplaySize(
        display,
        compactPortrait: false,
        orientation: AppOrientationPreference.landscape,
      );
      expect(applied.last, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
      await window.updateDisplaySize(display, compactPortrait: false);
      expect(applied.last, isEmpty);
      expect(window.keepsBrowsePortrait, isFalse);
      await window.updateDisplaySize(
        display,
        compactPortrait: false,
        orientation: AppOrientationPreference.portrait,
      );
      expect(applied.last, ['DeviceOrientation.portraitUp']);
      await window.updateDisplaySize(display);
      expect(window.keepsBrowsePortrait, isTrue);
    },
  );

  test(
    'orientation defaults, old snapshots and invalid values stay automatic',
    () async {
      expect(AppSettings().orientation, AppOrientationPreference.automatic);
      expect(
        const AppSettings.defaults().orientation,
        AppOrientationPreference.automatic,
      );
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = SqliteSettingsRepository(database);
      expect(
        (await repository.load()).orientation,
        AppOrientationPreference.automatic,
      );
      for (final snapshot in [
        {'schemaVersion': 52},
        for (final invalid in [null, true, 1, 'unknown', <String>[]])
          {'schemaVersion': 53, 'orientation': invalid},
      ]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            ...snapshot,
            'theme': 'dark',
            'navigationMode': 'singlePage',
          }),
        );
        final loaded = await repository.load();
        expect(loaded.orientation, AppOrientationPreference.automatic);
        expect(loaded.theme, AppThemePreference.dark);
        expect(loaded.navigationMode, WorkspaceNavigationMode.singlePage);
      }
      expect(database.schemaVersion, 4);
    },
  );

  test(
    'every orientation survives saving, unrelated edits, reload and reset',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = SqliteSettingsRepository(database);
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      for (final orientation in AppOrientationPreference.values) {
        await container
            .read(settingsControllerProvider.notifier)
            .setOrientation(orientation);
        await container
            .read(settingsControllerProvider.notifier)
            .setTheme(AppThemePreference.dark);
        final restored = await SqliteSettingsRepository(database).load();
        expect(restored.orientation, orientation);
        expect(
          restored.copyWith(cacheImages: false).normalized().orientation,
          orientation,
        );
        container.invalidate(settingsControllerProvider);
        expect(
          (await container.read(settingsControllerProvider.future)).orientation,
          orientation,
        );
      }
      final snapshot = jsonDecode(
        (await database.readSetting('preferences.v1'))!,
      ) as Map<String, Object?>;
      expect(snapshot['schemaVersion'], expectedSettingsSnapshotVersion);
      expect(snapshot['orientation'], 'landscape');
      await container
          .read(settingsControllerProvider.notifier)
          .resetToDefaults();
      expect(
        (await repository.load()).orientation,
        AppOrientationPreference.automatic,
      );
    },
  );

  testWidgets(
    'mobile choices apply, reload, roll back failed saves and reset',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = const Size(390, 844);
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.display.resetSize);
      addTearDown(tester.view.resetPhysicalSize);
      final applied = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            applied.add(call.arguments);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final repository = MemorySettingsRepository();
      final window = _MobileWindow();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: Consumer(
            builder: (context, ref, child) {
              final settings =
                  ref.watch(settingsControllerProvider).value ??
                  const AppSettings.defaults();
              return MaterialApp(
                builder: (context, child) => WindowOrientationHost(
                  window: window,
                  orientation: settings.orientation,
                  child: AppNoticeHost(child: child!),
                ),
                home: const Scaffold(
                  body: SettingsScreen(category: SettingsCategory.appearance),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('应用方向'), findsOneWidget);
      final landscape = find.widgetWithText(ChoiceChip, '横屏');
      final portrait = find.widgetWithText(ChoiceChip, '竖屏');
      final page = tester.state(find.byType(SettingsScreen));
      final container = ProviderScope.containerOf(tester.element(landscape));
      await tester.ensureVisible(landscape);
      await tester.pumpAndSettle();
      await tester.tap(landscape);
      await tester.pumpAndSettle();
      expect(repository.value.orientation, AppOrientationPreference.landscape);
      expect(applied.last, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
      container.invalidate(settingsControllerProvider);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(landscape).selected, isTrue);
      expect(tester.state(find.byType(SettingsScreen)), same(page));
      repository.failWrites = true;
      await tester.ensureVisible(portrait);
      await tester.pumpAndSettle();
      await tester.tap(portrait);
      await tester.pumpAndSettle();
      expect(find.text('设置保存失败，请重试'), findsOneWidget);
      expect(tester.widget<ChoiceChip>(landscape).selected, isTrue);
      expect(repository.value.orientation, AppOrientationPreference.landscape);
      expect(applied.last, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
      repository.failWrites = false;
      await tester.tap(portrait);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(portrait).selected, isTrue);
      expect(applied.last, ['DeviceOrientation.portraitUp']);
      await container
          .read(settingsControllerProvider.notifier)
          .resetToDefaults();
      await tester.pumpAndSettle();
      expect(repository.value.orientation, AppOrientationPreference.automatic);
      expect(tester.widget<ChoiceChip>(portrait).selected, isFalse);
      expect(window.allowsAutomaticRotation, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(applied.last, isEmpty);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'desktop direction choices default to automatic and persist',
    (tester) async {
      final repository = MemorySettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(
            home: Scaffold(
              body: SettingsScreen(category: SettingsCategory.appearance),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('应用方向'), findsOneWidget);
      final automatic = find.widgetWithText(ChoiceChip, '自动').first;
      expect(tester.widget<ChoiceChip>(automatic).selected, isTrue);
      for (final (label, orientation) in [
        ('竖屏', AppOrientationPreference.portrait),
        ('横屏', AppOrientationPreference.landscape),
        ('自动', AppOrientationPreference.automatic),
      ]) {
        final choice = find.widgetWithText(ChoiceChip, label).first;
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(repository.value.orientation, orientation);
        expect(tester.widget<ChoiceChip>(choice).selected, isTrue);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );
}

class _MobileWindow extends WindowService {
  @override
  bool get hasDesktopWindow => false;
}
