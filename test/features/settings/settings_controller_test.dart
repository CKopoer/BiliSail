import 'dart:async';

import 'package:bilisail/features/settings/domain/shortcut_settings.dart';

import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Android interface settings', () {
    late _DeferredSettingsRepository repository;
    late ProviderContainer container;
    late SettingsController controller;
    AppSettings visible() =>
        container.read(settingsControllerProvider).requireValue;

    setUp(() async {
      repository = _DeferredSettingsRepository();
      container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      controller = container.read(settingsControllerProvider.notifier);
    });

    Future<void> complete(Future<void> write) async {
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await write;
    }

    Future<void> reject(Future<void> write) async {
      final assertion = expectLater(write, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      repository.failNext();
      await assertion;
    }

    test('changes apply immediately, normalize and reset', () async {
      final layout = controller.setAndroidInterfaceMode(
        AndroidInterfaceMode.television,
      );
      final resources = controller.setTvResourceMode(TvResourceMode.economy);
      final inset = controller.setTvSafeInsetPercent(10);
      expect(visible().androidInterfaceMode, AndroidInterfaceMode.television);
      expect(visible().tvResourceMode, TvResourceMode.economy);
      expect(visible().tvSafeInsetPercent, 10);
      await complete(layout);
      await complete(resources);
      await complete(inset);
      expect(
        repository.stored.androidInterfaceMode,
        AndroidInterfaceMode.television,
      );
      expect(repository.stored.tvResourceMode, TvResourceMode.economy);
      expect(repository.stored.tvSafeInsetPercent, 10);
      await complete(controller.setTvSafeInsetPercent(11));
      expect(repository.stored.tvSafeInsetPercent, 4);
      await complete(controller.setTvSafeInsetPercent(0));
      await reject(controller.resetToDefaults());
      expect(visible().androidInterfaceMode, AndroidInterfaceMode.television);
      expect(visible().tvSafeInsetPercent, 0);
      await complete(controller.resetToDefaults());
      expect(
        repository.stored.androidInterfaceMode,
        AndroidInterfaceMode.automatic,
      );
      expect(repository.stored.tvResourceMode, TvResourceMode.automatic);
      expect(repository.stored.tvSafeInsetPercent, 4);
    });

    test('only the latest failed switch restores the saved layout', () async {
      final first = controller.setAndroidInterfaceMode(
        AndroidInterfaceMode.television,
      );
      final second = controller.setAndroidInterfaceMode(
        AndroidInterfaceMode.standard,
      );
      await reject(first);
      expect(visible().androidInterfaceMode, AndroidInterfaceMode.standard);
      await complete(second);
      await reject(
        controller.setAndroidInterfaceMode(AndroidInterfaceMode.automatic),
      );
      expect(visible().androidInterfaceMode, AndroidInterfaceMode.standard);
      expect(
        repository.stored.androidInterfaceMode,
        AndroidInterfaceMode.standard,
      );
    });

    test('an unrelated queued save cannot revive a failed switch', () async {
      final first = controller.setAndroidInterfaceMode(
        AndroidInterfaceMode.television,
      );
      final theme = controller.setTheme(AppThemePreference.dark);
      await reject(first);
      expect(visible().androidInterfaceMode, AndroidInterfaceMode.automatic);
      expect(visible().theme, AppThemePreference.dark);
      await complete(theme);
      expect(
        repository.stored.androidInterfaceMode,
        AndroidInterfaceMode.automatic,
      );
      expect(repository.stored.theme, AppThemePreference.dark);
    });

    test('an older async edit preserves a newly selected interface', () async {
      final release = Completer<void>();
      final pending = controller.update((current) async {
        await release.future;
        return current.copyWith(theme: AppThemePreference.dark);
      });
      await complete(
        controller.setAndroidInterfaceMode(AndroidInterfaceMode.television),
      );
      release.complete();
      await complete(pending);
      expect(visible().androidInterfaceMode, AndroidInterfaceMode.television);
      expect(
        repository.stored.androidInterfaceMode,
        AndroidInterfaceMode.television,
      );
      expect(repository.stored.theme, AppThemePreference.dark);
    });
  });

  test(
    'failed enhancement save rolls back without changing other options',
    () async {
      final repository = _DeferredSettingsRepository();
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final save = controller.setSuperResolution(SuperResolution.efficiency);
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await save;
      final failed = expectLater(
        controller.setFrameInterpolation(true),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      repository.failNext();
      await failed;
      final current = container.read(settingsControllerProvider).requireValue;
      expect(current.superResolution, SuperResolution.efficiency);
      expect(current.frameInterpolation, isFalse);
      final reset = controller.resetToDefaults();
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await reset;
      expect(repository.stored.superResolution, SuperResolution.off);
    },
  );

  test(
    'official PGC auto skip saves, rolls back failed changes and resets',
    () async {
      final repository = _DeferredSettingsRepository();
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final save = controller.setAutoSkipPgcIntroOutro(true);
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await save;
      expect(repository.stored.autoSkipPgcIntroOutro, isTrue);
      final failed = controller.setAutoSkipPgcIntroOutro(false);
      final assertion = expectLater(failed, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      repository.failNext();
      await assertion;
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .autoSkipPgcIntroOutro,
        isTrue,
      );
      final reset = controller.resetToDefaults();
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await reset;
      expect(repository.stored.autoSkipPgcIntroOutro, isFalse);
    },
  );

  test(
    'sponsor button distance saves, reloads and rolls back a failed save',
    () async {
      final repository = _DeferredSettingsRepository();
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final save = controller.setSponsorBlockBottomPadding(180);
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await save;
      container.invalidate(settingsControllerProvider);
      expect(
        (await container.read(settingsControllerProvider.future))
            .sponsorBlockBottomPadding,
        180,
      );
      final failed = container
          .read(settingsControllerProvider.notifier)
          .setSponsorBlockBottomPadding(40);
      final assertion = expectLater(failed, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      repository.failNext();
      await assertion;
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .sponsorBlockBottomPadding,
        180,
      );
      expect(repository.stored.sponsorBlockBottomPadding, 180);
    },
  );
  test('global send style queues with other settings, rolls back failures and resets', () async {
    final repository = _DeferredSettingsRepository();
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    const chosen = (mode: 5, color: 0x123456, colorful: false);
    final style = controller.setDanmakuSendStyle(chosen);
    final theme = controller.setTheme(AppThemePreference.dark);
    await Future<void>.delayed(Duration.zero);
    repository.completeNext();
    await style;
    await Future<void>.delayed(Duration.zero);
    repository.completeNext();
    await theme;
    expect(repository.stored.danmakuSendStyle, chosen);
    expect(repository.stored.theme, AppThemePreference.dark);
    final failed = controller.setDanmakuSendStyle((
      mode: 4,
      color: 1,
      colorful: false,
    ));
    final assertion = expectLater(failed, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    repository.failNext();
    await assertion;
    expect(
      container.read(settingsControllerProvider).requireValue.danmakuSendStyle,
      chosen,
    );
    final reset = controller.resetToDefaults();
    await Future<void>.delayed(Duration.zero);
    repository.completeNext();
    await reset;
    expect(repository.stored.danmakuSendStyle, (
      mode: 1,
      color: 0xffffff,
      colorful: false,
    ));
  });

  test('failed reset restores saved settings and never activates default shortcuts', () async {
    final custom = const AppSettings.defaults().copyWith(
      theme: AppThemePreference.dark,
      shortcuts: const ShortcutSettings.defaults().withEnabled(false),
    );
    final repository = _DeferredSettingsRepository()..stored = custom;
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);

    final reset = controller.resetToDefaults();
    final assertion = expectLater(reset, throwsStateError);
    expect(
      container.read(settingsControllerProvider).requireValue.shortcuts.enabled,
      isFalse,
    );
    await Future<void>.delayed(Duration.zero);
    repository.failNext();
    await assertion;
    expect(
      container.read(settingsControllerProvider).requireValue,
      same(custom),
    );
    expect(repository.stored, same(custom));

    final retry = controller.resetToDefaults();
    await Future<void>.delayed(Duration.zero);
    repository.completeNext();
    await retry;
    expect(
      container.read(settingsControllerProvider).requireValue.theme,
      AppThemePreference.system,
    );
    expect(
      container.read(settingsControllerProvider).requireValue.shortcuts.enabled,
      isTrue,
    );
  });

  test(
    'reset overrides an earlier shortcut save and preserves later settings',
    () async {
      final repository = _DeferredSettingsRepository();
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final shortcut = controller.setShortcuts(
        const ShortcutSettings.defaults().withEnabled(false),
      );
      await Future<void>.delayed(Duration.zero);
      final reset = controller.resetToDefaults();
      final theme = controller.setTheme(AppThemePreference.dark);
      repository.completeNext();
      await shortcut;
      await Future<void>.delayed(Duration.zero);
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .shortcuts
            .enabled,
        isFalse,
      );
      repository.completeNext();
      await reset;
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .shortcuts
            .enabled,
        isTrue,
      );
      expect(
        container.read(settingsControllerProvider).requireValue.theme,
        AppThemePreference.dark,
      );
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await theme;
      expect(repository.stored.theme, AppThemePreference.dark);
      expect(
        repository.stored.shortcuts.toJson(),
        const ShortcutSettings.defaults().toJson(),
      );
    },
  );

  test(
    'appearance queued after reset cannot restore old shortcut bindings',
    () async {
      final repository = _DeferredSettingsRepository()
        ..stored = const AppSettings.defaults().copyWith(
          shortcuts: const ShortcutSettings.defaults().withEnabled(false),
        );
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final reset = controller.resetToDefaults();
      final theme = controller.setTheme(AppThemePreference.dark);
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await reset;
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await theme;
      expect(repository.stored.shortcuts.enabled, isTrue);
      expect(repository.stored.theme, AppThemePreference.dark);
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .shortcuts
            .enabled,
        isTrue,
      );
    },
  );

  test(
    'wheel damping updates live, queues saves and rolls back failures',
    () async {
      final repository = _DeferredSettingsRepository();
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final ratio = controller.setWheelDampingRatio(1.55);
      final theme = controller.setTheme(AppThemePreference.dark);
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .wheelDampingRatio,
        1.55,
      );
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await ratio;
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await theme;
      container.invalidate(settingsControllerProvider);
      final loaded = await container.read(settingsControllerProvider.future);
      expect(loaded.wheelDampingRatio, 1.55);
      expect(loaded.theme, AppThemePreference.dark);

      final failure = controller.setWheelDampingRatio(.5);
      final assertion = expectLater(failure, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      repository.failNext();
      await assertion;
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .wheelDampingRatio,
        1.55,
      );
    },
  );

  test(
    'wheel animation updates immediately, reloads and rolls back a failed save',
    () async {
      final repository = _DeferredSettingsRepository();
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final save = controller.setWheelScrollAnimation(
        WheelScrollAnimation.spring,
      );
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .wheelScrollAnimation,
        WheelScrollAnimation.spring,
      );
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await save;
      container.invalidate(settingsControllerProvider);
      expect(
        (await container.read(settingsControllerProvider.future))
            .wheelScrollAnimation,
        WheelScrollAnimation.spring,
      );
      final failure = container
          .read(settingsControllerProvider.notifier)
          .setWheelScrollAnimation(WheelScrollAnimation.chromium);
      final assertion = expectLater(failure, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      repository.failNext();
      await assertion;
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .wheelScrollAnimation,
        WheelScrollAnimation.spring,
      );
      expect(
        repository.stored.wheelScrollAnimation,
        WheelScrollAnimation.spring,
      );
    },
  );

  test(
    'wheel parameter saves queue, reload, roll back and reset independently',
    () async {
      final repository = _DeferredSettingsRepository()
        ..stored = AppSettings(
          wheelScrollAnimation: WheelScrollAnimation.multiplatform,
          wheelDampingRatio: .75,
        );
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      var controller = container.read(settingsControllerProvider.notifier);
      final writes = [
        controller.setChromiumScrollCurve(ChromiumScrollCurve.impulse),
        controller.setWheelScrollDistanceMultiplier(1.75),
        controller.setWheelScrollDurationMultiplier(2.5),
      ];
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .wheelScrollDistanceMultiplier,
        1.75,
      );
      for (final write in writes) {
        await Future<void>.delayed(Duration.zero);
        repository.completeNext();
        await write;
      }
      container.invalidate(settingsControllerProvider);
      var settings = await container.read(settingsControllerProvider.future);
      expect(settings.chromiumScrollCurve, ChromiumScrollCurve.impulse);
      expect(settings.wheelScrollDistanceMultiplier, 1.75);
      expect(settings.wheelScrollDurationMultiplier, 2.5);
      controller = container.read(settingsControllerProvider.notifier);
      final failure = controller.setWheelScrollDurationMultiplier(.5);
      final assertion = expectLater(failure, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      repository.failNext();
      await assertion;
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .wheelScrollDurationMultiplier,
        2.5,
      );
      final reset = controller.resetWheelScrollParameters();
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await reset;
      settings = repository.stored;
      expect(settings.chromiumScrollCurve, ChromiumScrollCurve.easeInOut);
      expect(settings.wheelScrollDistanceMultiplier, 1);
      expect(settings.wheelScrollDurationMultiplier, 1.3);
      expect(settings.wheelScrollAnimation, WheelScrollAnimation.multiplatform);
      expect(settings.wheelDampingRatio, .75);
    },
  );

  test('queued live and video quality changes persist independently', () async {
    final repository = _DeferredSettingsRepository();
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    final live = controller.setPreferredLiveQuality(0);
    final video = controller.setPreferredQuality(120);
    final visible = container.read(settingsControllerProvider).requireValue;
    expect(visible.preferredLiveQuality, 0);
    expect(visible.preferredQuality, 120);
    await Future<void>.delayed(Duration.zero);
    repository.completeNext();
    await live;
    await Future<void>.delayed(Duration.zero);
    repository.completeNext();
    await video;
    container.invalidate(settingsControllerProvider);
    final reloaded = await container.read(settingsControllerProvider.future);
    expect(reloaded.preferredLiveQuality, 0);
    expect(reloaded.preferredQuality, 120);
  });
  test(
    'shortcut configuration becomes active only after a successful save',
    () async {
      final repository = _DeferredSettingsRepository();
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final custom = const ShortcutSettings.defaults().withKeys(
        ShortcutAction.closeTab,
        ['MouseBack'],
      );
      final failed = controller.setShortcuts(custom);
      final assertion = expectLater(failed, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .shortcuts
            .keysFor(ShortcutAction.closeTab),
        ['Ctrl+W', 'MouseBack'],
      );
      repository.failNext();
      await assertion;
      final success = controller.setShortcuts(custom);
      await Future<void>.delayed(Duration.zero);
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .shortcuts
            .keysFor(ShortcutAction.closeTab),
        ['Ctrl+W', 'MouseBack'],
      );
      repository.completeNext();
      await success;
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .shortcuts
            .keysFor(ShortcutAction.closeTab),
        ['MouseBack'],
      );
    },
  );

  test(
    'queued appearance save retains newly committed shortcut configuration',
    () async {
      final repository = _DeferredSettingsRepository();
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final shortcut = controller.setShortcuts(
        const ShortcutSettings.defaults().withKeys(ShortcutAction.closeTab, [
          'MouseBack',
        ]),
      );
      await Future<void>.delayed(Duration.zero);
      final theme = controller.setTheme(AppThemePreference.dark);
      repository.completeNext();
      await shortcut;
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await theme;
      expect(repository.stored.shortcuts.keysFor(ShortcutAction.closeTab), [
        'MouseBack',
      ]);
      expect(repository.stored.theme, AppThemePreference.dark);
    },
  );
  test('rapid changes remain visible and save in order', () async {
    final repository = _DeferredSettingsRepository();
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);

    final first = controller.setTheme(AppThemePreference.dark);
    final second = controller.setDanmakuEnabled(false);
    expect(
      container.read(settingsControllerProvider).asData?.value.theme,
      AppThemePreference.dark,
    );
    expect(
      container.read(settingsControllerProvider).asData?.value.danmakuEnabled,
      isFalse,
    );

    await Future<void>.delayed(Duration.zero);
    expect(repository.writes.length, 1);
    repository.completeNext();
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(repository.writes.length, 2);
    repository.completeNext();
    await second;

    expect(repository.stored.theme, AppThemePreference.dark);
    expect(repository.stored.danmakuEnabled, isFalse);
  });

  test('a failed earlier write does not block a newer setting', () async {
    final repository = _DeferredSettingsRepository();
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);

    final first = controller.setTheme(AppThemePreference.dark);
    final second = controller.setDanmakuEnabled(false);
    await Future<void>.delayed(Duration.zero);
    repository.failNext();
    await expectLater(first, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    expect(repository.writes.length, 2);
    repository.completeNext();
    await second;

    expect(repository.stored.theme, AppThemePreference.dark);
    expect(repository.stored.danmakuEnabled, isFalse);
    expect(
      container.read(settingsControllerProvider).asData?.value.danmakuEnabled,
      isFalse,
    );
  });

  test('failed latest write restores the last saved settings', () async {
    final repository = _DeferredSettingsRepository();
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);

    final first = controller.setTheme(AppThemePreference.dark);
    await Future<void>.delayed(Duration.zero);
    repository.completeNext();
    await first;

    final second = controller.setDanmakuEnabled(false);
    await Future<void>.delayed(Duration.zero);
    repository.failNext();
    await expectLater(second, throwsStateError);

    final visible = container.read(settingsControllerProvider).asData?.value;
    expect(visible?.theme, AppThemePreference.dark);
    expect(visible?.danmakuEnabled, isTrue);
  });
  test(
    'public update normalizes composite player preferences and persists them',
    () async {
      final repository = _DeferredSettingsRepository();
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final write = controller.update(
        (current) => current.copyWith(
          defaultVolume: -10,
          danmakuBlockedWords: [' x ', 'x'],
          subtitlePreference: SubtitlePreference.skipAi,
          sponsorBlockMode: SponsorBlockMode.manual,
        ),
      );
      final visible = container.read(settingsControllerProvider).requireValue;
      expect(visible.defaultVolume, 0);
      expect(visible.danmakuBlockedWords, ['x']);
      expect(visible.subtitlesEnabled, isTrue);
      expect(visible.subtitlePreference, SubtitlePreference.skipAi);
      expect(visible.sponsorBlockMode, SponsorBlockMode.manual);
      await Future<void>.delayed(Duration.zero);
      repository.completeNext();
      await write;
      container.invalidate(settingsControllerProvider);
      final reloaded = await container.read(settingsControllerProvider.future);
      expect(reloaded.defaultVolume, 0);
      expect(reloaded.danmakuBlockedWords, ['x']);
      expect(reloaded.subtitlePreference, SubtitlePreference.skipAi);
      expect(reloaded.sponsorBlockMode, SponsorBlockMode.manual);
      final change = controller.setSubtitlePreference(SubtitlePreference.off);
      await Future<void>.delayed(Duration.zero);
      repository.failNext();
      await expectLater(change, throwsStateError);
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .subtitlePreference,
        SubtitlePreference.skipAi,
      );
    },
  );
}

final class _DeferredSettingsRepository implements SettingsRepository {
  AppSettings stored = const AppSettings.defaults();
  final writes = <AppSettings>[];
  final _completions = <Completer<void>>[];

  @override
  Future<AppSettings> load() async => stored;

  @override
  Future<void> save(AppSettings settings) {
    writes.add(settings);
    final completion = Completer<void>();
    _completions.add(completion);
    return completion.future.then((_) => stored = settings);
  }

  void completeNext() => _completions.removeAt(0).complete();
  void failNext() => _completions.removeAt(0).completeError(StateError('disk'));
}
