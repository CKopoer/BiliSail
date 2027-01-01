import 'dart:convert';

import 'package:bilisail/app/platform_defaults.dart';
import 'package:bilisail/domain/content_filter.dart';
import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/settings_snapshot.dart';

void main() {
  late AppDatabase database;
  late SqliteSettingsRepository repository;

  test('clipboard links default on and preserve an explicit opt-out', () async {
    expect((await repository.load()).recognizeClipboardLinks, isTrue);
    for (final value in [null, 'false', 0, false, true]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({'schemaVersion': 107, 'recognizeClipboardLinks': ?value}),
      );
      final settings = await repository.load();
      expect(settings.recognizeClipboardLinks, value != false);
      await repository.save(
        settings.copyWith(sidebarCollapsed: true).normalized(),
      );
      expect((await repository.load()).recognizeClipboardLinks, value != false);
      final stored = jsonDecode(
        (await database.readSetting('preferences.v1'))!,
      ) as Map<String, Object?>;
      expect(stored['schemaVersion'], expectedSettingsSnapshotVersion);
      expect(stored['recognizeClipboardLinks'], value != false);
    }
  });

  test(
    'subtitle preference migrates the legacy switch and validates new values',
    () async {
      expect(
        (await repository.load()).subtitlePreference,
        SubtitlePreference.off,
      );
      for (final (legacy, choice, expected) in [
        (true, null, SubtitlePreference.preferNonAi),
        (false, null, SubtitlePreference.off),
        ('true', null, SubtitlePreference.off),
        (null, null, SubtitlePreference.off),
        (true, 'off', SubtitlePreference.off),
        (false, 'skipAi', SubtitlePreference.skipAi),
        (true, 'unknown', SubtitlePreference.off),
        (null, 1, SubtitlePreference.off),
      ]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 104,
            'subtitlesEnabled': ?legacy,
            'subtitlePreference': ?choice,
          }),
        );
        expect((await repository.load()).subtitlePreference, expected);
      }
      for (final choice in SubtitlePreference.values) {
        await repository.save(AppSettings(subtitlePreference: choice));
        final snapshot = jsonDecode(
          (await database.readSetting('preferences.v1'))!,
        ) as Map<String, Object?>;
        expect(snapshot['schemaVersion'], expectedSettingsSnapshotVersion);
        expect(snapshot['subtitlePreference'], choice.name);
        expect(snapshot.containsKey('subtitlesEnabled'), isFalse);
        expect((await repository.load()).subtitlePreference, choice);
      }
    },
  );

  test(
    'danmaku interaction is opt-in for new, old and invalid preferences',
    () async {
      expect((await repository.load()).danmakuInteractionEnabled, isFalse);
      for (final value in [null, 'true', 1, false]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 103,
            'danmakuInteractionEnabled': ?value,
          }),
        );
        expect((await repository.load()).danmakuInteractionEnabled, isFalse);
      }
    },
  );

  test(
    'preserves legacy themes and defaults invalid values to system',
    () async {
      for (final (field, expected) in [
        (null, AppThemePreference.system),
        (42, AppThemePreference.system),
        ('unknown', AppThemePreference.system),
        ('system', AppThemePreference.system),
        ('light', AppThemePreference.light),
        ('dark', AppThemePreference.dark),
      ]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({'schemaVersion': 95, 'theme': ?field}),
        );
        expect((await repository.load()).theme, expected);
      }
    },
  );

  test('pure black upgrades to neutral gray and survives restart', () async {
    await database.writeSetting(
      'preferences.v1',
      jsonEncode({
        'schemaVersion': 96,
        'theme': 'darkAmoled',
        'autoPlay': false,
      }),
    );
    final migrated = await repository.load();
    expect(migrated.theme, AppThemePreference.darkNeutral);
    await repository.save(migrated);
    final saved = jsonDecode(
      (await database.readSetting('preferences.v1')) ?? '{}',
    ) as Map<String, Object?>;
    expect(saved['theme'], 'darkNeutral');
    expect(saved['schemaVersion'], expectedSettingsSnapshotVersion);
    final reloaded = await SqliteSettingsRepository(database).load();
    expect(reloaded.theme, AppThemePreference.darkNeutral);
    expect(reloaded.autoPlay, isFalse);
    await repository.save(reloaded.copyWith(theme: AppThemePreference.dark));
    expect((await repository.load()).theme, AppThemePreference.dark);
    await repository.save(repository.defaults);
    expect((await repository.load()).theme, AppThemePreference.system);
  });

  test(
    'comment and dynamic filters upgrade independently and round trip',
    () async {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 97,
          'recommendations': {
            'titleKeywords': ['首页'],
          },
        }),
      );
      final legacy = await repository.load();
      expect(legacy.commentFilter.enabled, isFalse);
      expect(legacy.dynamicFilter.enabled, isFalse);
      await repository.save(
        legacy.copyWith(
          commentFilter: ContentFilter(keywords: [' Ctrl+F ', 'Ctrl+F']),
          dynamicFilter: ContentFilter(keywords: ['剧透'], blockGoods: true),
        ),
      );
      final restored = await SqliteSettingsRepository(database).load();
      expect(restored.commentFilter.keywords, ['Ctrl+F']);
      expect(restored.commentFilter.blockGoods, isFalse);
      expect(restored.dynamicFilter.matches('剧透预警'), isTrue);
      expect(restored.dynamicFilter.blockGoods, isTrue);
      expect(restored.recommendations.titleKeywords, ['首页']);
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 98,
          'commentFilter': {
            'keywords': [false, '', 'ok', 'x' * 65],
            'blockGoods': 1,
          },
          'dynamicFilter': 'invalid',
        }),
      );
      final repaired = await repository.load();
      expect(repaired.commentFilter.keywords, ['ok']);
      expect(repaired.commentFilter.blockGoods, isFalse);
      expect(repaired.dynamicFilter.enabled, isFalse);
      await repository.save(repository.defaults);
      expect((await repository.load()).commentFilter.enabled, isFalse);
    },
  );

  test('video enhancements opt in independently, persist and reset', () async {
    for (final fields in [
      <String, Object?>{},
      {
        'superResolution': 'ultra',
        'animeOnlySuperResolution': 0,
        'frameInterpolation': 'yes',
      },
    ]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({'schemaVersion': 98, 'autoPlay': false, ...fields}),
      );
      final old = await repository.load();
      expect(old.superResolution, SuperResolution.off);
      expect(old.animeOnlySuperResolution, isTrue);
      expect(old.frameInterpolation, isFalse);
      expect(old.autoPlay, isFalse);
    }
    await repository.save(
      repository.defaults.copyWith(
        superResolution: SuperResolution.quality,
        animeOnlySuperResolution: false,
        frameInterpolation: true,
      ),
    );
    final loaded = await SqliteSettingsRepository(database).load();
    expect(loaded.superResolution, SuperResolution.quality);
    expect(loaded.animeOnlySuperResolution, isFalse);
    expect(loaded.frameInterpolation, isTrue);
    await repository.save(loaded.copyWith(frameInterpolation: false));
    expect((await repository.load()).superResolution, SuperResolution.quality);
    await repository.save(repository.defaults);
    expect((await repository.load()).superResolution, SuperResolution.off);
    expect((await repository.load()).frameInterpolation, isFalse);
  });

  test('live SC retention defaults off and survives unrelated saves', () async {
    expect(AppSettings().keepLiveSuperChats, isFalse);
    expect((await repository.load()).keepLiveSuperChats, isFalse);
    for (final field in <Object?>[null, 'true', 1, false, true]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 94,
          'keepLiveSuperChats': ?field,
          'danmakuEnabled': false,
        }),
      );
      final loaded = await repository.load();
      expect(loaded.keepLiveSuperChats, field == true);
      await repository.save(loaded.copyWith(theme: AppThemePreference.dark));
      final reloaded = await SqliteSettingsRepository(database).load();
      expect(reloaded.keepLiveSuperChats, field == true);
      expect(reloaded.danmakuEnabled, isFalse);
    }
  });

  test(
    'transition preference defaults on and survives unrelated saves',
    () async {
      expect((await repository.load()).transitionAnimations, isTrue);
      for (final field in <Object?>[null, 0, 'false', false, true]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 90,
            'transitionAnimations': ?field,
            'predictiveBackEnabled': false,
          }),
        );
        final loaded = await repository.load();
        expect(loaded.transitionAnimations, field != false);
        final next = loaded
            .copyWith(theme: AppThemePreference.dark)
            .normalized();
        await repository.save(next);
        final reloaded = await SqliteSettingsRepository(database).load();
        expect(reloaded.transitionAnimations, field != false);
        expect(reloaded.predictiveBackEnabled, isFalse);
        expect(database.schemaVersion, 4);
      }
    },
  );

  test(
    'mobile mini player preserves preferences across migrations and modes',
    () async {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        final mode = mobileMiniPlayerModeForPlatform(platform);
        expect(
          mode,
          platform == TargetPlatform.android
              ? MobileMiniPlayerMode.system
              : MobileMiniPlayerMode.inApp,
        );
        SqliteSettingsRepository open() => SqliteSettingsRepository(
          database,
          defaultMobileMiniPlayerMode: mode,
        );
        expect(open().defaults.mobileMiniPlayerMode, mode);
        for (final invalid in [null, 12, 'other']) {
          await database.writeSetting(
            'preferences.v1',
            jsonEncode({
              'schemaVersion': 84,
              'mobileMiniPlayerMode': ?invalid,
              'autoMiniPlayerOnBack': 'true',
            }),
          );
          final s = await open().load();
          expect(s.mobileMiniPlayerMode, mode);
          expect(s.autoMiniPlayerOnBack, isFalse);
        }
        final chosen = mode == MobileMiniPlayerMode.system
            ? MobileMiniPlayerMode.inApp
            : MobileMiniPlayerMode.system;
        await open().save(
          open().defaults.copyWith(
            mobileMiniPlayerMode: chosen,
            autoMiniPlayerOnBack: true,
          ),
        );
        final saved = await open().load();
        expect(saved.mobileMiniPlayerMode, chosen);
        expect(saved.autoMiniPlayerOnBack, isTrue);
      }
    },
  );

  test('quick favorites honor platform defaults and saved choices', () async {
    for (final enabled in [true, false]) {
      SqliteSettingsRepository open() =>
          SqliteSettingsRepository(database, defaultQuickFavorite: enabled);
      for (final value in [null, 'true', 1, []]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 83,
            'quickFavorite': ?value,
            'theme': 'dark',
          }),
        );
        final loaded = await open().load();
        expect(loaded.quickFavorite, enabled);
        expect(loaded.theme, AppThemePreference.dark);
      }
      await open().save(
        (await open().load()).copyWith(quickFavorite: !enabled),
      );
      expect((await open().load()).quickFavorite, !enabled);
    }
  });

  test('wide tabs default to left and preserve valid preferences', () async {
    expect(AppSettings().wideTabAlignment, WideTabAlignment.left);
    expect((await repository.load()).wideTabAlignment, WideTabAlignment.left);
    for (final value in [null, 'unknown', 1, true, <String>[]]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 78,
          'wideTabAlignment': ?value,
          'sidebarStyle': 'expanded',
        }),
      );
      final loaded = await repository.load();
      expect(loaded.wideTabAlignment, WideTabAlignment.left);
      expect(loaded.sidebarStyle, SidebarStyle.expanded);
    }
    for (final alignment in WideTabAlignment.values) {
      final settings = (await repository.load()).copyWith(
        wideTabAlignment: alignment,
      );
      await repository.save(settings.copyWith(sidebarCollapsed: true));
      final restored = await SqliteSettingsRepository(database).load();
      expect(restored.wideTabAlignment, alignment);
      expect(restored.sidebarStyle, SidebarStyle.expanded);
      expect(restored.sidebarCollapsed, isTrue);
    }
  });

  test('TV defaults preserve existing Android choices on upgrade', () async {
    final old = jsonEncode({
      'schemaVersion': 75,
      'navigationMode': 'multipleTabs',
      'playbackTabLimit': 0,
      'defaultPlaybackRate': 1.5,
      'font': 'system',
      'shortcuts': {'enabled': false},
      'danmakuEnabled': false,
      'preferredQuality': 120,
    });
    final fresh = await repository.load();
    await database.writeSetting('preferences.v1', old);
    final upgraded = await repository.load();
    for (final settings in [AppSettings(), fresh, upgraded]) {
      expect(settings.androidInterfaceMode, AndroidInterfaceMode.automatic);
      expect(settings.tvResourceMode, TvResourceMode.automatic);
      expect(settings.tvSafeInsetPercent, 4);
    }
    expect(await database.readSetting('preferences.v1'), old);
    await repository.save(upgraded);
    final restored = await SqliteSettingsRepository(database).load();
    expect(restored.navigationMode, WorkspaceNavigationMode.multipleTabs);
    expect(restored.playbackTabLimit, 0);
    expect(restored.defaultPlaybackRate, 1.5);
    expect(restored.font, AppFontPreference.system);
    expect(restored.shortcuts.enabled, isFalse);
    expect(restored.danmakuEnabled, isFalse);
    expect(restored.preferredQuality, 120);
    expect(database.schemaVersion, 4);
  });

  test('TV preferences persist independently of the current device', () async {
    for (final mode in AndroidInterfaceMode.values) {
      for (final resources in TvResourceMode.values) {
        for (final inset in [0, 7, 10]) {
          final settings = AppSettings.defaults(
            androidInterfaceMode: mode,
            tvResourceMode: resources,
            tvSafeInsetPercent: inset,
          );
          await repository.save(settings.copyWith(cacheImages: false));
          final saved = jsonDecode(
            (await database.readSetting('preferences.v1'))!,
          ) as Map<String, Object?>;
          expect(saved['schemaVersion'], expectedSettingsSnapshotVersion);
          expect(saved['androidInterfaceMode'], mode.name);
          expect(saved['tvResourceMode'], resources.name);
          expect(saved['tvSafeInsetPercent'], inset);
          final restored = await SqliteSettingsRepository(database).load();
          expect(restored.androidInterfaceMode, mode);
          expect(restored.tvResourceMode, resources);
          expect(restored.tvSafeInsetPercent, inset);
        }
      }
    }
  });

  test('invalid TV preferences only reset the affected field', () async {
    Future<AppSettings> read(String key, Object? value) async {
      final snapshot = <String, Object?>{
        'androidInterfaceMode': 'television',
        'tvResourceMode': 'economy',
        'tvSafeInsetPercent': 8,
      };
      snapshot[key] = value;
      await database.writeSetting('preferences.v1', jsonEncode(snapshot));
      return repository.load();
    }

    for (final invalid in [null, true, 'unknown', 1, <String>[]]) {
      final layout = await read('androidInterfaceMode', invalid);
      expect(layout.androidInterfaceMode, AndroidInterfaceMode.automatic);
      expect(layout.tvResourceMode, TvResourceMode.economy);
      expect(layout.tvSafeInsetPercent, 8);
      final resources = await read('tvResourceMode', invalid);
      expect(resources.androidInterfaceMode, AndroidInterfaceMode.television);
      expect(resources.tvResourceMode, TvResourceMode.automatic);
      expect(resources.tvSafeInsetPercent, 8);
    }
    for (final invalid in [null, true, '5', 1.0, 2.5, -1, 11]) {
      final settings = await read('tvSafeInsetPercent', invalid);
      expect(settings.androidInterfaceMode, AndroidInterfaceMode.television);
      expect(settings.tvResourceMode, TvResourceMode.economy);
      expect(settings.tvSafeInsetPercent, 4);
    }
  });

  test(
    'playback progress reporting defaults and persists each interface',
    () async {
      expect(
        (await repository.load()).playbackProgressReporting,
        PlaybackProgressReporting.automatic,
      );
      for (final value in [null, 1, 'unknown']) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 72,
            'playbackProgressReporting': ?value,
          }),
        );
        expect(
          (await repository.load()).playbackProgressReporting,
          PlaybackProgressReporting.automatic,
        );
      }
      for (final option in PlaybackProgressReporting.values) {
        await repository.save(
          (await repository.load()).copyWith(playbackProgressReporting: option),
        );
        final restored = await SqliteSettingsRepository(database).load();
        expect(restored.playbackProgressReporting, option);
        expect(
          restored
              .copyWith(resumePlayback: false)
              .normalized()
              .playbackProgressReporting,
          option,
        );
      }
    },
  );
  test(
    'the Android audio driver and shared mode round-trip for every selection',
    () async {
      expect(
        (await repository.load()).androidAudioOutput,
        defaultAndroidAudioOutput,
      );
      for (final driver in AndroidAudioDriver.values) {
        for (final mode in AndroidAudioPerformanceMode.values) {
          final selection = defaultAndroidAudioOutput.copyWith(
            driver: driver,
            mode: mode,
          );
          await repository.save(
            (await repository.load()).copyWith(androidAudioOutput: selection),
          );
          expect(
            (await SqliteSettingsRepository(
              database,
            ).load()).androidAudioOutput,
            selection,
          );
        }
      }
    },
  );

  test(
    'legacy Android audio modes migrate using the selected driver',
    () async {
      const legacy = {
        'aaudioPerformanceMode': 'powerSaving',
        'openSlPerformanceMode': 'latencyEffects',
        'audioTrackPerformanceMode': 'none',
      };
      Future<AndroidAudioOutput> load(Map<String, Object?> fields) async {
        await database.writeSetting('preferences.v1', jsonEncode(fields));
        return (await repository.load()).androidAudioOutput;
      }

      for (final driver in AndroidAudioDriver.values) {
        final output = await load({
          ...legacy,
          'androidAudioDriver': driver.name,
        });
        final expected = switch (driver) {
          AndroidAudioDriver.aaudio ||
          AndroidAudioDriver.auto => AndroidAudioPerformanceMode.powerSaving,
          AndroidAudioDriver.opensles => AndroidAudioPerformanceMode.lowLatency,
          AndroidAudioDriver.audiotrack => AndroidAudioPerformanceMode.none,
        };
        expect(output, (driver: driver, mode: expected));
      }
      for (final entry in {
        'none': AndroidAudioPerformanceMode.none,
        'latency': AndroidAudioPerformanceMode.lowLatency,
        'latencyEffects': AndroidAudioPerformanceMode.lowLatency,
        'powerSaving': AndroidAudioPerformanceMode.powerSaving,
      }.entries) {
        final output = await load({'openSlPerformanceMode': entry.key});
        expect(output, defaultAndroidAudioOutput.copyWith(mode: entry.value));
      }
      expect(
        (await load({
          ...legacy,
          'aaudioPerformanceMode': false,
          'openSlPerformanceMode': 'unknown',
          'audioTrackPerformanceMode': 'lowLatency',
        })).mode,
        AndroidAudioPerformanceMode.lowLatency,
      );
      expect(
        await load({
          'androidAudioDriver': false,
          'openSlPerformanceMode': false,
        }),
        defaultAndroidAudioOutput,
      );
      for (final value in ['none', 'invalid']) {
        expect(
          await load({...legacy, 'androidAudioPerformanceMode': value}),
          defaultAndroidAudioOutput,
        );
      }

      await load(legacy);
      await repository.save(await repository.load());
      final snapshot = jsonDecode(
        (await database.readSetting('preferences.v1'))!,
      ) as Map<String, Object?>;
      expect(snapshot['androidAudioPerformanceMode'], 'powerSaving');
      for (final key in legacy.keys) {
        expect(snapshot.containsKey(key), isFalse);
      }
    },
  );

  test(
    'playback cache falls back per field and persists custom sizes',
    () async {
      const defaults = (
        videoForwardMiB: 16,
        videoBackwardMiB: 8,
        liveForwardMiB: 16,
      );
      expect((await repository.load()).playbackCache, defaults);
      await database.writeSetting(
        'preferences.v1',
        '{"schemaVersion":59,"theme":"dark"}',
      );
      expect((await repository.load()).playbackCache, defaults);

      await database.writeSetting(
        'preferences.v1',
        '{"schemaVersion":60,"videoForwardCacheMiB":129,"videoBackwardCacheMiB":0,"liveForwardCacheMiB":"24"}',
      );
      final loaded = await repository.load();
      expect(loaded.playbackCache, (
        videoForwardMiB: 16,
        videoBackwardMiB: 0,
        liveForwardMiB: 16,
      ));
      const custom = (
        videoForwardMiB: 32,
        videoBackwardMiB: 0,
        liveForwardMiB: 24,
      );
      await repository.save(loaded.copyWith(playbackCache: custom));
      expect(
        (await SqliteSettingsRepository(database).load()).playbackCache,
        custom,
      );
      expect(database.schemaVersion, 4);
    },
  );
  test('wheel parameter legacy defaults, invalid values and every mode round trip', () async {
    for (final invalid in ['null', '"invalid"', 'true', '1e999']) {
      await database.writeSetting(
        'preferences.v1',
        '{"schemaVersion":51,"wheelScrollAnimation":"spring","wheelDampingRatio":0.75,"chromiumScrollCurve":$invalid,"wheelScrollDistanceMultiplier":$invalid,"wheelScrollDurationMultiplier":$invalid}',
      );
      final settings = await repository.load();
      expect(settings.chromiumScrollCurve, ChromiumScrollCurve.easeInOut);
      expect(settings.wheelScrollDistanceMultiplier, 1);
      expect(settings.wheelScrollDurationMultiplier, 1.3);
      expect(settings.wheelScrollAnimation, WheelScrollAnimation.spring);
      expect(settings.wheelDampingRatio, .75);
    }
    await database.writeSetting(
      'preferences.v1',
      '{"schemaVersion":51,"wheelScrollAnimation":"spring","wheelDampingRatio":0.75}',
    );
    final legacy = await repository.load();
    expect(legacy.wheelScrollDistanceMultiplier, 1);
    expect(legacy.wheelScrollDurationMultiplier, 1.3);
    await database.writeSetting(
      'preferences.v1',
      '{"schemaVersion":52,"wheelScrollAnimation":"chromium","wheelScrollDurationMultiplier":1.0}',
    );
    expect((await repository.load()).wheelScrollDurationMultiplier, 1.0);
    expect(
      (await repository.load()).wheelScrollAnimation,
      WheelScrollAnimation.chromium,
    );
    for (final mode in WheelScrollAnimation.values) {
      for (final curve in ChromiumScrollCurve.values) {
        await repository.save(
          legacy.copyWith(
            wheelScrollAnimation: mode,
            chromiumScrollCurve: curve,
            wheelScrollDistanceMultiplier: 1.75,
            wheelScrollDurationMultiplier: 2.5,
          ),
        );
        final settings = await SqliteSettingsRepository(database).load();
        expect(settings.wheelScrollAnimation, mode);
        expect(settings.chromiumScrollCurve, curve);
        expect(settings.wheelScrollDistanceMultiplier, 1.75);
        expect(settings.wheelScrollDurationMultiplier, 2.5);
        expect(settings.wheelDampingRatio, .75);
      }
    }
    expect(database.schemaVersion, 4);
  });
  test(
    'wheel animation migrates and persists without changing spring damping',
    () async {
      for (final value in [null, 'invalid', true, 123]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 50,
            'wheelScrollAnimation': value,
            'wheelDampingRatio': .75,
            'theme': 'dark',
          }),
        );
        final legacy = await repository.load();
        expect(legacy.wheelScrollAnimation, WheelScrollAnimation.spring);
        expect(legacy.wheelDampingRatio, .75);
        expect(legacy.theme, AppThemePreference.dark);
      }
      await database.writeSetting(
        'preferences.v1',
        '{"schemaVersion":50,"wheelDampingRatio":0.75}',
      );
      final legacy = await repository.load();
      expect(legacy.wheelScrollAnimation, WheelScrollAnimation.spring);
      for (final mode in WheelScrollAnimation.values) {
        await repository.save(legacy.copyWith(wheelScrollAnimation: mode));
        final loaded = await SqliteSettingsRepository(database).load();
        expect(loaded.wheelScrollAnimation, mode);
        expect(loaded.wheelDampingRatio, .75);
        final snapshot = jsonDecode(
          (await database.readSetting('preferences.v1'))!,
        ) as Map<String, Object?>;
        expect(snapshot['schemaVersion'], expectedSettingsSnapshotVersion);
        expect(snapshot['wheelScrollAnimation'], mode.name);
      }
      expect(database.schemaVersion, 4);
    },
  );
  test('tab close mouse options migrate with safe defaults', () async {
    for (final legacy in [
      <String, Object?>{},
      {
        'closeTabOnMiddleClick': 'true',
        'closeTabOnRightClick': 1,
        'closeTabOnDoubleClick': null,
      },
    ]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({'schemaVersion': 46, 'theme': 'dark', ...legacy}),
      );
      final loaded = await repository.load();
      expect(loaded.closeTabOnMiddleClick, isFalse);
      expect(loaded.closeTabOnRightClick, isFalse);
      expect(loaded.closeTabOnDoubleClick, isFalse);
      expect(loaded.theme, AppThemePreference.dark);
    }
    expect(database.schemaVersion, 4);
  });

  test(
    'tab close mouse options persist every independent combination',
    () async {
      for (var mask = 0; mask < 8; mask++) {
        await repository.save(
          AppSettings(
            closeTabOnMiddleClick: (mask & 1) != 0,
            closeTabOnRightClick: (mask & 2) != 0,
            closeTabOnDoubleClick: (mask & 4) != 0,
          ).copyWith(cacheImages: false).normalized(),
        );
        for (final mode in WorkspaceNavigationMode.values) {
          final settings = (await repository.load()).copyWith(
            navigationMode: mode,
          );
          await repository.save(settings);
          final restored = await repository.load();
          expect(restored.closeTabOnMiddleClick, (mask & 1) != 0);
          expect(restored.closeTabOnRightClick, (mask & 2) != 0);
          expect(restored.closeTabOnDoubleClick, (mask & 4) != 0);
          expect(restored.cacheImages, isFalse);
          expect(restored.navigationMode, mode);
        }
      }
    },
  );

  test(
    'picture gesture preferences migrate, validate, persist and reset',
    () async {
      for (final legacy in [
        <String, Object?>{},
        {
          'playerShrinkVideo': 'false',
          'playerFullscreenGesture': 0,
          'playerFullscreenGestureReverse': null,
        },
      ]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 37,
            'fullscreenSwipeControls': false,
            ...legacy,
          }),
        );
        final loaded = await repository.load();
        expect(loaded.playerShrinkVideo, isTrue);
        expect(loaded.playerFullscreenGesture, isTrue);
        expect(loaded.playerFullscreenGestureReverse, isFalse);
        expect(loaded.fullscreenSwipeControls, isFalse);
      }
      await repository.save(
        AppSettings(
          playerShrinkVideo: false,
          playerFullscreenGesture: false,
          playerFullscreenGestureReverse: true,
        ),
      );
      final loaded = (await SqliteSettingsRepository(
        database,
      ).load()).normalized().copyWith(defaultVolume: 50);
      expect(loaded.playerShrinkVideo, isFalse);
      expect(loaded.playerFullscreenGesture, isFalse);
      expect(loaded.playerFullscreenGestureReverse, isTrue);
      await repository.save(const AppSettings.defaults());
      final reset = await repository.load();
      expect(reset.playerShrinkVideo, isTrue);
      expect(reset.playerFullscreenGesture, isTrue);
      expect(reset.playerFullscreenGestureReverse, isFalse);
    },
  );

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = SqliteSettingsRepository(database);
  });
  tearDown(() => database.close());
  test('member preferences migrate without losing ordinary RGB and reset consistently', () async {
    await database.writeSetting(
      'preferences.v1',
      jsonEncode({
        'schemaVersion': 35,
        'danmakuSendMode': 4,
        'danmakuSendColor': 1,
        'danmakuSendColorful': 'true',
        'danmakuShowVip': 0,
      }),
    );
    var settings = await repository.load();
    expect(settings.danmakuSendStyle, (mode: 4, color: 1, colorful: false));
    expect(settings.danmakuShowVip, isTrue);
    settings = settings.copyWith(
      danmakuSendStyle: (mode: 4, color: 1, colorful: true),
      danmakuShowVip: false,
    );
    await repository.save(settings);
    settings = await SqliteSettingsRepository(database).load();
    expect(settings.danmakuSendStyle, (mode: 4, color: 1, colorful: true));
    expect(settings.danmakuShowVip, isFalse);
    expect(
      (jsonDecode((await database.readSetting('preferences.v1'))!)
          as Map)['schemaVersion'],
      greaterThanOrEqualTo(38),
    );
    await repository.save(const AppSettings.defaults());
    settings = await repository.load();
    expect(settings.danmakuSendStyle.colorful, isFalse);
    expect(settings.danmakuShowVip, isTrue);
  });
  test('global send style migrates old settings, rejects malformed fields and reloads', () async {
    for (final (mode, color) in <(Object?, Object?)>[
      (null, null),
      (2, -1),
      ('5', '123456'),
      (5.0, 123456.5),
      (true, false),
    ]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 34,
          'danmakuSendMode': mode,
          'danmakuSendColor': color,
          'autoPlay': false,
        }),
      );
      final loaded = await repository.load();
      expect(loaded.danmakuSendStyle, (
        mode: 1,
        color: 0xffffff,
        colorful: false,
      ));
      expect(loaded.autoPlay, isFalse);
    }
    for (final mode in [1, 4, 5]) {
      for (final color in [0, 1, 0x123456, 0xffffff]) {
        await repository.save(
          AppSettings(
            danmakuSendStyle: (mode: mode, color: color, colorful: false),
          ),
        );
        final reloaded = await SqliteSettingsRepository(database).load();
        expect(reloaded.danmakuSendStyle, (
          mode: mode,
          color: color,
          colorful: false,
        ));
      }
    }
    await repository.save(const AppSettings.defaults());
    expect((await repository.load()).danmakuSendStyle, (
      mode: 1,
      color: 0xffffff,
      colorful: false,
    ));
    expect(database.schemaVersion, 4);
  });

  test(
    'every video quality persists and invalid IDs use the default',
    () async {
      for (final quality in AppSettings.supportedQualities) {
        await repository.save(AppSettings(preferredQuality: quality));
        final loaded = await repository.load();
        expect(loaded.preferredQuality, quality);
        final snapshot = jsonDecode(
          (await database.readSetting('preferences.v1'))!,
        ) as Map<String, Object?>;
        expect(snapshot['preferredQuality'], quality);
      }
      for (final invalid in <Object?>[
        null,
        '116',
        116.5,
        74.5,
        true,
        0,
        -1,
        999,
      ]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 32,
            'preferredQuality': invalid,
            'preferredLiveQuality': 250,
          }),
        );
        final loaded = await repository.load();
        expect(loaded.preferredQuality, 80);
        expect(loaded.preferredLiveQuality, 250);
      }
    },
  );

  test(
    'related autoplay defaults, invalid snapshots, save and reset',
    () async {
      expect(AppSettings().continuousRelatedPlayback, isFalse);
      expect(const AppSettings.defaults().continuousRelatedPlayback, isFalse);
      for (final value in <Object?>[null, 'true', 1, true, false]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 32,
            'continuousRelatedPlayback': value,
            'continuousPlayback': true,
            'autoPlay': false,
          }),
        );
        final loaded = await repository.load();
        expect(loaded.continuousRelatedPlayback, value is bool ? value : false);
        expect(loaded.continuousPlayback, isTrue);
        expect(loaded.autoPlay, isFalse);
        await repository.save(loaded.copyWith(continuousRelatedPlayback: true));
        expect((await repository.load()).continuousRelatedPlayback, isTrue);
      }
      await repository.save(const AppSettings.defaults());
      expect((await repository.load()).continuousRelatedPlayback, isFalse);
      expect(database.schemaVersion, 4);
    },
  );
  test(
    'stream and audio preferences migrate, validate, reset and reload',
    () async {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 31,
          'preferredQuality': 64,
          'liveStreamPreference': {
            'protocol': 'bad',
            'format': 'flv',
            'codec': 'hevc',
          },
          'preferredAudioQuality': 'future',
        }),
      );
      final initial = await repository.load();
      expect(initial.liveStreamPreference.isAutomatic, isTrue);
      expect(initial.preferredAudioQuality, AudioQualityPreference.aac192);
      expect(initial.preferredQuality, 64);
      const preference = LiveStreamPreference(
        protocol: 'http_hls',
        format: 'ts',
        codec: 'hevc',
      );
      for (final audio in AudioQualityPreference.values) {
        await repository.save(
          initial.copyWith(
            liveStreamPreference: preference,
            preferredAudioQuality: audio,
          ),
        );
        final loaded = await repository.load();
        expect(loaded.liveStreamPreference, preference);
        expect(loaded.preferredAudioQuality, audio);
        final snapshot = jsonDecode(
          (await database.readSetting('preferences.v1'))!,
        );
        expect(snapshot['schemaVersion'], greaterThanOrEqualTo(38));
        expect(snapshot['liveStreamPreference'], preference.toJson());
      }
      await repository.save(const AppSettings.defaults());
      expect(
        (await repository.load()).liveStreamPreference.isAutomatic,
        isTrue,
      );
      expect(
        (await repository.load()).preferredAudioQuality,
        AudioQualityPreference.aac192,
      );
      expect(database.schemaVersion, 4);
    },
  );
  test(
    'update mirrors use GitHub by default and round-trip HTTPS prefixes',
    () async {
      for (final mirror in [
        null,
        3,
        'http://mirror.example',
        'https://bad.example/?key=foo',
      ]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 92,
            'checkPrereleaseUpdates': true,
            'updateMirror': ?mirror,
          }),
        );
        final loaded = await repository.load();
        expect(loaded.updateMirror, isEmpty);
        expect(loaded.checkPrereleaseUpdates, isTrue);
      }
      await repository.save(
        AppSettings(updateMirror: 'https://mirror.example/base'),
      );
      expect(
        (await SqliteSettingsRepository(database).load()).updateMirror,
        'https://mirror.example/base/',
      );
    },
  );

  test('prerelease checks default off, preserve saved choices and migrate old snapshots', () async {
    expect(AppSettings().checkPrereleaseUpdates, isFalse);
    expect(const AppSettings.defaults().checkPrereleaseUpdates, isFalse);
    expect((await repository.load()).checkPrereleaseUpdates, isFalse);
    for (final snapshot in <Map<String, Object?>>[
      {'schemaVersion': 30, 'theme': 'dark'},
      for (final invalid in <Object?>[null, 'true', 1, <Object>[]])
        {
          'schemaVersion': 30,
          'theme': 'dark',
          'checkPrereleaseUpdates': invalid,
        },
    ]) {
      await database.writeSetting('preferences.v1', jsonEncode(snapshot));
      final loaded = await repository.load();
      expect(loaded.checkPrereleaseUpdates, isFalse);
      expect(loaded.theme, AppThemePreference.dark);
      for (final enabled in [true, false]) {
        await repository.save(loaded.copyWith(checkPrereleaseUpdates: enabled));
        final reloaded = await SqliteSettingsRepository(database).load();
        expect(reloaded.checkPrereleaseUpdates, enabled);
        expect(reloaded.theme, AppThemePreference.dark);
      }
    }
    expect(database.schemaVersion, 4);
  });
  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    test(
      'Apple shortcut defaults persist, preserve custom bindings and reset on $platform',
      () async {
        final repo = SqliteSettingsRepository(
          database,
          defaultShortcuts: shortcutSettingsForPlatform(platform),
        );
        expect(
          (await repo.load()).shortcuts.actionFor('Meta+W'),
          ShortcutAction.closeTab,
        );
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'theme': 'dark',
            'shortcuts': {'holdRate': 2},
          }),
        );
        final legacy = await repo.load();
        expect(legacy.shortcuts.actionFor('Meta+T'), ShortcutAction.newTab);
        expect(legacy.shortcuts.isEnabled(ShortcutAction.bossKey), isFalse);
        await repo.save(
          legacy.copyWith(
            shortcuts: legacy.shortcuts
                .withKeys(ShortcutAction.closeTab, ['Ctrl+W'])
                .withKeys(ShortcutAction.nextTab, ['Meta+K'])
                .withKeys(ShortcutAction.previousTab, [])
                .withActionEnabled(ShortcutAction.nextTab, false)
                .withActionEnabled(
                  ShortcutAction.bossKey,
                  platform == TargetPlatform.macOS,
                ),
          ),
        );
        final restored = await repo.load();
        expect(restored.shortcuts.useAppleDefaults, isTrue);
        expect(restored.shortcuts.keysFor(ShortcutAction.closeTab), ['Ctrl+W']);
        expect(restored.shortcuts.keysFor(ShortcutAction.nextTab), ['Meta+K']);
        expect(restored.shortcuts.isEnabled(ShortcutAction.nextTab), isFalse);
        expect(restored.shortcuts.keysFor(ShortcutAction.previousTab), isEmpty);
        expect(restored.shortcuts.actionFor('Meta+R'), ShortcutAction.refresh);
        expect(
          restored.shortcuts.actionFor('Shift+Meta+Q'),
          platform == TargetPlatform.macOS ? ShortcutAction.bossKey : null,
        );
        await repo.save(repo.defaults);
        expect(
          (await repo.load()).shortcuts.actionFor('Shift+Meta+BracketRight'),
          ShortcutAction.nextTab,
        );
        expect(
          (await repo.load()).shortcuts.isEnabled(ShortcutAction.bossKey),
          isFalse,
        );
        expect(database.schemaVersion, 4);
      },
    );
  }
  test(
    'global volume setting migrates and persists independently of defaults',
    () async {
      expect(AppSettings().rememberVolumeGlobally, isFalse);
      expect(const AppSettings.defaults().rememberVolumeGlobally, isFalse);
      expect((await repository.load()).rememberVolumeGlobally, isFalse);
      for (final invalid in [null, 'true', 1, <Object>[]]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 26,
            'defaultVolume': 35.5,
            'theme': 'dark',
            'rememberVolumeGlobally': invalid,
          }),
        );
        final loaded = await repository.load();
        expect(loaded.rememberVolumeGlobally, isFalse);
        for (final enabled in [true, false]) {
          await repository.save(
            loaded.copyWith(rememberVolumeGlobally: enabled),
          );
          final reloaded = await SqliteSettingsRepository(database).load();
          expect(reloaded.rememberVolumeGlobally, enabled);
          expect(reloaded.defaultVolume, 35.5);
          expect(reloaded.theme, AppThemePreference.dark);
        }
      }
      expect(database.schemaVersion, 4);
    },
  );
  test('remembered volume rejects invalid stored values', () async {
    expect(await repository.loadRememberedVolume(), isNull);
    for (final invalid in [
      'null',
      'true',
      'NaN',
      'Infinity',
      '-1',
      '101',
      '{}',
    ]) {
      await database.writeSetting('playback.volume.v1', invalid);
      expect(await repository.loadRememberedVolume(), isNull);
    }
    for (final volume in [0.0, 35.5, 100.0]) {
      await repository.saveRememberedVolume(volume);
      expect(
        await SqliteSettingsRepository(database).loadRememberedVolume(),
        volume,
      );
    }
  });
  test('default comments migrate and persist both choices', () async {
    expect(AppSettings().defaultShowComments, isFalse);
    expect(const AppSettings.defaults().defaultShowComments, isFalse);
    expect((await repository.load()).defaultShowComments, isFalse);
    for (final snapshot in [
      {'schemaVersion': 25, 'theme': 'dark', 'autoPlay': false},
      for (final invalid in [null, 'true', 1, <Object>[]])
        {'theme': 'dark', 'autoPlay': false, 'defaultShowComments': invalid},
    ]) {
      await database.writeSetting('preferences.v1', jsonEncode(snapshot));
      final loaded = await repository.load();
      expect(loaded.defaultShowComments, isFalse);
      for (final enabled in [true, false]) {
        await repository.save(loaded.copyWith(defaultShowComments: enabled));
        final reloaded = await SqliteSettingsRepository(database).load();
        expect(reloaded.defaultShowComments, enabled);
        expect(reloaded.theme, AppThemePreference.dark);
        expect(reloaded.autoPlay, isFalse);
        expect(
          reloaded.copyWith(defaultVolume: 50).defaultShowComments,
          enabled,
        );
      }
    }
    expect(database.schemaVersion, 4);
  });
  test(
    'playback sidebar collapse defaults off and persists both choices',
    () async {
      expect(AppSettings().autoCollapsePlaybackSidebar, isFalse);
      expect(const AppSettings.defaults().autoCollapsePlaybackSidebar, isFalse);
      expect((await repository.load()).autoCollapsePlaybackSidebar, isFalse);

      for (final snapshot in [
        {'sidebarCollapsed': true},
        {'sidebarCollapsed': true, 'autoCollapsePlaybackSidebar': 'true'},
      ]) {
        await database.writeSetting('preferences.v1', jsonEncode(snapshot));
        final loaded = await repository.load();
        expect(loaded.autoCollapsePlaybackSidebar, isFalse);
        for (final enabled in [true, false]) {
          await repository.save(
            loaded.copyWith(autoCollapsePlaybackSidebar: enabled),
          );
          final reloaded = await SqliteSettingsRepository(database).load();
          expect(reloaded.autoCollapsePlaybackSidebar, enabled);
          expect(reloaded.sidebarCollapsed, isTrue);
        }
      }
    },
  );
  test(
    'sidebar preferences migrate independently and persist all choices',
    () async {
      expect((await repository.load()).sidebarStyle, SidebarStyle.compact);
      expect((await repository.load()).sidebarCollapsed, isFalse);
      for (final invalid in [null, 42, 'invalid', true]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 24,
            'sidebarStyle': invalid,
            'sidebarCollapsed': invalid,
            'theme': 'dark',
          }),
        );
        final loaded = await repository.load();
        expect(loaded.sidebarStyle, SidebarStyle.compact);
        expect(loaded.sidebarCollapsed, invalid is bool ? invalid : false);
        expect(loaded.theme, AppThemePreference.dark);
      }
      for (final style in SidebarStyle.values) {
        for (final collapsed in [false, true]) {
          await repository.save(
            AppSettings(sidebarStyle: style, sidebarCollapsed: collapsed),
          );
          final loaded = await repository.load();
          expect(loaded.sidebarStyle, style);
          expect(loaded.sidebarCollapsed, collapsed);
        }
      }
    },
  );
  test(
    'fullscreen swipe controls default, migrate and persist both choices',
    () async {
      expect((await repository.load()).fullscreenSwipeControls, isTrue);
      for (final value in [null, 'invalid', 0, false, true]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 23,
            'theme': 'dark',
            'fullscreenSwipeControls': value,
          }),
        );
        final loaded = await repository.load();
        expect(loaded.fullscreenSwipeControls, value is bool ? value : true);
        expect(loaded.theme, AppThemePreference.dark);
        await repository.save(loaded.copyWith(fullscreenSwipeControls: false));
        expect((await repository.load()).fullscreenSwipeControls, isFalse);
        await repository.save(loaded.copyWith(fullscreenSwipeControls: true));
        expect((await repository.load()).fullscreenSwipeControls, isTrue);
      }
    },
  );
  test('swipe volume defaults to system and preserves saved targets', () async {
    expect(
      (await repository.load()).swipeVolumeTarget,
      SwipeVolumeTarget.system,
    );
    for (final fields in <Map<String, Object?>>[
      {},
      {'swipeVolumeTarget': 'unknown'},
      {'swipeVolumeTarget': true},
    ]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({'schemaVersion': 70, 'defaultVolume': 25, ...fields}),
      );
      final loaded = await repository.load();
      expect(loaded.swipeVolumeTarget, SwipeVolumeTarget.system);
      expect(loaded.defaultVolume, 25);
    }

    for (final target in SwipeVolumeTarget.values.reversed) {
      final settings = (await repository.load()).copyWith(
        swipeVolumeTarget: target,
      );
      await repository.save(settings);
      final restarted = await SqliteSettingsRepository(database).load();
      expect(restarted.swipeVolumeTarget, target);
      expect(restarted.defaultVolume, 25);
    }
  });
  for (final platform in TargetPlatform.values) {
    test('full text tooltips migrate and persist on $platform', () async {
      final enabled = fullTextTooltipsForPlatform(platform);
      SqliteSettingsRepository open() =>
          SqliteSettingsRepository(database, defaultFullTextTooltips: enabled);
      final store = open();
      expect((await store.load()).fullTextTooltips, enabled);
      for (final snapshot in [
        '{"schemaVersion":77,"theme":"dark"}',
        for (final invalid in ['null', '"true"', '1', '[]'])
          '{"theme":"dark","fullTextTooltips":$invalid}',
      ]) {
        await database.writeSetting('preferences.v1', snapshot);
        final loaded = await store.load();
        expect(loaded.fullTextTooltips, enabled);
        expect(loaded.theme, AppThemePreference.dark);
      }
      for (final choice in [!enabled, enabled]) {
        await store.save(
          (await store.load()).copyWith(fullTextTooltips: choice),
        );
        final reloaded = await open().load();
        expect(reloaded.fullTextTooltips, choice);
        expect(reloaded.theme, AppThemePreference.dark);
      }
    });

    test('hover playback migrates and persists choices on $platform', () async {
      final platformDefault = videoCardHoverPlaybackForPlatform(platform);
      repository = SqliteSettingsRepository(
        database,
        defaultVideoCardHoverPlayback: platformDefault,
      );
      expect((await repository.load()).videoCardHoverPlayback, platformDefault);
      for (final snapshot in [
        '{"schemaVersion":22,"theme":"dark","autoPlay":false}',
        for (final invalid in ['null', '"false"', '0', '[]'])
          '{"theme":"dark","autoPlay":false,"videoCardHoverPlayback":$invalid}',
      ]) {
        await database.writeSetting('preferences.v1', snapshot);
        final loaded = await repository.load();
        expect(loaded.videoCardHoverPlayback, platformDefault);
        expect(loaded.autoPlay, isFalse);
        expect(loaded.theme, AppThemePreference.dark);
      }
      for (final enabled in [false, true]) {
        final settings = (await repository.load()).copyWith(
          videoCardHoverPlayback: enabled,
        );
        await repository.save(settings);
        final reloaded = await SqliteSettingsRepository(
          database,
          defaultVideoCardHoverPlayback: platformDefault,
        ).load();
        expect(reloaded.videoCardHoverPlayback, enabled);
        expect(reloaded.autoPlay, isFalse);
        expect(reloaded.theme, AppThemePreference.dark);
      }
      expect(database.schemaVersion, 4);
    });
  }

  test(
    'official PGC auto skip defaults, reload and malformed snapshot fallback',
    () async {
      expect((await repository.load()).autoSkipPgcIntroOutro, isFalse);
      for (final enabled in [true, false]) {
        await repository.save(AppSettings(autoSkipPgcIntroOutro: enabled));
        expect((await repository.load()).autoSkipPgcIntroOutro, enabled);
      }
      for (final value in [null, 'true', 1]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({'autoSkipPgcIntroOutro': value}),
        );
        expect((await repository.load()).autoSkipPgcIntroOutro, isFalse);
      }
      expect(
        AppSettings(autoSkipPgcIntroOutro: true)
            .normalized()
            .autoSkipPgcIntroOutro,
        isTrue,
      );
    },
  );

  test(
    'sponsor defaults preserve saved modes and category selections',
    () async {
      final defaults = await repository.load();
      expect(defaults.sponsorBlockMode, SponsorBlockMode.manual);
      expect(
        defaults.sponsorBlockCategories,
        AppSettings.supportedSponsorCategories,
      );
      for (final mode in SponsorBlockMode.values) {
        for (final categories in <List<String>>[
          [],
          ['sponsor'],
          ['intro', 'preview'],
        ]) {
          await repository.save(
            AppSettings(
              sponsorBlockMode: mode,
              sponsorBlockCategories: categories,
            ),
          );
          final loaded = await repository.load();
          expect(loaded.sponsorBlockMode, mode);
          expect(loaded.sponsorBlockCategories, categories);
        }
      }
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'sponsorBlockMode': 'unknown',
          'sponsorBlockCategories': 7,
        }),
      );
      final fallback = await repository.load();
      expect(fallback.sponsorBlockMode, SponsorBlockMode.manual);
      expect(
        fallback.sponsorBlockCategories,
        AppSettings.supportedSponsorCategories,
      );
    },
  );
  test(
    'sponsor server URL falls back for old and invalid snapshots and reloads',
    () async {
      expect((await repository.load()).sponsorBlockServerUrl, isEmpty);
      for (final invalid in [
        null,
        7,
        'example.com',
        'ftp://example.com',
        'https://',
        'https://user@example.com',
        'https://example.com:99999',
        'https://example.com?key=value',
        'https://example.com#fragment',
      ]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 73,
            'theme': 'dark',
            'sponsorBlockServerUrl': ?invalid,
          }),
        );
        final loaded = await repository.load();
        expect(loaded.sponsorBlockServerUrl, isEmpty, reason: '$invalid');
        expect(loaded.theme, AppThemePreference.dark);
      }
      final settings = await repository.load();
      await repository.save(
        settings.copyWith(
          sponsorBlockServerUrl: '  http://localhost:8000/sponsor/  ',
        ),
      );
      final reloaded = await SqliteSettingsRepository(database).load();
      expect(reloaded.sponsorBlockServerUrl, 'http://localhost:8000/sponsor');
      expect(reloaded.theme, AppThemePreference.dark);
    },
  );
  test(
    'sponsor button distance migrates, normalizes and survives reload',
    () async {
      expect((await repository.load()).sponsorBlockBottomPadding, 120);
      for (final invalid in ['null', '"invalid"', 'true', '1e999']) {
        await database.writeSetting(
          'preferences.v1',
          '{"theme":"dark","sponsorBlockBottomPadding":$invalid}',
        );
        final loaded = await repository.load();
        expect(loaded.sponsorBlockBottomPadding, 120);
        expect(loaded.theme, AppThemePreference.dark);
      }
      await database.writeSetting('preferences.v1', '{"theme":"dark"}');
      expect((await repository.load()).sponsorBlockBottomPadding, 120);
      for (final (chosen, expected) in [
        (-1.0, 0.0),
        (0.0, 0.0),
        (80.0, 80.0),
        (120.0, 120.0),
        (240.0, 240.0),
        (999.0, 240.0),
        (double.nan, 120.0),
      ]) {
        await repository.save(
          (await repository.load()).copyWith(sponsorBlockBottomPadding: chosen),
        );
        final reloaded = await SqliteSettingsRepository(database).load();
        expect(reloaded.sponsorBlockBottomPadding, expected);
        expect(reloaded.theme, AppThemePreference.dark);
      }
      expect(database.schemaVersion, 4);
    },
  );
  test('wheel damping migrates and survives save and reload', () async {
    expect((await repository.load()).wheelDampingRatio, 1.3);
    for (final invalid in ['null', '"invalid"', 'true', '1e999']) {
      await database.writeSetting(
        'preferences.v1',
        '{"schemaVersion":20,"theme":"dark","wheelDampingRatio":$invalid}',
      );
      final loaded = await repository.load();
      expect(loaded.wheelDampingRatio, 1.3);
      expect(loaded.theme, AppThemePreference.dark);
    }
    await database.writeSetting(
      'preferences.v1',
      '{"schemaVersion":20,"theme":"dark","cacheImages":false}',
    );
    final legacy = await repository.load();
    expect(legacy.wheelDampingRatio, 1.3);
    for (final ratio in [.5, .75, 1.0, 1.3, 1.55, 2.0]) {
      await repository.save(legacy.copyWith(wheelDampingRatio: ratio));
      final loaded = await SqliteSettingsRepository(database).load();
      expect(loaded.wheelDampingRatio, ratio);
      expect(loaded.theme, AppThemePreference.dark);
      expect(loaded.cacheImages, isFalse);
      final snapshot = jsonDecode(
        (await database.readSetting('preferences.v1')) ?? '{}',
      ) as Map<String, Object?>;
      expect(snapshot['schemaVersion'], greaterThanOrEqualTo(28));
      expect(snapshot['wheelDampingRatio'], ratio);
    }
    expect(database.schemaVersion, 4);
  });

  for (final defaults in [
    (area: .5, fontScale: .6),
    (area: .75, fontScale: .8),
    (area: .75, fontScale: 1.0),
  ]) {
    group('danmaku defaults $defaults', () {
      setUp(() {
        repository = SqliteSettingsRepository(
          database,
          defaultDanmakuArea: defaults.area,
          defaultDanmakuFontScale: defaults.fontScale,
        );
      });
      test('empty settings use platform defaults', () async {
        final loaded = await repository.load();
        expect(loaded.danmakuArea, defaults.area);
        expect(loaded.danmakuFontScale, defaults.fontScale);
      });
      test('missing and invalid fields use platform defaults', () async {
        for (final snapshot in [
          '{"theme":"dark"}',
          for (final invalid in ['null', '"invalid"', 'true', '1e999'])
            '{"theme":"dark","danmakuArea":$invalid,'
                '"danmakuFontScale":$invalid}',
        ]) {
          await database.writeSetting('preferences.v1', snapshot);
          final loaded = await repository.load();
          expect(loaded.danmakuArea, defaults.area);
          expect(loaded.danmakuFontScale, defaults.fontScale);
          expect(loaded.theme, AppThemePreference.dark);
        }
      });
      test(
        'saved values survive reload regardless of platform defaults',
        () async {
          for (final chosen in [
            (area: .5, fontScale: .6),
            (area: .75, fontScale: 1.0),
            (area: 1.0, fontScale: .2),
          ]) {
            await repository.save(
              AppSettings(
                danmakuArea: chosen.area,
                danmakuFontScale: chosen.fontScale,
                theme: AppThemePreference.dark,
              ),
            );
            final loaded = await repository.load();
            expect(loaded.danmakuArea, chosen.area);
            expect(loaded.danmakuFontScale, chosen.fontScale);
            expect(loaded.theme, AppThemePreference.dark);
          }
        },
      );
    });
  }
  test(
    'high energy platform fallback migrates and explicit preferences win',
    () async {
      for (final fallback in [false, true]) {
        final scoped = SqliteSettingsRepository(
          database,
          defaultHighEnergyProgressEnabled: fallback,
        );
        for (final invalid in [null, 'true', 1]) {
          await database.writeSetting(
            'preferences.v1',
            jsonEncode({
              'schemaVersion': 19,
              'autoPlay': false,
              'highEnergyProgressEnabled': ?invalid,
            }),
          );
          final loaded = await scoped.load();
          expect(loaded.highEnergyProgressEnabled, fallback);
          expect(loaded.autoPlay, isFalse);
        }
        for (final chosen in [true, false]) {
          await scoped.save(
            (await scoped.load()).copyWith(highEnergyProgressEnabled: chosen),
          );
          expect((await scoped.load()).highEnergyProgressEnabled, chosen);
        }
      }
    },
  );
  test(
    'mobile defaults start equal and migrate independently of Wi-Fi',
    () async {
      final defaults = await repository.load();
      expect(defaults.directedTrafficEnabled, isFalse);
      expect(defaults.preferredMobileQuality, defaults.preferredQuality);
      expect(defaults.preferredMobileLiveQuality, defaults.wifiLiveQuality);
      for (final live in [-1, 0, 250, 10000]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 86,
            'preferredQuality': 120,
            'preferredLiveQuality': live,
          }),
        );
        final old = await repository.load();
        expect(old.directedTrafficEnabled, isFalse);
        expect(old.preferredMobileQuality, 120);
        expect(old.preferredMobileLiveQuality, live == -1 ? 10000 : live);
        await repository.save(
          old.copyWith(
            directedTrafficEnabled: true,
            preferredMobileQuality: 32,
            preferredMobileLiveQuality: 0,
            preferredLiveQuality: 400,
          ),
        );
        final saved = await repository.load();
        expect(saved.preferredQuality, 120);
        expect(saved.directedTrafficEnabled, isTrue);
        expect(saved.preferredMobileQuality, 32);
        expect(saved.wifiLiveQuality, 400);
        expect(saved.preferredMobileLiveQuality, 0);
      }
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 87,
          'preferredQuality': 64,
          'preferredLiveQuality': 150,
          'directedTrafficEnabled': 'true',
          'preferredMobileQuality': 999,
          'preferredMobileLiveQuality': -1,
        }),
      );
      final invalid = await repository.load();
      expect(invalid.directedTrafficEnabled, isFalse);
      expect(invalid.preferredMobileQuality, 80);
      expect(invalid.preferredMobileLiveQuality, 10000);
      expect(invalid.preferredQuality, 64);
      expect(invalid.preferredLiveQuality, 150);
    },
  );

  test(
    'live quality migrates independently and survives save and reload',
    () async {
      expect(
        (await repository.load()).preferredLiveQuality,
        AppSettings.networkLiveQuality,
      );
      for (final invalid in [null, '250', true, -2, 112, 99999, 250.5]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 18,
            'preferredQuality': 64,
            'preferredLiveQuality': ?invalid,
          }),
        );
        final loaded = await repository.load();
        expect(loaded.preferredLiveQuality, AppSettings.networkLiveQuality);
        expect(loaded.preferredQuality, 64);
      }
      for (final quality in AppSettings.liveQualityOptions.keys) {
        await repository.save(
          AppSettings(preferredLiveQuality: quality, preferredQuality: 120),
        );
        final loaded = await repository.load();
        expect(loaded.preferredLiveQuality, quality);
        expect(loaded.preferredQuality, 120);
        final snapshot = jsonDecode(
          (await database.readSetting('preferences.v1')) ?? '{}',
        ) as Map<String, Object?>;
        expect(snapshot['schemaVersion'], greaterThanOrEqualTo(28));
        expect(snapshot['preferredLiveQuality'], quality);
      }
      expect(database.schemaVersion, 4);
    },
  );
  test(
    'normalization migrates off and each mode survives save and reload',
    () async {
      expect(
        (await repository.load()).audioNormalization,
        AudioNormalizationMode.off,
      );
      for (final old in [null, 'future', 2, true]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 17,
            'audioNormalization': old,
            'defaultVolume': 35.5,
          }),
        );
        final settings = await repository.load();
        expect(settings.audioNormalization, AudioNormalizationMode.off);
        expect(settings.defaultVolume, 35.5);
      }
      for (final mode in AudioNormalizationMode.values) {
        await repository.save(
          AppSettings(audioNormalization: mode)
              .copyWith(defaultVolume: 30)
              .normalized(),
        );
        final loaded = await repository.load();
        expect(loaded.audioNormalization, mode);
        expect(loaded.defaultVolume, 30);
      }
      expect(database.schemaVersion, 4);
    },
  );
  test(
    'continuous playback migrates off and survives save and reload',
    () async {
      expect((await repository.load()).continuousPlayback, isFalse);
      for (final old in [null, 1, 'true']) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 16,
            'continuousPlayback': old,
            'autoPlay': false,
          }),
        );
        final settings = await repository.load();
        expect(settings.continuousPlayback, isFalse);
        expect(settings.autoPlay, isFalse);
      }
      for (final enabled in [true, false]) {
        final settings = AppSettings(
          autoPlay: false,
          continuousPlayback: enabled,
        );
        await repository.save(
          settings.copyWith(defaultVolume: 50).normalized(),
        );
        final loaded = await repository.load();
        expect(loaded.continuousPlayback, enabled);
        expect(loaded.autoPlay, isFalse);
      }
    },
  );
  for (final defaultAction in PlayerDoubleTapAction.values) {
    test(
      'player double tap falls back to $defaultAction until saved',
      () async {
        repository = SqliteSettingsRepository(
          database,
          defaultPlayerDoubleTapAction: defaultAction,
        );
        expect((await repository.load()).playerDoubleTapAction, defaultAction);
        for (final oldValue in [null, 'future', 42, true]) {
          await database.writeSetting(
            'preferences.v1',
            jsonEncode({
              'schemaVersion': 82,
              'playerControlsMode': 'dynamic',
              'playerDoubleTapAction': ?oldValue,
            }),
          );
          final loaded = await repository.load();
          expect(loaded.playerDoubleTapAction, defaultAction);
          expect(loaded.playerControlsMode, PlayerControlsMode.dynamic);
        }
        for (final action in PlayerDoubleTapAction.values) {
          final settings = (await repository.load()).copyWith(
            playerDoubleTapAction: action,
          );
          await repository.save(settings.copyWith(autoPlay: false));
          final saved = await repository.load();
          expect(saved.playerDoubleTapAction, action);
          expect(saved.playerControlsMode, PlayerControlsMode.dynamic);
          expect(saved.autoPlay, isFalse);
          final snapshot = jsonDecode(
            (await database.readSetting('preferences.v1'))!,
          ) as Map<String, Object?>;
          expect(snapshot['schemaVersion'], expectedSettingsSnapshotVersion);
          expect(snapshot['playerDoubleTapAction'], action.name);
        }
        expect(database.schemaVersion, 4);
      },
    );
  }
  for (final defaultMode in PlayerControlsMode.values) {
    test(
      'player controls default to $defaultMode and saved modes survive reload',
      () async {
        repository = SqliteSettingsRepository(
          database,
          defaultPlayerControlsMode: defaultMode,
        );
        expect((await repository.load()).playerControlsMode, defaultMode);
        for (final oldValue in [null, 'future', 42, true]) {
          await database.writeSetting(
            'preferences.v1',
            jsonEncode({
              'schemaVersion': 15,
              'theme': 'dark',
              'autoPlay': false,
              'playerControlsMode': ?oldValue,
            }),
          );
          final loaded = await repository.load();
          expect(loaded.playerControlsMode, defaultMode);
          expect(loaded.theme, AppThemePreference.dark);
          expect(loaded.autoPlay, isFalse);
        }
        for (final mode in PlayerControlsMode.values) {
          await repository.save(
            AppSettings(playerControlsMode: mode, autoPlay: false),
          );
          final loaded = await repository.load();
          expect(loaded.playerControlsMode, mode);
          expect(loaded.autoPlay, isFalse);
          final snapshot = jsonDecode(
            (await database.readSetting('preferences.v1')) ?? '{}',
          ) as Map<String, Object?>;
          expect(snapshot['schemaVersion'], greaterThanOrEqualTo(28));
          expect(snapshot['playerControlsMode'], mode.name);
        }
        expect(database.schemaVersion, 4);
      },
    );
  }
  test(
    'CDN migrates to automatic and every preference survives reload',
    () async {
      for (final oldValue in [null, 'future', 7]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 13,
            'theme': 'dark',
            'mediaCdn': ?oldValue,
          }),
        );
        final settings = await repository.load();
        expect(settings.mediaCdn, MediaCdnPreference.automatic);
        expect(settings.theme, AppThemePreference.dark);
      }
      for (final preference in MediaCdnPreference.values) {
        await repository.save(
          AppSettings(mediaCdn: preference, theme: AppThemePreference.dark),
        );
        final reloaded = await repository.load();
        expect(reloaded.mediaCdn, preference);
        expect(reloaded.copyWith(cacheImages: false).mediaCdn, preference);
        expect(reloaded.theme, AppThemePreference.dark);
      }
      expect(database.schemaVersion, 4);
    },
  );
  test('empty settings default to single page', () async {
    expect(
      (await repository.load()).navigationMode,
      WorkspaceNavigationMode.singlePage,
    );
    for (final mode in WorkspaceNavigationMode.values) {
      final settings = await SqliteSettingsRepository(
        database,
        defaultNavigationMode: mode,
      ).load();
      expect(settings.navigationMode, mode);
    }
  });
  for (final fallback in WorkspaceNavigationMode.values) {
    test('saved singlePage survives with $fallback default', () async {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 21,
          'navigationMode': 'singlePage',
          'theme': 'dark',
          'autoPlay': false,
          'defaultVolume': 37,
          'allowConcurrentPlayback': true,
        }),
      );
      final platformRepository = SqliteSettingsRepository(
        database,
        defaultNavigationMode: fallback,
      );
      final loaded = await platformRepository.load();
      expect(loaded.navigationMode, WorkspaceNavigationMode.singlePage);
      expect(loaded.theme, AppThemePreference.dark);
      expect(loaded.autoPlay, isFalse);
      expect(loaded.defaultVolume, 37);
      expect(loaded.allowConcurrentPlayback, isTrue);
      expect(loaded.concurrentPlaybackEnabled, isFalse);
      await platformRepository.save(loaded);
      final snapshot = jsonDecode(
        (await database.readSetting('preferences.v1')) ?? '{}',
      ) as Map<String, Object?>;
      expect(snapshot['schemaVersion'], greaterThanOrEqualTo(28));
      expect(snapshot['navigationMode'], 'singlePage');
      expect(
        (await platformRepository.load()).navigationMode,
        WorkspaceNavigationMode.singlePage,
      );
      expect(database.schemaVersion, 4);
    });
  }
  for (final mode in WorkspaceNavigationMode.values) {
    test(
      'missing, automatic and invalid navigation values migrate to $mode',
      () async {
        final platformRepository = SqliteSettingsRepository(
          database,
          defaultNavigationMode: mode,
        );
        for (final oldMode in [null, 'automatic', 'unknown', 42]) {
          await database.writeSetting(
            'preferences.v1',
            jsonEncode({
              'schemaVersion': 11,
              'navigationMode': ?oldMode,
              'theme': 'dark',
            }),
          );
          final loaded = await platformRepository.load();
          expect(loaded.navigationMode, mode);
          expect(loaded.theme, AppThemePreference.dark);
          await platformRepository.save(loaded);
          final snapshot = jsonDecode(
            (await database.readSetting('preferences.v1')) ?? '{}',
          ) as Map<String, Object?>;
          expect(snapshot['schemaVersion'], greaterThanOrEqualTo(28));
          expect(snapshot['navigationMode'], mode.name);
        }
        for (final selected in WorkspaceNavigationMode.values) {
          await platformRepository.save(AppSettings(navigationMode: selected));
          final loaded = await SqliteSettingsRepository(
            database,
            defaultNavigationMode: mode,
          ).load();
          expect(loaded.navigationMode, selected);
        }
      },
    );
  }
  test(
    'legacy snapshot retains preferences and supplies new defaults',
    () async {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'theme': 'dark',
          'danmakuEnabled': false,
          'danmakuOpacity': .7,
          'danmakuFontScale': 1.2,
        }),
      );
      final settings = await repository.load();
      expect(settings.theme, AppThemePreference.dark);
      expect(settings.navigationMode, WorkspaceNavigationMode.singlePage);
      expect(settings.font, AppFontPreference.douyinSans);
      expect(settings.cacheImages, isTrue);
      expect(settings.danmakuEnabled, isFalse);
      expect(settings.danmakuOpacity, .7);
      expect(settings.danmakuFontScale, 1.2);
      expect(settings.danmakuFont, DanmakuFontPreference.douyinSans);
      expect(settings.danmakuFontFamily, 'Douyin Sans');
      expect(settings.danmakuTopMargin, 0);
      expect(settings.danmakuLineSpacing, 5);
      expect(settings.autoPlay, isTrue);
      expect(settings.resumePlayback, isTrue);
      expect(settings.showCollapsedProgress, isTrue);
      expect(settings.preferredQuality, 80);
      expect(settings.preferredVideoCodec, VideoCodecPreference.h264);
      expect(settings.videoDecoding, VideoDecodingPreference.automatic);
      expect(settings.sponsorBlockMode, SponsorBlockMode.manual);
      expect(
        settings.sponsorBlockCategories,
        AppSettings.supportedSponsorCategories,
      );
      await repository.save(settings);
      final snapshot = jsonDecode(
        (await database.readSetting('preferences.v1')) ?? '{}',
      ) as Map<String, Object?>;
      expect(snapshot['schemaVersion'], greaterThanOrEqualTo(28));
      expect(snapshot['theme'], 'dark');
      expect(database.schemaVersion, 4);
    },
  );
  test('saved modes survive and unknown modes use single page', () async {
    for (final mode in WorkspaceNavigationMode.values) {
      await repository.save(
        AppSettings(navigationMode: mode, theme: AppThemePreference.dark),
      );
      final reloaded = await repository.load();
      expect(reloaded.navigationMode, mode);
      expect(reloaded.copyWith(cacheImages: false).navigationMode, mode);
    }
    await database.writeSetting(
      'preferences.v1',
      jsonEncode({'navigationMode': 'unknown', 'theme': 'dark'}),
    );
    final reloaded = await repository.load();
    expect(reloaded.navigationMode, WorkspaceNavigationMode.singlePage);
    expect(reloaded.theme, AppThemePreference.dark);
  });
  test('playback tab limit defaults old or invalid values and survives mode changes', () async {
    for (final value in [null, '8', 2.5, 0, -1, 65, 1, 24, 64]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 74,
          'playbackTabLimit': ?value,
          'allowConcurrentPlayback': true,
        }),
      );
      final loaded = await repository.load();
      final expected = value is int && value >= 0 && value <= 64 ? value : 16;
      expect(loaded.playbackTabLimit, expected);
      expect(loaded.allowConcurrentPlayback, isTrue);
      await repository.save(
        loaded.copyWith(navigationMode: WorkspaceNavigationMode.multipleTabs),
      );
      expect((await repository.load()).playbackTabLimit, expected);
      final snapshot = jsonDecode(
        (await database.readSetting('preferences.v1'))!,
      );
      expect(snapshot['schemaVersion'], expectedSettingsSnapshotVersion);
      expect(snapshot['playbackTabLimit'], expected);
    }
  });
  test('concurrent playback migrates with compatible defaults and retains its preference', () async {
    expect((await repository.load()).allowConcurrentPlayback, isFalse);
    for (final oldValue in [null, 'false', 0, false, true]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 12,
          'navigationMode': 'singlePage',
          'theme': 'dark',
          'allowConcurrentPlayback': ?oldValue,
        }),
      );
      final loaded = await repository.load();
      final allowed = oldValue is bool ? oldValue : false;
      expect(loaded.allowConcurrentPlayback, allowed);
      expect(loaded.concurrentPlaybackEnabled, isFalse);
      expect(loaded.theme, AppThemePreference.dark);
      await repository.save(loaded);
      final snapshot = jsonDecode(
        (await database.readSetting('preferences.v1')) ?? '{}',
      ) as Map<String, Object?>;
      expect(snapshot['schemaVersion'], greaterThanOrEqualTo(28));
      expect(snapshot['allowConcurrentPlayback'], allowed);
      expect(snapshot['navigationMode'], 'singlePage');
      final reloaded = await repository.load();
      expect(reloaded.allowConcurrentPlayback, allowed);
      expect(
        reloaded
            .copyWith(navigationMode: WorkspaceNavigationMode.multipleTabs)
            .concurrentPlaybackEnabled,
        allowed,
      );
      expect(database.schemaVersion, 4);
    }
  });
  test(
    'migrates bundled fonts together and retains one notice across restarts',
    () async {
      for (final version in [null, 61, 62, 104]) {
        final legacy = {
          'schemaVersion': ?version,
          'font': 'harmonyOsSans',
          'danmakuFont': 'harmonyOsSans',
          'subtitleFont': 'harmonyOsSans',
          'systemFontFamily': 'Microsoft YaHei',
          'theme': 'dark',
          'extra': {'value': 42},
        };
        await database.writeSetting('preferences.v1', jsonEncode(legacy));

        final migrated = await repository.load();
        expect(migrated.font, AppFontPreference.douyinSans);
        expect(migrated.danmakuFont, DanmakuFontPreference.douyinSans);
        expect(migrated.subtitleFont, SubtitleFontPreference.douyinSans);
        expect(migrated.theme, AppThemePreference.dark);
        expect(migrated.systemFontFamily, 'Microsoft YaHei');
        expect(jsonDecode((await database.readSetting('preferences.v1'))!), {
          ...legacy,
          'schemaVersion': expectedSettingsSnapshotVersion,
          'font': 'douyinSans',
          'danmakuFont': 'douyinSans',
          'subtitleFont': 'douyinSans',
        });

        final restarted = SqliteSettingsRepository(database);
        expect((await restarted.load()).font, AppFontPreference.douyinSans);
        expect(
          await restarted.pendingFontMigration(),
          MigratedFont.values.toSet(),
        );
        await restarted.markFontMigrationShown();
        expect(
          (await repository.load()).danmakuFont,
          DanmakuFontPreference.douyinSans,
        );
        expect(await repository.pendingFontMigration(), isEmpty);
        await restarted.save(migrated.copyWith(font: AppFontPreference.system));
        expect((await repository.load()).font, AppFontPreference.system);
        expect(await repository.pendingFontMigration(), isEmpty);
        expect(database.schemaVersion, 4);
      }
    },
  );

  test(
    'only the removed bundled option changes and triggers a notice',
    () async {
      const fields = {
        'font': MigratedFont.interface,
        'danmakuFont': MigratedFont.danmaku,
        'subtitleFont': MigratedFont.subtitle,
      };
      for (final field in fields.entries) {
        final original = {
          'schemaVersion': 104,
          'font': 'installed',
          'systemFontFamily': 'HarmonyOS Sans',
          'danmakuFont': 'system',
          'subtitleFont': 'interface',
        };
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({...original, field.key: 'harmonyOsSans'}),
        );
        final loaded = await repository.load();
        expect(await repository.pendingFontMigration(), {field.value});
        expect(jsonDecode((await database.readSetting('preferences.v1'))!), {
          ...original,
          'schemaVersion': expectedSettingsSnapshotVersion,
          field.key: 'douyinSans',
        });
        if (field.value != MigratedFont.interface) {
          expect(loaded.fontFamily, 'HarmonyOS Sans');
        }
        await repository.markFontMigrationShown();
      }
    },
  );

  test(
    'fresh installs and unrelated fonts never queue a migration notice',
    () async {
      await repository.load();
      expect(await repository.pendingFontMigration(), isEmpty);
      for (final font in [
        null,
        'invalid',
        'system',
        'installed',
        'douyinSans',
      ]) {
        final snapshot = jsonEncode({
          'schemaVersion': 61,
          'font': ?font,
          'systemFontFamily': 'Microsoft YaHei',
          'danmakuFont': 'installed',
          'subtitleFont': 'system',
        });
        await database.writeSetting('preferences.v1', snapshot);
        final loaded = await repository.load();
        expect(loaded.font, switch (font) {
          'system' => AppFontPreference.system,
          'installed' => AppFontPreference.installed,
          _ => AppFontPreference.douyinSans,
        });
        expect(loaded.systemFontFamily, 'Microsoft YaHei');
        expect(await database.readSetting('preferences.v1'), snapshot);
        expect(await repository.pendingFontMigration(), isEmpty);
      }
    },
  );

  test(
    'interface and danmaku font choices survive reload independently',
    () async {
      for (final (font, family) in [
        (AppFontPreference.douyinSans, 'Douyin Sans'),
        (AppFontPreference.system, null),
        (AppFontPreference.installed, 'Microsoft YaHei'),
      ]) {
        final installed = font == AppFontPreference.installed;
        await repository.save(
          AppSettings(
            font: font,
            systemFontFamily: 'Microsoft YaHei',
            danmakuFont: installed
                ? DanmakuFontPreference.installed
                : DanmakuFontPreference.douyinSans,
            danmakuSystemFontFamily: 'Segoe UI',
          ),
        );
        final loaded = await repository.load();
        expect(loaded.font, font);
        expect(loaded.fontFamily, family);
        expect(
          loaded.danmakuFontFamily,
          installed ? 'Segoe UI' : 'Douyin Sans',
        );
        expect(
          loaded.copyWith(font: AppFontPreference.system).fontFamily,
          isNull,
        );
        await repository.save(
          loaded.copyWith(danmakuFont: DanmakuFontPreference.system),
        );
        final systemFont = await repository.load();
        expect(systemFont.danmakuFont, DanmakuFontPreference.system);
        expect(systemFont.danmakuFontFamily, isNull);
      }
    },
  );
  test(
    'removed bundled font falls back without losing other preferences',
    () async {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 16,
          'font': 'alibabaPuHuiTi',
          'danmakuFont': 'alibabaPuHuiTi',
          'systemFontFamily': 'Microsoft YaHei',
          'danmakuSystemFontFamily': 'Segoe UI',
          'theme': 'dark',
          'autoPlay': false,
          'defaultVolume': 35,
        }),
      );
      final loaded = await repository.load();
      expect(loaded.font, AppFontPreference.douyinSans);
      expect(loaded.fontFamily, 'Douyin Sans');
      expect(loaded.danmakuFont, DanmakuFontPreference.douyinSans);
      expect(loaded.danmakuFontFamily, 'Douyin Sans');
      expect(loaded.systemFontFamily, 'Microsoft YaHei');
      expect(loaded.danmakuSystemFontFamily, 'Segoe UI');
      expect(loaded.theme, AppThemePreference.dark);
      expect(loaded.autoPlay, isFalse);
      expect(loaded.defaultVolume, 35);
      await repository.save(loaded);
      final snapshot = jsonDecode(
        (await database.readSetting('preferences.v1')) ?? '{}',
      ) as Map<String, Object?>;
      expect(snapshot['font'], 'douyinSans');
      expect(snapshot['danmakuFont'], 'douyinSans');
      final reloaded = await repository.load();
      expect(reloaded.font, loaded.font);
      expect(reloaded.danmakuFont, loaded.danmakuFont);
      expect(reloaded.theme, loaded.theme);
      expect(reloaded.autoPlay, loaded.autoPlay);
      expect(database.schemaVersion, 4);
    },
  );
  test('invalid installed family fields fall back without losing other preferences', () async {
    await database.writeSetting(
      'preferences.v1',
      jsonEncode({
        'schemaVersion': 9,
        'font': 'installed',
        'systemFontFamily': 123,
        'danmakuFont': 'installed',
        'danmakuSystemFontFamily': 'bad\u0000name',
        'theme': 'dark',
      }),
    );
    final loaded = await repository.load();
    expect(loaded.fontFamily, isNull);
    expect(loaded.danmakuFontFamily, isNull);
    expect(loaded.theme, AppThemePreference.dark);
  });
  test('subtitle font choices persist independently of other fonts', () async {
    final settings = AppSettings(
      font: AppFontPreference.installed,
      systemFontFamily: 'Microsoft YaHei',
      danmakuFont: DanmakuFontPreference.installed,
      danmakuSystemFontFamily: 'Arial',
    );
    for (final (font, family) in [
      (SubtitleFontPreference.interface, null),
      (SubtitleFontPreference.system, null),
      (SubtitleFontPreference.douyinSans, 'Douyin Sans'),
      (SubtitleFontPreference.installed, 'Segoe UI'),
    ]) {
      await repository.save(
        settings.copyWith(
          subtitleFont: font,
          subtitleSystemFontFamily: ' Segoe UI ',
        ),
      );
      final loaded = await SqliteSettingsRepository(database).load();
      expect(loaded.subtitleFont, font);
      expect(loaded.subtitleFontFamily, family);
      expect(loaded.subtitleSystemFontFamily, 'Segoe UI');
      expect(loaded.fontFamily, 'Microsoft YaHei');
      expect(loaded.danmakuFontFamily, 'Arial');
    }
  });
  test(
    'missing and malformed subtitle font settings follow the interface',
    () async {
      expect(
        (await repository.load()).subtitleFont,
        SubtitleFontPreference.interface,
      );
      for (final fields in <Map<String, Object?>>[
        {},
        {'subtitleFont': 'future'},
        {'subtitleFont': false},
        {'subtitleFont': 'installed'},
        {'subtitleFont': 'installed', 'subtitleSystemFontFamily': 123},
        {
          'subtitleFont': 'installed',
          'subtitleSystemFontFamily': 'bad\u0000name',
        },
      ]) {
        final snapshot = jsonEncode({
          'schemaVersion': 65,
          'font': 'system',
          'subtitleFontScale': 1.25,
          ...fields,
        });
        await database.writeSetting('preferences.v1', snapshot);
        final loaded = await repository.load();
        expect(loaded.subtitleFont, SubtitleFontPreference.interface);
        expect(loaded.font, AppFontPreference.system);
        expect(loaded.subtitleFontScale, 1.25);
        expect(await database.readSetting('preferences.v1'), snapshot);
      }
    },
  );
  test('featured auto advance is opt-in and independent of autoplay', () async {
    expect((await repository.load()).featuredAutoAdvance, isFalse);
    for (final fields in <Map<String, Object?>>[
      {'schemaVersion': 85},
      {'schemaVersion': 86, 'featuredAutoAdvance': 'invalid'},
    ]) {
      await database.writeSetting('preferences.v1', jsonEncode(fields));
      final legacy = await repository.load();
      expect(legacy.featuredAutoAdvance, isFalse);
      await repository.save(
        legacy.copyWith(featuredAutoAdvance: true, featuredAutoPlay: false),
      );
      final saved = await SqliteSettingsRepository(database).load();
      expect(saved.featuredAutoAdvance, isTrue);
      expect(saved.featuredAutoPlay, isFalse);
      expect(saved.playbackMode, legacy.playbackMode);
      await repository.save(saved.copyWith(featuredAutoAdvance: false));
      expect((await repository.load()).featuredAutoAdvance, isFalse);
    }
  });

  test('featured autoplay defaults on and persists independently', () async {
    expect((await repository.load()).featuredAutoPlay, isTrue);
    for (final fields in <Map<String, Object?>>[
      {},
      {'featuredAutoPlay': 'invalid'},
    ]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({'schemaVersion': 67, 'autoPlay': false, ...fields}),
      );
      final legacy = await repository.load();
      expect(legacy.autoPlay, isFalse);
      expect(legacy.featuredAutoPlay, isTrue);

      await repository.save(legacy.copyWith(featuredAutoPlay: false));
      final restarted = SqliteSettingsRepository(database);
      final saved = await restarted.load();
      expect(saved.autoPlay, isFalse);
      expect(saved.featuredAutoPlay, isFalse);

      await restarted.save(saved.copyWith(autoPlay: true));
      final regularOnly = await repository.load();
      expect(regularOnly.autoPlay, isTrue);
      expect(regularOnly.featuredAutoPlay, isFalse);
    }
  });

  test(
    'featured overlay mode preserves legacy visibility and round trips',
    () async {
      expect(
        (await repository.load()).featuredOverlayMode,
        FeaturedOverlayMode.shown,
      );
      for (final invalid in [null, 'unknown', false, 1]) {
        await database.writeSetting(
          'preferences.v1',
          jsonEncode({
            'schemaVersion': 106,
            'featuredOverlayMode': ?invalid,
            'featuredOverlayBackgroundOpacity': 0,
            'playerControlsMode': 'dynamic',
          }),
        );
        final legacy = await repository.load();
        expect(legacy.featuredOverlayMode, FeaturedOverlayMode.shown);
        expect(legacy.featuredOverlayBackgroundOpacity, 0);
        expect(legacy.playerControlsMode, PlayerControlsMode.dynamic);
      }
      for (final mode in FeaturedOverlayMode.values) {
        final settings = await repository.load();
        await repository.save(settings.copyWith(featuredOverlayMode: mode));
        final saved = await SqliteSettingsRepository(database).load();
        expect(saved.featuredOverlayMode, mode);
        expect(saved.featuredOverlayBackgroundOpacity, 0);
        expect(saved.playerControlsMode, PlayerControlsMode.dynamic);
      }
    },
  );

  test('featured overlay opacity defaults and stays within 0–100', () async {
    for (final (fields, expected) in <(Map<String, Object?>, double)>[
      ({}, 54),
      ({'featuredOverlayBackgroundOpacity': '25'}, 54),
      ({'featuredOverlayBackgroundOpacity': -1}, 0),
      ({'featuredOverlayBackgroundOpacity': 101}, 100),
    ]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({'schemaVersion': 66, ...fields}),
      );
      expect(
        (await repository.load()).featuredOverlayBackgroundOpacity,
        expected,
      );
    }
    for (final opacity in [0.0, 35.0, 100.0]) {
      await repository.save(
        AppSettings(featuredOverlayBackgroundOpacity: opacity),
      );
      final restarted = SqliteSettingsRepository(database);
      expect(
        (await restarted.load()).featuredOverlayBackgroundOpacity,
        opacity,
      );
    }
  });

  test('all configurable fields survive a repository reload', () async {
    final settings = AppSettings(
      shortcuts: const ShortcutSettings.defaults()
          .withKeys(ShortcutAction.playPause, ['Ctrl+K'])
          .withKeys(ShortcutAction.closeTab, ['Ctrl+W', 'MouseBack'])
          .withActionEnabled(ShortcutAction.fullscreen, false)
          .withPlayback(seekSeconds: 8, holdRate: 2),
      theme: AppThemePreference.light,
      allowConcurrentPlayback: false,
      font: AppFontPreference.system,
      cacheImages: false,
      autoPlay: false,
      resumePlayback: false,
      showCollapsedProgress: false,
      preferredQuality: 120,
      preferredVideoCodec: VideoCodecPreference.av1,
      videoDecoding: VideoDecodingPreference.software,
      defaultPlaybackRate: 1.5,
      defaultVolume: 35,
      danmakuEnabled: false,
      danmakuOpacity: .6,
      danmakuFontScale: .2,
      danmakuArea: .5,
      danmakuTopMargin: 48,
      danmakuLineSpacing: 80,
      danmakuSpeed: 1.5,
      danmakuFont: DanmakuFontPreference.douyinSans,
      danmakuBold: true,
      danmakuStyle: DanmakuStylePreference.stroke,
      danmakuInteractionEnabled: true,
      danmakuMergeDuplicates: true,
      danmakuBlockColored: true,
      danmakuMinimumWeight: 5,
      danmakuOffset: const Duration(milliseconds: -1500),
      danmakuMaxPerSecond: 5,
      danmakuMaxOnScreen: 12,
      danmakuScrollEnabled: false,
      danmakuTopEnabled: false,
      danmakuBottomEnabled: false,
      danmakuBlockedWords: ['测试', 'spoiler'],
      subtitlePreference: SubtitlePreference.allowAiWhenMuted,
      subtitleFontScale: 1.2,
      subtitleBackgroundOpacity: .7,
      subtitleBottomPadding: 240,
      sponsorBlockMode: SponsorBlockMode.automatic,
      sponsorBlockCategories: ['intro', 'sponsor'],
    );
    await repository.save(settings);
    final first = await database.readSetting('preferences.v1');
    final reloaded = await SqliteSettingsRepository(database).load();
    await repository.save(reloaded);
    expect(await database.readSetting('preferences.v1'), first);
    expect(reloaded.defaultVolume, 35);
    expect(reloaded.subtitleBottomPadding, 240);
    expect(reloaded.subtitlePreference, SubtitlePreference.allowAiWhenMuted);
    expect(reloaded.danmakuFontScale, .2);
    expect(reloaded.allowConcurrentPlayback, isFalse);
    expect(reloaded.danmakuTopMargin, 48);
    expect(reloaded.danmakuLineSpacing, 80);
    expect(reloaded.danmakuFont, DanmakuFontPreference.douyinSans);
    expect(reloaded.danmakuBold, isTrue);
    expect(reloaded.danmakuStyle, DanmakuStylePreference.stroke);
    expect(reloaded.danmakuInteractionEnabled, isTrue);
    expect(reloaded.danmakuMergeDuplicates, isTrue);
    expect(reloaded.danmakuBlockColored, isTrue);
    expect(reloaded.danmakuMinimumWeight, 5);
    expect(reloaded.danmakuOffset, const Duration(milliseconds: -1500));
    expect(reloaded.danmakuMaxOnScreen, 12);
    expect(reloaded.preferredVideoCodec, VideoCodecPreference.av1);
    expect(reloaded.videoDecoding, VideoDecodingPreference.software);
    expect(reloaded.font, AppFontPreference.system);
    expect(reloaded.cacheImages, isFalse);
    expect(reloaded.showCollapsedProgress, isFalse);
    expect(reloaded.shortcuts.actionFor('Ctrl+K'), ShortcutAction.playPause);
    expect(reloaded.shortcuts.actionFor('MouseBack'), ShortcutAction.closeTab);
    expect(reloaded.shortcuts.actionFor('F'), isNull);
    expect(reloaded.shortcuts.seekSeconds, 8);
    expect(reloaded.shortcuts.holdRate, 2);
    expect(reloaded.danmakuBlockedWords, ['测试', 'spoiler']);
    expect(
      () => reloaded.danmakuBlockedWords.add('mutate'),
      throwsUnsupportedError,
    );
    expect(
      () => reloaded.sponsorBlockCategories.clear(),
      throwsUnsupportedError,
    );
  });
  test('malformed field types and values normalize safely', () async {
    await database.writeSetting(
      'preferences.v1',
      jsonEncode({
        'theme': 'unknown',
        'font': 'unknown',
        'autoPlay': 'yes',
        'preferredQuality': 999,
        'preferredVideoCodec': 'future',
        'videoDecoding': 12,
        'defaultPlaybackRate': -2,
        'defaultVolume': 200,
        'danmakuArea': -1,
        'danmakuTopMargin': -4,
        'danmakuLineSpacing': 'wide',
        'danmakuMaxPerSecond': 0,
        'danmakuFont': 'unknown',
        'danmakuBold': 'yes',
        'danmakuStyle': 'unknown',
        'danmakuMinimumWeight': 15,
        'danmakuOffsetMs': -90000,
        'danmakuBlockedWords': [' x ', 'x', '', 7],
        'subtitleBottomPadding': 999,
        'sponsorBlockMode': 'future',
        'sponsorBlockCategories': ['intro', 'unknown', 'intro'],
      }),
    );
    final s = await repository.load();
    expect(s.theme, AppThemePreference.system);
    expect(s.font, AppFontPreference.douyinSans);
    expect(s.autoPlay, isTrue);
    expect(s.preferredQuality, 80);
    expect(s.preferredVideoCodec, VideoCodecPreference.h264);
    expect(s.videoDecoding, VideoDecodingPreference.automatic);
    expect(s.defaultPlaybackRate, .5);
    expect(s.defaultVolume, 100);
    expect(s.danmakuArea, .25);
    expect(s.danmakuTopMargin, 0);
    expect(s.danmakuLineSpacing, 5);
    expect(s.danmakuMaxPerSecond, 0);
    expect(s.danmakuFont, DanmakuFontPreference.douyinSans);
    expect(s.danmakuBold, isFalse);
    expect(s.danmakuStyle, DanmakuStylePreference.shadow);
    expect(s.danmakuMinimumWeight, 10);
    expect(s.danmakuOffset, const Duration(seconds: -60));
    expect(s.danmakuBlockedWords, ['x']);
    expect(s.subtitleBottomPadding, 240);
    expect(s.sponsorBlockMode, SponsorBlockMode.manual);
    expect(s.sponsorBlockCategories, ['intro']);
    final nonFinite = AppSettings(
      defaultVolume: double.nan,
      danmakuSpeed: double.infinity,
    ).normalized();
    expect(nonFinite.defaultVolume, 100);
    expect(nonFinite.danmakuSpeed, 1);
  });
  test('invalid snapshot is an error rather than an empty success', () async {
    await database.writeSetting('preferences.v1', '[]');
    await expectLater(repository.load(), throwsFormatException);
  });
  test(
    'version fourteen adds default line spacing and saves changes',
    () async {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 14,
          'danmakuLineSpacing': null,
          'danmakuArea': .5,
          'danmakuTopMargin': 40,
          'danmakuBlockedWords': ['spoiler'],
        }),
      );
      final settings = await repository.load();
      expect(settings.danmakuLineSpacing, 5);
      await repository.save(settings.copyWith(danmakuLineSpacing: 80));
      final reloaded = await SqliteSettingsRepository(database).load();
      expect(reloaded.danmakuLineSpacing, 80);
      expect(reloaded.danmakuTopMargin, 40);
      expect(reloaded.danmakuArea, .5);
      expect(reloaded.danmakuBlockedWords, ['spoiler']);
      await repository.save(reloaded.copyWith(danmakuLineSpacing: 0));
      expect((await repository.load()).danmakuLineSpacing, 0);
      await repository.save(reloaded.copyWith(danmakuLineSpacing: 5));
      expect((await repository.load()).danmakuLineSpacing, 5);
      expect(database.schemaVersion, 4);
    },
  );
  test(
    'version seven snapshot adds zero top margin without losing values',
    () async {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 7,
          'danmakuArea': .5,
          'defaultVolume': 35.5,
          'danmakuBlockedWords': ['spoiler'],
        }),
      );
      final settings = await repository.load();
      expect(settings.danmakuTopMargin, 0);
      await repository.save(settings.copyWith(danmakuTopMargin: 80));
      final reloaded = await repository.load();
      expect(reloaded.danmakuTopMargin, 80);
      expect(reloaded.danmakuArea, .5);
      expect(reloaded.defaultVolume, 35.5);
      expect(reloaded.danmakuBlockedWords, ['spoiler']);
      expect(database.schemaVersion, 4);
    },
  );
}
