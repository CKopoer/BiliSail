import 'dart:async';
import 'dart:convert';

import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/memory_settings_repository.dart';

void main() {
  test('Windows media controls default on, survive reload and reset', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = SqliteSettingsRepository(database);
    expect(AppSettings().windowsMediaControls, isTrue);
    expect((await repository.load()).windowsMediaControls, isTrue);
    for (final value in [null, 'false', 0, [], {}]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 93,
          'windowsMediaControls': ?value,
          'backgroundPlayback': false,
        }),
      );
      expect((await repository.load()).windowsMediaControls, isTrue);
    }
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    for (final enabled in [false, true, false]) {
      await controller.setWindowsMediaControls(enabled);
      await controller.setDefaultVolume(42);
      final saved = await SqliteSettingsRepository(database).load();
      expect(saved.windowsMediaControls, enabled);
      expect(saved.backgroundPlayback, isFalse);
    }
    await controller.resetToDefaults();
    expect((await repository.load()).windowsMediaControls, isTrue);
  });

  test('a queued edit cannot expose an unsaved media control opt-in', () async {
    final gate = Completer<void>();
    final repository = MemorySettingsRepository()
      ..value = AppSettings(windowsMediaControls: false)
      ..pendingWrite = gate;
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    final observed = <bool>[];
    container.listen(
      settingsControllerProvider,
      (_, next) => observed.add(next.requireValue.windowsMediaControls),
    );
    final write = expectLater(
      controller.setWindowsMediaControls(true),
      throwsStateError,
    );
    final volume = controller.setDefaultVolume(42);
    await Future<void>.delayed(Duration.zero);
    repository.pendingWrite = null;
    gate.completeError(StateError('write failed'));
    await write;
    await volume;
    expect(observed, isNot(contains(true)));
    expect(repository.value.windowsMediaControls, isFalse);
    expect(repository.value.defaultVolume, 42);
  });

  testWidgets(
    'only Windows exposes the SMTC toggle and failed saves keep it off',
    (tester) async {
      final repository = MemorySettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: const Scaffold(
              body: SettingsScreen(category: SettingsCategory.playback),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(SwitchListTile, '系统媒体控制（SMTC）');
      expect(find.text('后台播放'), findsOneWidget);
      if (defaultTargetPlatform != TargetPlatform.windows) {
        expect(toggle, findsNothing);
        return;
      }
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(repository.value.windowsMediaControls, isFalse);
      repository.failWrites = true;
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('设置保存失败，请重试'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(repository.value.windowsMediaControls, isFalse);
    },
    variant: TargetPlatformVariant.all(),
  );
}
