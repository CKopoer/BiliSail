import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilisail/core/platform/settings_file_picker.dart';
import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/content_filter.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/data/json_settings_files.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/memory_settings_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late SqliteSettingsRepository repo;
  late JsonSettingsFiles files;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = SqliteSettingsRepository(db);
    files = JsonSettingsFiles(repo);
  });
  tearDown(() => db.close());

  test('one portable JSON file round trips into SQLite without private or installation state', () async {
    await db.writeSetting('onboarding.quickSetup.v1', 'skipped');
    await db.writeSetting('playback.volume.v1', '37');
    await db.writeSetting('unrelated', 'not-for-export');
    final initial = repo.defaults.copyWith(
      theme: AppThemePreference.darkNeutral,
      autoPlay: false,
      playbackTabLimit: 0,
      hiddenHomeTabs: {HomeTab.cinema},
      commentFilter: ContentFilter(keywords: ['剧透', '广告'], blockGoods: true),
      danmakuBlockedWords: ['测试'],
      shortcuts: const ShortcutSettings.defaults().withKeys(
        ShortcutAction.playPause,
        ['Ctrl+7'],
      ),
      playbackRates: [1, 1.5, 2],
      defaultPlaybackRate: 1.5,
      androidInterfaceMode: AndroidInterfaceMode.television,
      sponsorBlockServerUrl: 'https://private.example.com',
      updateMirror: 'https://private.example.com/',
    );
    final bytes = files.encode(initial);
    final text = utf8.decode(bytes);
    for (final field in [
      'private.example',
      'appIcon',
      'androidInterfaceMode',
      'not-for-export',
      'onboarding',
      'playback.volume',
      'SESSDATA',
    ]) {
      expect(text, isNot(contains(field)));
    }
    final preview = files.decode(bytes);
    expect(await db.readSetting('preferences.v1'), isNull);
    await repo.save(preview);
    final loaded = await repo.load();
    expect(loaded.theme, initial.theme);
    expect(loaded.autoPlay, isFalse);
    expect(loaded.playbackTabLimit, 0);
    expect(loaded.commentFilter.keywords, initial.commentFilter.keywords);
    expect(loaded.danmakuBlockedWords, initial.danmakuBlockedWords);
    expect(loaded.shortcuts.keysFor(ShortcutAction.playPause), ['Ctrl+7']);
    expect(loaded.defaultPlaybackRate, 1.5);
    expect(loaded.hiddenHomeTabs, initial.hiddenHomeTabs);
    expect(files.encode(loaded), bytes);
    expect(await db.readSetting('playback.volume.v1'), '37');
    expect(await db.readSetting('onboarding.quickSetup.v1'), 'skipped');
  });

  test('opaque legacy shortcut fields cannot leak into exported settings', () {
    final shortcuts = ShortcutSettings.fromJson({
      'bindings': {'playPause': 42},
      'cookie': 'SESSDATA=secret',
    });
    expect(shortcuts.storedJson, isNotNull);
    final encoded = files.encode(repo.defaults.copyWith(shortcuts: shortcuts));
    expect(utf8.decode(encoded), isNot(contains('secret')));
    expect(
      files.decode(encoded).shortcuts.keysFor(ShortcutAction.playPause),
      isEmpty,
    );
  });

  test(
    'invalid, incomplete, newer and oversized files do not change storage',
    () async {
      await repo.save(repo.defaults);
      final snapshot = await db.readSetting('preferences.v1');
      Uint8List modified(void Function(Map<String, Object?> data) modify) {
        final envelope = jsonDecode(
          utf8.decode(files.encode(repo.defaults)),
        ) as Map<String, Object?>;
        modify(envelope['preferences'] as Map<String, Object?>);
        return utf8.encode(jsonEncode(envelope));
      }

      for (final bytes in [
        Uint8List(0),
        Uint8List(SettingsFilePicker.maxBytes + 1),
        Uint8List.fromList([0xff, 0x00]),
        utf8.encode('{'),
        utf8.encode('[]'),
        utf8.encode('{"theme":"dark"}'),
        modified((data) => data.remove('theme')),
        modified((data) => data['autoPlay'] = 'no'),
        modified((data) => data['schemaVersion'] = 9999),
        modified((data) => data['shortcuts'] = false),
        modified((data) => data['recommendations'] = {}),
        modified((data) => data['danmakuBlockedWords'] = [123]),
      ]) {
        expect(() => files.decode(bytes), throwsA(isA<AppFailure>()));
      }
      expect(await db.readSetting('preferences.v1'), snapshot);
    },
  );

  test('device-dependent danmaku size and optional layout values work across devices', () {
    final mobile = SqliteSettingsRepository(
      db,
      androidDanmakuDefaults: (detectedTelevision: false, televisionScale: 0.9),
    );
    final other = JsonSettingsFiles(mobile);
    final source = mobile.defaults.copyWith(
      interfaceScale: InterfaceScalePreference.percent125,
    );
    final desktop = files.decode(other.encode(source));
    expect(desktop.interfaceScale, InterfaceScalePreference.percent125);
    expect(desktop.danmakuFontScale, repo.defaults.danmakuFontScale);
    expect(
      other
          .decode(files.encode(desktop.copyWith(danmakuFontScale: 1.2)))
          .danmakuFontScale,
      1.2,
    );
  });

  test(
    'Android exchanges only bounded JSON bytes with the document picker',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('bilisail/settings_file');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Uint8List? saved;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'saveSettings') {
          saved = call.arguments as Uint8List;
          return true;
        }
        expect(call.method, 'openSettings');
        expect(call.arguments, isNull);
        return saved;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(await files.open(0), isNull);
      expect(
        await files.export(
          0,
          repo.defaults.copyWith(theme: AppThemePreference.light),
        ),
        isTrue,
      );
      expect((await files.open(0))?.theme, AppThemePreference.light);
      saved = Uint8List(SettingsFilePicker.maxBytes + 1);
      await expectLater(files.open(0), throwsA(isA<AppFailure>()));
    },
  );

  test('desktop file dialog passes the owner and handles real files, size limits and cancellation', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final dir = await Directory.systemTemp.createTemp('bilisail-file-test-');
    final file = File('${dir.path}/哔帆.json');
    addTearDown(() async {
      if (await file.exists()) await file.delete();
      await dir.delete();
    });
    const channel = MethodChannel('bilisail/image_picker');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var cancel = false;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.arguments, {'viewId': 42});
      calls.add(call.method);
      return cancel ? <String>[] : [file.path];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(
      await files.export(42, repo.defaults.copyWith(autoPlay: false)),
      isTrue,
    );
    expect(await file.exists(), isTrue);
    expect((await files.open(42))?.autoPlay, isFalse);
    expect(calls, ['saveSettings', 'openSettings']);
    await file.writeAsBytes(Uint8List(SettingsFilePicker.maxBytes + 1));
    await expectLater(files.open(42), throwsA(isA<AppFailure>()));
    cancel = true;
    expect(await files.export(42, repo.defaults), isFalse);
    expect(await files.open(42), isNull);
  });

  test('import is committed before visibility and preserves device choices and custom endpoints', () async {
    final memory = MemorySettingsRepository()
      ..value = repo.defaults.copyWith(
        androidInterfaceMode: AndroidInterfaceMode.standard,
        updateMirror: 'https://local.example.com/',
        sponsorBlockServerUrl: 'https://local.example.com',
      );
    final provider = settingsControllerProvider;
    final container = ProviderContainer.test(
      overrides: [settingsRepositoryProvider.overrideWithValue(memory)],
    );
    final old = await container.read(provider.future);
    final controller = container.read(provider.notifier);
    final draft = repo.defaults.copyWith(
      androidInterfaceMode: AndroidInterfaceMode.television,
      autoPlay: false,
      theme: AppThemePreference.dark,
      shortcuts: const ShortcutSettings.defaults().withEnabled(false),
      updateMirror: 'https://other.example.com/',
    );
    memory.failWrites = true;
    await expectLater(controller.importSettings(draft), throwsStateError);
    expect(container.read(provider).value, same(old));
    memory.failWrites = false;
    memory.pendingWrite = Completer();
    final pending = controller.importSettings(draft);
    final edit = controller.setCacheImages(false);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(provider).value, same(old));
    memory.pendingWrite?.complete();
    await pending;
    await edit;
    expect(memory.value.cacheImages, isFalse);
    expect(memory.value.autoPlay, isFalse);
    expect(memory.value.shortcuts.enabled, isFalse);
    expect(memory.value.androidInterfaceMode, old.androidInterfaceMode);
    expect(memory.value.sponsorBlockServerUrl, old.sponsorBlockServerUrl);
    expect(memory.value.updateMirror, old.updateMirror);
    expect(container.read(provider).value?.theme, AppThemePreference.dark);
  });

  test(
    'export waits for a pending edit and uses the last committed snapshot',
    () async {
      final memory = MemorySettingsRepository();
      final output = _Output();
      final container = ProviderContainer.test(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(memory),
          settingsFileRepositoryProvider.overrideWithValue(output),
        ],
      );
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      memory.pendingWrite = Completer();
      final edit = controller.setAutoPlay(false);
      final export = controller.exportSettings(3);
      await Future<void>.delayed(Duration.zero);
      expect(output.saved, isNull);
      memory.pendingWrite?.complete();
      await edit;
      expect(await export, isTrue);
      expect(output.saved?.autoPlay, isFalse);
    },
  );
}

class _Output implements SettingsFileRepository {
  AppSettings? saved;
  @override
  Future<bool> export(int viewId, AppSettings settings) async {
    saved = settings;
    return true;
  }

  @override
  Future<AppSettings?> open(int viewId) async => saved;
}
