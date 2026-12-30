import 'dart:async';
import 'dart:convert';

import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:material_ui/material_ui.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/memory_settings_repository.dart';

void main() {
  test('both settings constructors prefer native video layers', () {
    for (final settings in [AppSettings(), const AppSettings.defaults()]) {
      expect(settings.nativeVideoLayer, isTrue);
      expect(
        settings.androidVideoOutput,
        AndroidVideoOutputPreference.layeredSurface,
      );
    }
  });

  test(
    'native video layers default on and preserve valid saved preferences',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = SqliteSettingsRepository(database);
      expect((await repository.load()).nativeVideoLayer, isTrue);
      for (final value in [null, 'true', 1, 'false', 0, false, true]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 102,
            'nativeVideoLayer': ?value,
            'androidVideoOutput': 'directTexture',
            'defaultVolume': 37,
          }),
        );
        final loaded = await repository.load();
        expect(loaded.nativeVideoLayer, value != false);
        expect(loaded.defaultVolume, 37);
      }
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      for (final value in [false, true, false]) {
        await controller.setNativeVideoLayer(value);
        final saved = await SqliteSettingsRepository(database).load();
        expect(saved.copyWith(defaultVolume: 46).nativeVideoLayer, value);
        expect(
          saved.androidVideoOutput,
          AndroidVideoOutputPreference.directTexture,
        );
      }
      await controller.resetToDefaults();
      expect((await repository.load()).nativeVideoLayer, isTrue);
    },
  );

  testWidgets(
    'native video choices persist and failed writes restore the selection',
    (tester) async {
      final repository = MemorySettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(
            builder: AppNoticeHost.builder,
            home: Scaffold(
              body: SettingsScreen(category: SettingsCategory.quality),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final layered = find.text('原生独立分层（默认）');
      await tester.scrollUntilVisible(
        layered,
        280,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(layered);
      await tester.pumpAndSettle();
      expect(find.text('解码直出纹理（实验）'), findsNothing);
      expect(repository.value.nativeVideoLayer, isTrue);
      final compatible = find.text('兼容渲染');
      await tester.ensureVisible(compatible);
      await tester.pumpAndSettle();
      await tester.tap(compatible);
      await tester.pumpAndSettle();
      expect(repository.value.nativeVideoLayer, isFalse);
      repository.failWrites = true;
      await tester.ensureVisible(layered);
      await tester.pumpAndSettle();
      await tester.tap(layered);
      await tester.pumpAndSettle();
      expect(repository.value.nativeVideoLayer, isFalse);
      expect(
        tester
            .widget<ChoiceChip>(
              find.ancestor(of: compatible, matching: find.byType(ChoiceChip)),
            )
            .selected,
        isTrue,
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.windows,
    }),
  );

  test('Windows HDR mode controls only the selected presentations', () {
    for (final mode in WindowsHdrSwitch.values) {
      expect(mode.allows(fullScreen: false), mode == WindowsHdrSwitch.always);
      expect(mode.allows(fullScreen: true), mode != WindowsHdrSwitch.off);
    }
  });

  test('system HDR defaults off and survives save and reset', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = SqliteSettingsRepository(database);
    expect((await repository.load()).windowsHdrSwitch, WindowsHdrSwitch.off);
    for (final value in [null, 'unknown', 123, true]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 76,
          'windowsHdrSwitch': ?value,
          'defaultVolume': 37,
        }),
      );
      final legacy = await repository.load();
      expect(legacy.windowsHdrSwitch, WindowsHdrSwitch.off);
      expect(legacy.defaultVolume, 37);
    }
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    for (final mode in WindowsHdrSwitch.values) {
      await controller.setWindowsHdrSwitch(mode);
      await controller.setTheme(AppThemePreference.dark);
      expect((await repository.load()).windowsHdrSwitch, mode);
    }
    await controller.resetToDefaults();
    expect((await repository.load()).windowsHdrSwitch, WindowsHdrSwitch.off);
  });

  test('pending or failed saves never activate Windows HDR', () async {
    final repository = MemorySettingsRepository()..pendingWrite = Completer();
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    WindowsHdrSwitch current() => container
        .read(settingsControllerProvider)
        .requireValue
        .windowsHdrSwitch;
    final write = controller.setWindowsHdrSwitch(
      WindowsHdrSwitch.fullscreenOnly,
    );
    final volume = controller.setDefaultVolume(42);
    expect(current(), WindowsHdrSwitch.off);
    repository.pendingWrite?.complete();
    await Future.wait([write, volume]);
    expect(current(), WindowsHdrSwitch.fullscreenOnly);
    expect(repository.value.windowsHdrSwitch, current());
    repository.failWrites = true;
    await expectLater(
      controller.setWindowsHdrSwitch(WindowsHdrSwitch.always),
      throwsStateError,
    );
    expect(current(), WindowsHdrSwitch.fullscreenOnly);
  });

  testWidgets(
    'Windows offers three system HDR choices and warns about blanking',
    (tester) async {
      final repository = MemorySettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(
            home: Scaffold(
              body: SettingsScreen(category: SettingsCategory.quality),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('自动切换系统 HDR'), findsOneWidget);
      expect(find.textContaining('短暂黑屏'), findsOneWidget);
      for (final (label, mode) in [
        ('仅全屏', WindowsHdrSwitch.fullscreenOnly),
        ('始终自动', WindowsHdrSwitch.always),
      ]) {
        final choice = find.widgetWithText(ChoiceChip, label);
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(repository.value.windowsHdrSwitch, mode);
        expect(tester.widget<ChoiceChip>(choice).selected, isTrue);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('software decoding keeps Android output controls visible', (
    tester,
  ) async {
    final repository = MemorySettingsRepository()
      ..value = AppSettings(
        androidVideoOutput: AndroidVideoOutputPreference.directTexture,
      );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.quality),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('软件解码'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('软件解码'));
    await tester.pumpAndSettle();
    expect(find.text('播放后端'), findsNothing);
    expect(find.text('自动切换系统 HDR'), findsNothing);
    expect(find.text('fvp（实验性）'), findsNothing);
    expect(find.text('优先视频编码'), findsOneWidget);
    expect(find.text('优先音质'), findsOneWidget);
    expect(find.text('GPU 设备'), findsNothing);
    final direct = find.text('解码直出纹理（实验）');
    ChoiceChip directChip() => tester.widget<ChoiceChip>(
      find.ancestor(of: direct, matching: find.byType(ChoiceChip)),
    );
    expect(direct, findsOneWidget);
    expect(directChip().selected, isTrue);
    expect(directChip().onSelected, isNull);
    expect(find.textContaining('软件解码使用兼容渲染'), findsOneWidget);
    expect(repository.value.videoDecoding, VideoDecodingPreference.software);
    await tester.ensureVisible(find.text('硬件解码（优先）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('硬件解码（优先）'));
    await tester.pumpAndSettle();
    expect(directChip().onSelected, isNotNull);
    expect(directChip().selected, isTrue);
    expect(
      repository.value.androidVideoOutput,
      AndroidVideoOutputPreference.directTexture,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  for (final backend in ['fvp', 'fsplayer', 'unknown']) {
    test(
      '$backend falls back and saves without resetting other preferences',
      () async {
        final database = AppDatabase(NativeDatabase.memory());
        addTearDown(database.close);
        final repository = SqliteSettingsRepository(database);
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 44,
            'playbackBackend': backend,
            'videoDecoding': 'software',
            'androidVideoOutput': 'directTexture',
            'defaultVolume': 37,
            'defaultPlaybackRate': 1.5,
            'autoPlay': false,
          }),
        );
        final settings = await repository.load();
        expect(settings.playbackBackend, PlaybackBackendPreference.mediaKit);
        expect(settings.videoDecoding, VideoDecodingPreference.software);
        expect(
          settings.androidVideoOutput,
          AndroidVideoOutputPreference.directTexture,
        );
        expect(settings.defaultVolume, 37);
        expect(settings.defaultPlaybackRate, 1.5);
        expect(settings.autoPlay, isFalse);
        await repository.save(
          settings.copyWith(theme: AppThemePreference.dark),
        );
        final snapshot = jsonDecode(
          (await database.readSetting('preferences.v1'))!,
        ) as Map<String, Object?>;
        expect(snapshot['playbackBackend'], 'mediaKit');
        final reloaded = await SqliteSettingsRepository(database).load();
        expect(reloaded.playbackBackend, PlaybackBackendPreference.mediaKit);
        expect(reloaded.videoDecoding, settings.videoDecoding);
        expect(reloaded.androidVideoOutput, settings.androidVideoOutput);
        expect(reloaded.defaultVolume, settings.defaultVolume);
        expect(reloaded.defaultPlaybackRate, settings.defaultPlaybackRate);
        expect(reloaded.autoPlay, settings.autoPlay);
        expect(reloaded.theme, AppThemePreference.dark);
      },
    );
  }
  test('old GPU preference is ignored and removed on save without resetting settings', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = SqliteSettingsRepository(database);
    await database.writeSetting(
      'preferences.v1',
      jsonEncode({
        'schemaVersion': 43,
        'fvpGpuDeviceId': 'dxgi:old-device',
        'playbackBackend': 'fvp',
        'videoDecoding': 'software',
        'androidVideoOutput': 'directTexture',
        'defaultVolume': 37,
      }),
    );
    final settings = await repository.load();
    expect(settings.playbackBackend, PlaybackBackendPreference.mediaKit);
    expect(settings.videoDecoding, VideoDecodingPreference.software);
    expect(
      settings.androidVideoOutput,
      AndroidVideoOutputPreference.directTexture,
    );
    expect(settings.defaultVolume, 37);
    await repository.save(settings.copyWith(theme: AppThemePreference.dark));
    final snapshot = jsonDecode(
      (await database.readSetting('preferences.v1'))!,
    ) as Map<String, Object?>;
    expect(snapshot.containsKey('fvpGpuDeviceId'), isFalse);
    expect(snapshot['schemaVersion'], greaterThanOrEqualTo(44));
    final reloaded = await repository.load();
    expect(reloaded.playbackBackend, settings.playbackBackend);
    expect(reloaded.videoDecoding, settings.videoDecoding);
    expect(reloaded.androidVideoOutput, settings.androidVideoOutput);
    expect(reloaded.defaultVolume, 37);
    expect(reloaded.theme, AppThemePreference.dark);
  });
  testWidgets('Android direct-output chips save and roll back failed writes', (
    tester,
  ) async {
    final repository = MemorySettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          builder: AppNoticeHost.builder,
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.quality),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final direct = find.text('解码直出纹理（实验）');
    await tester.scrollUntilVisible(
      direct,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(direct);
    await tester.pumpAndSettle();
    expect(
      repository.value.androidVideoOutput,
      AndroidVideoOutputPreference.directTexture,
    );
    final layered = find.text('原生独立分层（默认）');
    await tester.ensureVisible(layered);
    await tester.pumpAndSettle();
    await tester.tap(layered);
    await tester.pumpAndSettle();
    expect(
      repository.value.androidVideoOutput,
      AndroidVideoOutputPreference.layeredSurface,
    );
    repository.failWrites = true;
    await tester.ensureVisible(find.text('兼容渲染'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('兼容渲染'));
    await tester.pumpAndSettle();
    expect(
      repository.value.androidVideoOutput,
      AndroidVideoOutputPreference.layeredSurface,
    );
    expect(
      tester
          .widget<ChoiceChip>(
            find.ancestor(of: layered, matching: find.byType(ChoiceChip)),
          )
          .selected,
      true,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  test('Android output persists, migrates invalid fields and resets', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = SqliteSettingsRepository(database);
    expect(
      (await repository.load()).androidVideoOutput,
      AndroidVideoOutputPreference.layeredSurface,
    );
    for (final value in [null, 'future', 123]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 41,
          'androidVideoOutput': ?value,
          'defaultVolume': 37,
        }),
      );
      final settings = await repository.load();
      expect(
        settings.androidVideoOutput,
        AndroidVideoOutputPreference.layeredSurface,
      );
      expect(settings.defaultVolume, 37);
    }
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    await controller.setAndroidVideoOutput(
      AndroidVideoOutputPreference.directTexture,
    );
    final saved = await repository.load();
    expect(
      saved.androidVideoOutput,
      AndroidVideoOutputPreference.directTexture,
    );
    expect(
      saved.copyWith(theme: AppThemePreference.dark).androidVideoOutput,
      saved.androidVideoOutput,
    );
    expect(saved.defaultVolume, 37);
    await controller.setAndroidVideoOutput(
      AndroidVideoOutputPreference.layeredSurface,
    );
    final reopened = await SqliteSettingsRepository(database).load();
    expect(
      reopened.androidVideoOutput,
      AndroidVideoOutputPreference.layeredSurface,
    );
    expect(reopened.defaultVolume, 37);
    await controller.setAndroidVideoOutput(
      AndroidVideoOutputPreference.renderedTexture,
    );
    expect(
      (await repository.load()).androidVideoOutput,
      AndroidVideoOutputPreference.renderedTexture,
    );
    await controller.resetToDefaults();
    expect(
      (await repository.load()).androidVideoOutput,
      AndroidVideoOutputPreference.layeredSurface,
    );
  });
  test('backend defaults, migration, persistence and reset retain unrelated settings', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = SqliteSettingsRepository(database);
    expect(
      (await repository.load()).playbackBackend,
      PlaybackBackendPreference.mediaKit,
    );
    for (final value in [null, 'fvp', 'unknown', 1, {}, []]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 40,
          'playbackBackend': value,
          'defaultVolume': 37,
        }),
      );
      final settings = await repository.load();
      expect(settings.playbackBackend, PlaybackBackendPreference.mediaKit);
      expect(settings.defaultVolume, 37);
    }
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    await controller.setDefaultVolume(42);
    expect(
      (await SqliteSettingsRepository(database).load()).playbackBackend,
      PlaybackBackendPreference.mediaKit,
    );
    expect((await repository.load()).defaultVolume, 42);
    await controller.resetToDefaults();
    expect(
      (await repository.load()).playbackBackend,
      PlaybackBackendPreference.mediaKit,
    );
  });
}
