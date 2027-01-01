import 'package:bilisail/app/theme.dart';
import 'package:bilisail/domain/responsive_layout_settings.dart';
import 'package:bilisail/features/playback/presentation/player_settings_dialog.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:bilisail/shared/ui/android_audio_output_settings.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/app_transitions.dart';
import 'package:bilisail/shared/ui/settings_group.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/material_tooltip_finder.dart';
import '../../support/settings_choice.dart';

void main() {
  for (final player in [false, true]) {
    testWidgets(
      'mobile quality choices save independently and roll back (player: $player)',
      (tester) async {
        final repository = _SettingsRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
              networkQualitySupportedProvider.overrideWithValue(true),
            ],
            child: MaterialApp(
              builder: AppNoticeHost.builder,
              home: Scaffold(
                body: player
                    ? Builder(
                        builder: (context) => TextButton(
                          onPressed: () => showPlayerSettings(context),
                          child: const Text('播放配置'),
                        ),
                      )
                    : const SettingsScreen(category: SettingsCategory.quality),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (player) {
          await tester.tap(find.text('播放配置'));
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.text('视频默认清晰度'),
            120,
            scrollable: find
                .descendant(
                  of: find.byType(ListView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        }
        expect(find.text('Wi-Fi'), findsNWidgets(2));
        final mobile = find.text('移动数据');
        expect(mobile, findsNWidgets(2));
        Future<void> choose(Finder tile, String label) async {
          await Scrollable.ensureVisible(tester.element(tile), alignment: .5);
          await tester.pumpAndSettle();
          await tester.tap(tile);
          await tester.pumpAndSettle();
          await tester.tap(find.text(label).last);
          await tester.pumpAndSettle();
        }

        await choose(mobile.first, '720P');
        await choose(mobile.last, '自动');
        expect(repository.settings.preferredMobileQuality, 64);
        expect(repository.settings.preferredMobileLiveQuality, 0);
        expect(repository.settings.preferredQuality, 80);
        expect(repository.settings.wifiLiveQuality, 10000);

        final toggle = find.widgetWithText(SwitchListTile, 'B站定向流量支持');
        await Scrollable.ensureVisible(tester.element(toggle), alignment: .5);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.settings.directedTrafficEnabled, isTrue);
        repository.failSave = true;
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
        expect(repository.settings.directedTrafficEnabled, isTrue);
        await choose(mobile.last, '超清');
        expect(repository.settings.preferredMobileLiveQuality, 0);
        expect(find.text('设置保存失败，请重试'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('quick favorites save and roll back a failed change', (
    tester,
  ) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          builder: AppNoticeHost.builder,
          home: const Scaffold(
            body: SettingsScreen(category: SettingsCategory.controls),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, '快速收藏');
    await Scrollable.ensureVisible(tester.element(toggle), alignment: .5);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(repository.settings.quickFavorite, isTrue);
    repository.failSave = true;
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('设置保存失败，请重试'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(repository.settings.quickFavorite, isTrue);
  });

  testWidgets(
    'playback settings save the chosen progress reporting interface',
    (tester) async {
      final repository = _SettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(
            home: Scaffold(
              body: SettingsScreen(category: SettingsCategory.playback),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final client = find.widgetWithText(ChoiceChip, '客户端');
      final web = find.widgetWithText(ChoiceChip, '网页端');
      await tester.scrollUntilVisible(
        client,
        100,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        repository.settings.playbackProgressReporting,
        PlaybackProgressReporting.automatic,
      );
      await tester.ensureVisible(web);
      await tester.pumpAndSettle();
      await tester.tap(web);
      await tester.pumpAndSettle();
      expect(
        repository.settings.playbackProgressReporting,
        PlaybackProgressReporting.web,
      );
      expect(tester.widget<ChoiceChip>(web).selected, isTrue);
      await tester.tap(client);
      await tester.pumpAndSettle();
      expect(
        repository.settings.playbackProgressReporting,
        PlaybackProgressReporting.app,
      );
      expect(tester.widget<ChoiceChip>(client).selected, isTrue);
    },
  );

  testWidgets(
    'Android player settings share one performance mode across outputs',
    (tester) async {
      final repository = _SettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showPlayerSettings(context),
                child: const Text('配置'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('配置'));
      await tester.pumpAndSettle();
      final driver = find.byType(DropdownButton<AndroidAudioDriver>);
      final mode = find.byType(DropdownButton<AndroidAudioPerformanceMode>);
      final scroll = find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(mode, 220, scrollable: scroll);
      expect(
        tester.widget<DropdownButton<AndroidAudioDriver>>(driver).value,
        AndroidAudioDriver.auto,
      );
      expect(
        tester.widget<DropdownButton<AndroidAudioPerformanceMode>>(mode).value,
        AndroidAudioPerformanceMode.none,
      );
      Future<void> pick(Finder widget, String label) async {
        await tester.ensureVisible(widget);
        await tester.pumpAndSettle();
        await tester.tap(widget);
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      await pick(mode, '低延迟');
      await pick(driver, 'AudioTrack');
      expect(
        tester.widget<DropdownButton<AndroidAudioPerformanceMode>>(mode).value,
        AndroidAudioPerformanceMode.lowLatency,
      );
      await pick(mode, '省电');
      expect(
        repository.settings.androidAudioOutput,
        defaultAndroidAudioOutput.copyWith(
          driver: AndroidAudioDriver.audiotrack,
          mode: AndroidAudioPerformanceMode.powerSaving,
        ),
      );
      await pick(driver, 'OpenSL ES');
      expect(
        tester.widget<DropdownButton<AndroidAudioPerformanceMode>>(mode).value,
        AndroidAudioPerformanceMode.powerSaving,
      );
      await pick(mode, '系统默认');
      expect(
        repository.settings.androidAudioOutput.mode,
        AndroidAudioPerformanceMode.none,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Android audio choices align with neighbouring playback settings on narrow screens',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final repository = _SettingsRepository();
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
      final scroll = find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('音频输出'),
        250,
        scrollable: scroll,
      );
      final left = tester.getTopLeft(find.text('优先音质')).dx;
      for (final label in [
        '音频输出',
        '音频性能模式',
        defaultAndroidAudioOutput.driverHint,
        defaultAndroidAudioOutput.modeHint,
      ]) {
        expect(tester.getTopLeft(find.text(label)).dx, left, reason: label);
      }
      Finder chip(String label) => find.widgetWithText(ChoiceChip, label);
      final lowLatency = chip('低延迟');
      await tester.ensureVisible(lowLatency);
      await tester.pumpAndSettle();
      await tester.tap(lowLatency);
      await tester.pumpAndSettle();
      await chooseSetting(tester, '音频输出', 'AudioTrack');

      expect(tester.widget<ChoiceChip>(lowLatency).selected, isTrue);
      final powerSaving = chip('省电');
      await tester.ensureVisible(powerSaving);
      await tester.pumpAndSettle();
      await tester.tap(powerSaving);
      await tester.pumpAndSettle();
      expect(
        repository.settings.androidAudioOutput,
        defaultAndroidAudioOutput.copyWith(
          driver: AndroidAudioDriver.audiotrack,
          mode: AndroidAudioPerformanceMode.powerSaving,
        ),
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('playback cache validates and saves three independent sizes', (
    tester,
  ) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.cache),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(ListTile, '播放缓存大小');
    await tester.scrollUntilVisible(
      tile,
      100,
      scrollable: find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    final save = find.widgetWithText(FilledButton, '保存');
    expect(fields, findsNWidgets(3));
    await tester.enterText(fields.at(0), '0');
    await tester.enterText(fields.at(1), '0');
    await tester.enterText(fields.at(2), '24');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('请输入 1～128 的整数'), findsOneWidget);
    expect(repository.settings.playbackCache, AppSettings.defaultPlaybackCache);

    await tester.enterText(fields.at(0), '32');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repository.settings.playbackCache, (
      videoForwardMiB: 32,
      videoBackwardMiB: 0,
      liveForwardMiB: 24,
    ));
    expect(find.text('点播前向 32 MiB · 后向 0 MiB\n直播前向 24 MiB'), findsOneWidget);
  });

  for (final inPlayer in [false, true]) {
    testWidgets(
      'official PGC auto skip persists from settings entry: $inPlayer',
      (tester) async {
        final repository = _SettingsRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: inPlayer
                    ? Builder(
                        builder: (context) => TextButton(
                          onPressed: () => showPlayerSettings(context),
                          child: const Text('配置'),
                        ),
                      )
                    : const SettingsScreen(category: SettingsCategory.playback),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (inPlayer) {
          await tester.tap(find.text('配置'));
          await tester.pumpAndSettle();
        }
        final toggle = find.widgetWithText(SwitchListTile, '自动跳过官方片头／片尾');
        await tester.scrollUntilVisible(
          toggle,
          100,
          scrollable: find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.settings.autoSkipPgcIntroOutro, isTrue);
        final container = ProviderScope.containerOf(tester.element(toggle));
        container.invalidate(settingsControllerProvider);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('wide tab alignment saves and rolls back on failure', (
    tester,
  ) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          builder: AppNoticeHost.builder,
          home: const Scaffold(
            body: SettingsScreen(category: SettingsCategory.layout),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final left = find.widgetWithText(ChoiceChip, '靠左');
    final center = find.widgetWithText(ChoiceChip, '居中');
    expect(find.text('宽屏顶部标签栏布局'), findsOneWidget);
    expect(tester.widget<ChoiceChip>(left).selected, isTrue);
    await tester.ensureVisible(center);
    await tester.pumpAndSettle();
    await tester.tap(center);
    await tester.pumpAndSettle();
    expect(repository.settings.wideTabAlignment, WideTabAlignment.center);
    expect(tester.widget<ChoiceChip>(center).selected, isTrue);

    repository.failSave = true;
    await tester.tap(left);
    await tester.pumpAndSettle();
    expect(find.text('设置保存失败，请重试'), findsOneWidget);
    expect(tester.widget<ChoiceChip>(center).selected, isTrue);
    expect(repository.settings.wideTabAlignment, WideTabAlignment.center);
  });

  for (final failSave in [false, true]) {
    testWidgets(
      'transition toggle applies or rolls back (failure: $failSave)',
      (tester) async {
        final repository = _SettingsRepository()..failSave = failSave;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: Consumer(
              builder: (_, ref, child) => AppTransitionScope(
                enabled:
                    ref
                        .watch(settingsControllerProvider)
                        .value
                        ?.transitionAnimations ??
                    true,
                child: child!,
              ),
              child: const MaterialApp(
                builder: AppNoticeHost.builder,
                home: Scaffold(body: SettingsScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.byKey(
          const ValueKey('settings-category-appearance'),
        );
        final directoryX = tester.getTopLeft(button).dx;
        await tester.tap(button);
        await tester.pump();
        final detail = find.byKey(const ValueKey('settings-detail-pages'));
        final entering = tester.getTopLeft(detail).dx;
        await tester.pumpAndSettle();
        expect(entering - tester.getTopLeft(detail).dx, closeTo(16, .1));
        final toggle = find.widgetWithText(SwitchListTile, '全局过渡动画');
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.settings.transitionAnimations, failSave);
        expect(repository.settings.predictiveBackEnabled, isTrue);
        expect(tester.widget<SwitchListTile>(toggle).value, failSave);
        if (failSave) expect(find.text('设置保存失败，请重试'), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pump();
        expect(
          tester.getTopLeft(button).dx,
          closeTo(directoryX - (failSave ? 12 : 0), .1),
        );
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(button).dx, directoryX);
      },
    );

    testWidgets('clipboard link switch saves or rolls back: $failSave', (
      tester,
    ) async {
      final repository = _SettingsRepository()..failSave = failSave;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: const Scaffold(
              body: SettingsScreen(category: SettingsCategory.layout),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(SwitchListTile, '自动识别剪贴板播放链接');
      final container = ProviderScope.containerOf(tester.element(toggle));
      expect(container.read(clipboardLinksEnabledProvider), isTrue);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, failSave);
      expect(repository.settings.recognizeClipboardLinks, failSave);
      expect(container.read(clipboardLinksEnabledProvider), failSave);
      if (failSave) {
        expect(find.text('设置保存失败，请重试'), findsOneWidget);
      } else {
        await container
            .read(settingsControllerProvider.notifier)
            .resetToDefaults();
        await tester.pumpAndSettle();
        expect(container.read(clipboardLinksEnabledProvider), isTrue);
      }
    });

    testWidgets('full text tooltips save or roll back (failure: $failSave)', (
      tester,
    ) async {
      final repository = _SettingsRepository()
        ..settings = const AppSettings.defaults(fullTextTooltips: false)
        ..failSave = failSave;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: const Scaffold(
              body: SettingsScreen(category: SettingsCategory.appearance),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(SwitchListTile, '显示全文提示');
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(repository.settings.fullTextTooltips, !failSave);
      expect(tester.widget<SwitchListTile>(toggle).value, !failSave);
      expect(repository.settings.videoCardHoverPlayback, isTrue);
      if (failSave) expect(find.text('设置保存失败，请重试'), findsOneWidget);
    });

    testWidgets(
      'tab close options allow multiple selections and rollback: $failSave',
      (tester) async {
        final repository = _SettingsRepository()
          ..settings = AppSettings.defaults(
            navigationMode: WorkspaceNavigationMode.multipleTabs,
          )
          ..failSave = failSave;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              builder: AppNoticeHost.builder,
              home: const Scaffold(
                body: SettingsScreen(category: SettingsCategory.layout),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final label in ['鼠标中键', '鼠标右键', '鼠标双击']) {
          final chip = find.widgetWithText(FilterChip, label);
          expect(tester.widget<FilterChip>(chip).selected, isFalse);
          await tester.ensureVisible(chip);
          await tester.pumpAndSettle();
          await tester.tap(chip);
          await tester.pumpAndSettle();
          expect(tester.widget<FilterChip>(chip).selected, !failSave);
        }
        final container = ProviderScope.containerOf(
          tester.element(find.text('关闭标签页（可多选）')),
        );
        container.invalidate(settingsControllerProvider);
        await tester.pumpAndSettle();
        for (final label in ['鼠标中键', '鼠标右键', '鼠标双击']) {
          expect(
            tester
                .widget<FilterChip>(find.widgetWithText(FilterChip, label))
                .selected,
            !failSave,
          );
        }
        expect(repository.settings.closeTabOnMiddleClick, !failSave);
        expect(repository.settings.closeTabOnRightClick, !failSave);
        expect(repository.settings.closeTabOnDoubleClick, !failSave);
        if (!failSave) {
          await tester.tap(find.widgetWithText(FilterChip, '鼠标右键'));
          await tester.pumpAndSettle();
          expect(repository.settings.closeTabOnMiddleClick, isTrue);
          expect(repository.settings.closeTabOnRightClick, isFalse);
          expect(repository.settings.closeTabOnDoubleClick, isTrue);
          for (final mode in ['双标签页', '单标签页', '多标签页']) {
            final chip = find.widgetWithText(ChoiceChip, mode);
            await tester.ensureVisible(chip);
            await tester.pumpAndSettle();
            await tester.tap(chip);
            await tester.pumpAndSettle();
            expect(
              find.text('关闭标签页（可多选）'),
              mode == '多标签页' ? findsOneWidget : findsNothing,
            );
          }
          expect(repository.settings.closeTabOnMiddleClick, isTrue);
          expect(repository.settings.closeTabOnRightClick, isFalse);
          expect(repository.settings.closeTabOnDoubleClick, isTrue);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final failSave in [false, true]) {
    testWidgets(
      'background playback saves, reloads or rolls back: $failSave',
      (tester) async {
        final repository = _SettingsRepository()..failSave = failSave;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              builder: AppNoticeHost.builder,
              home: const Scaffold(
                body: SettingsScreen(category: SettingsCategory.playback),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final toggle = find.widgetWithText(SwitchListTile, '后台播放');
        expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggle).value, failSave);
        expect(repository.settings.backgroundPlayback, failSave);
        final mix = find.widgetWithText(SwitchListTile, '允许与其他应用同时播放');
        expect(tester.widget<SwitchListTile>(mix).value, isFalse);
        await tester.ensureVisible(mix);
        await tester.pumpAndSettle();
        await tester.tap(mix);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(mix).value, !failSave);
        expect(repository.settings.allowAudioMixing, !failSave);
        if (failSave) {
          expect(find.text('设置保存失败，请重试'), findsOneWidget);
        }
        ProviderScope.containerOf(tester.element(toggle))
            .invalidate(settingsControllerProvider);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggle).value, failSave);
        expect(tester.widget<SwitchListTile>(mix).value, !failSave);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  for (final failSave in [false, true]) {
    testWidgets(
      'playback sidebar setting saves or rolls back (failure: $failSave)',
      (tester) async {
        final repository = _SettingsRepository()..failSave = failSave;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              builder: AppNoticeHost.builder,
              home: const Scaffold(
                body: SettingsScreen(category: SettingsCategory.controls),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final toggle = find.widgetWithText(SwitchListTile, '自动收起播放页侧边栏');
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.settings.autoCollapsePlaybackSidebar, !failSave);
        expect(tester.widget<SwitchListTile>(toggle).value, !failSave);
        if (failSave) {
          expect(find.text('设置保存失败，请重试'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final player in [false, true]) {
    testWidgets(
      'custom rates are editable from settings entry player=$player',
      (tester) async {
        final repository = _SettingsRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: player
                    ? Builder(
                        builder: (context) => TextButton(
                          onPressed: () => showPlayerSettings(context),
                          child: const Text('打开配置'),
                        ),
                      )
                    : const SettingsScreen(category: SettingsCategory.playback),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (player) {
          await tester.tap(find.text('打开配置'));
          await tester.pumpAndSettle();
        }
        final add = find.text('添加倍速');
        if (player) {
          await tester.scrollUntilVisible(
            add,
            250,
            scrollable: find
                .descendant(
                  of: find.byType(ListView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        }
        await tester.ensureVisible(add);
        await tester.pumpAndSettle();
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField), '1.75');
        await tester.tap(find.text('添加'));
        await tester.pumpAndSettle();
        expect(repository.settings.playbackRates, contains(1.75));
        if (player) {
          final dropdown = find.byType(DropdownButton<double>);
          await tester.ensureVisible(dropdown);
          await tester.pumpAndSettle();
          await tester.tap(dropdown);
          await tester.pumpAndSettle();
          await tester.tap(find.text('1.75x').last);
        } else {
          await chooseSetting(tester, '默认播放倍速', '1.75x');
        }
        await tester.pumpAndSettle();
        expect(repository.settings.defaultPlaybackRate, 1.75);
        final remove = findMaterialTooltip('删除 1.75x');
        if (player) {
          await tester.scrollUntilVisible(
            remove,
            -200,
            scrollable: find
                .descendant(
                  of: find.byType(ListView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        }
        await tester.ensureVisible(remove);
        await tester.pumpAndSettle();
        await tester.tap(remove);
        await tester.pumpAndSettle();
        expect(repository.settings.defaultPlaybackRate, 1);
        expect(repository.settings.playbackRates, isNot(contains(1.75)));
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final failSave in [false, true]) {
    testWidgets(
      'player configuration saves playback mode or rolls back: $failSave',
      (tester) async {
        final repository = _SettingsRepository()..failSave = failSave;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showPlayerSettings(context),
                    child: const Text('播放配置'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('播放配置'));
        await tester.pumpAndSettle();
        final dropdown = find.byType(DropdownButton<PlaybackMode>);
        final scrollable = find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(dropdown, 200, scrollable: scrollable);
        await tester.pumpAndSettle();
        expect(find.text('精选和上下滑单独设置。'), findsOneWidget);
        final order = find.text('连续播放顺序');
        await tester.ensureVisible(order);
        await tester.pumpAndSettle();
        await tester.tap(order);
        await tester.pumpAndSettle();
        await tester.tap(findMaterialTooltip('下移分 P'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确定'));
        await tester.pumpAndSettle();
        expect(
          repository.settings.videoContinuation.order.first,
          failSave
              ? VideoContinuationSource.part
              : VideoContinuationSource.queue,
        );
        await tester.scrollUntilVisible(dropdown, -100, scrollable: scrollable);
        await tester.pumpAndSettle();
        await tester.tap(dropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('列表循环').last);
        await tester.pumpAndSettle();
        expect(
          repository.settings.playbackMode,
          failSave ? PlaybackMode.pause : PlaybackMode.listLoop,
        );
        expect(
          tester.widget<DropdownButton<PlaybackMode>>(dropdown).value,
          repository.settings.playbackMode,
        );
        if (failSave) expect(find.text('设置保存失败，请重试'), findsOneWidget);
        final advance = find.widgetWithText(SwitchListTile, '精选／上下滑自动连播');
        await tester.ensureVisible(advance);
        await tester.pumpAndSettle();
        await tester.tap(advance);
        await tester.pumpAndSettle();
        expect(repository.settings.featuredAutoAdvance, !failSave);
        expect(tester.widget<SwitchListTile>(advance).value, !failSave);
        expect(repository.settings.featuredAutoPlay, isTrue);
        if (failSave) expect(find.text('设置保存失败，请重试'), findsOneWidget);
      },
    );
  }
  for (final failSave in [false, true]) {
    testWidgets('default dynamic tab saves or rolls back: $failSave', (
      tester,
    ) async {
      final repository = _SettingsRepository()..failSave = failSave;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: const Scaffold(
              body: SettingsScreen(category: SettingsCategory.layout),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final video = find.widgetWithText(ChoiceChip, '视频动态');
      final all = find.widgetWithText(ChoiceChip, '动态');
      expect(find.text('动态页默认标签'), findsOneWidget);
      expect(tester.widget<ChoiceChip>(all).selected, isTrue);
      await tester.ensureVisible(video);
      await tester.pumpAndSettle();
      await tester.tap(video);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(video).selected, !failSave);
      expect(
        repository.settings.defaultDynamicTab,
        failSave ? DynamicPageTab.dynamic : DynamicPageTab.videoDynamic,
      );
      expect(repository.settings.theme, AppThemePreference.system);
      if (failSave) {
        expect(find.text('设置保存失败，请重试'), findsOneWidget);
      }
      ProviderScope.containerOf(tester.element(video))
          .invalidate(settingsControllerProvider);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(video).selected, !failSave);
      expect(tester.takeException(), isNull);
    });
  }
  for (final failSave in [false, true]) {
    testWidgets('rate memory saves or rolls back: $failSave', (tester) async {
      final repository = _SettingsRepository()
        ..settings = AppSettings(defaultPlaybackRate: 1.25)
        ..failSave = failSave;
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
      final toggle = find.widgetWithText(SwitchListTile, '记忆播放倍速');
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, failSave);
      expect(repository.settings.rememberPlaybackRate, failSave);
      expect(repository.settings.defaultPlaybackRate, 1.25);
      if (failSave) {
        expect(find.text('设置保存失败，请重试'), findsOneWidget);
      }
      ProviderScope.containerOf(tester.element(toggle))
          .invalidate(settingsControllerProvider);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, failSave);
      if (!failSave) {
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.settings.rememberPlaybackRate, isTrue);
      }
      expect(tester.takeException(), isNull);
    });
  }
  for (final failSave in [false, true]) {
    testWidgets(
      'global volume memory retains defaults and rolls back on failure: $failSave',
      (tester) async {
        final repository = _SettingsRepository()
          ..settings = AppSettings(defaultVolume: 35.5)
          ..failSave = failSave;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              builder: AppNoticeHost.builder,
              home: const Scaffold(
                body: SettingsScreen(category: SettingsCategory.quality),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final toggle = find.widgetWithText(SwitchListTile, '全局音量记忆');
        final slider = find.byWidgetPredicate(
          (widget) => widget is Slider && widget.divisions == null,
        );
        expect(tester.widget<Slider>(slider).onChanged, isNotNull);
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.settings.rememberVolumeGlobally, !failSave);
        expect(repository.settings.defaultVolume, 35.5);
        expect(tester.widget<SwitchListTile>(toggle).value, !failSave);
        expect(
          tester.widget<Slider>(slider).onChanged,
          failSave ? isNotNull : isNull,
        );
        expect(tester.widget<Slider>(slider).value, 35.5);
        if (failSave) {
          expect(find.text('设置保存失败，请重试'), findsOneWidget);
        } else {
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(repository.settings.rememberVolumeGlobally, isFalse);
          expect(tester.widget<Slider>(slider).onChanged, isNotNull);
          expect(repository.settings.defaultVolume, 35.5);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final failSave in [false, true]) {
    testWidgets('default comments save or roll back (failure: $failSave)', (
      tester,
    ) async {
      final repository = _SettingsRepository()..failSave = failSave;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: const Scaffold(
              body: SettingsScreen(category: SettingsCategory.controls),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(SwitchListTile, '进入播放页默认显示评论区');
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(repository.settings.defaultShowComments, !failSave);
      expect(repository.settings.autoPlay, isTrue);
      expect(tester.widget<SwitchListTile>(toggle).value, !failSave);
      if (failSave) {
        expect(find.text('设置保存失败，请重试'), findsOneWidget);
      }
      ProviderScope.containerOf(tester.element(toggle))
          .invalidate(settingsControllerProvider);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, !failSave);
      if (!failSave) {
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.settings.defaultShowComments, isFalse);
      }
      expect(tester.takeException(), isNull);
    });
  }
  for (final player in [false, true]) {
    for (final failSave in [false, true]) {
      testWidgets(
        'player swipe toggle saves or rolls back (player: $player, failure: $failSave)',
        (tester) async {
          final repository = _SettingsRepository()..failSave = failSave;
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                settingsRepositoryProvider.overrideWithValue(repository),
              ],
              child: MaterialApp(
                builder: AppNoticeHost.builder,
                home: player
                    ? Builder(
                        builder: (context) => Scaffold(
                          body: TextButton(
                            onPressed: () => showPlayerSettings(context),
                            child: const Text('open'),
                          ),
                        ),
                      )
                    : const Scaffold(
                        body: SettingsScreen(
                          category: SettingsCategory.controls,
                        ),
                      ),
              ),
            ),
          );
          if (player) await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          final toggle = find.widgetWithText(
            SwitchListTile,
            player ? '滑动调节亮度和音量（左侧亮度，右侧音量）' : '滑动调节亮度和音量',
          );
          await tester.scrollUntilVisible(
            toggle,
            120,
            scrollable: find
                .descendant(
                  of: find.byType(ListView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await Scrollable.ensureVisible(tester.element(toggle), alignment: .5);
          await tester.pumpAndSettle();
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(repository.settings.fullscreenSwipeControls, failSave);
          expect(tester.widget<SwitchListTile>(toggle).value, failSave);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
  ]) {
    testWidgets('swipe volume setting is available on mobile ($platform)', (
      tester,
    ) async {
      final repository = _SettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: const Scaffold(
              body: SettingsScreen(category: SettingsCategory.controls),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final system = find.widgetWithText(ChoiceChip, '系统音量');
      final player = find.widgetWithText(ChoiceChip, '应用内播放音量');
      if (platform == TargetPlatform.windows) {
        expect(system, findsNothing);
        expect(player, findsNothing);
        return;
      }
      await Scrollable.ensureVisible(tester.element(player), alignment: .5);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(system).selected, isTrue);

      await tester.tap(player);
      await tester.pumpAndSettle();
      expect(repository.settings.swipeVolumeTarget, SwipeVolumeTarget.player);
      expect(tester.widget<ChoiceChip>(player).selected, isTrue);

      repository.failSave = true;
      await tester.tap(system);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(player).selected, isTrue);
    }, variant: TargetPlatformVariant.only(platform));
  }
  testWidgets(
    'reset requires confirmation, applies defaults and reloads them',
    (tester) async {
      const defaults = AppSettings.defaults(
        danmakuArea: .5,
        danmakuFontScale: .6,
      );
      final repository = _SettingsRepository()
        ..settings = defaults.copyWith(
          defaultShowComments: true,
          fullscreenSwipeControls: false,
          swipeVolumeTarget: SwipeVolumeTarget.player,
          sidebarStyle: SidebarStyle.expanded,
          sidebarCollapsed: true,
          theme: AppThemePreference.dark,
          danmakuArea: 1,
          shortcuts: const ShortcutSettings.defaults().withEnabled(false),
        );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(repository),
            settingsDefaultsProvider.overrideWithValue(defaults),
          ],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: const Scaffold(body: SettingsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final reset = find.byKey(const ValueKey('reset-settings'));
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(repository.settings.theme, AppThemePreference.dark);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(repository.settings.theme, AppThemePreference.dark);
      expect(tester.widget<TextButton>(reset).onPressed, isNotNull);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认恢复'));
      await tester.pumpAndSettle();
      expect(repository.settings.theme, AppThemePreference.system);
      expect(repository.settings.defaultShowComments, isFalse);
      expect(repository.settings.danmakuArea, .5);
      expect(repository.settings.danmakuFontScale, .6);
      expect(repository.settings.shortcuts.enabled, isTrue);
      expect(repository.settings.fullscreenSwipeControls, isTrue);
      expect(repository.settings.swipeVolumeTarget, SwipeVolumeTarget.system);
      expect(repository.settings.sidebarStyle, SidebarStyle.compact);
      expect(repository.settings.sidebarCollapsed, isFalse);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '跟随系统'))
            .selected,
        isTrue,
      );
      expect(find.text('已恢复当前平台的默认设置'), findsOneWidget);
      final container = ProviderScope.containerOf(tester.element(reset));
      container.invalidate(settingsControllerProvider);
      await tester.pumpAndSettle();
      expect(
        container.read(settingsControllerProvider).requireValue.danmakuArea,
        .5,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reset failure keeps the saved preference and reports the failure',
    (tester) async {
      final repository = _SettingsRepository()
        ..settings = const AppSettings.defaults().copyWith(
          theme: AppThemePreference.dark,
        )
        ..failSave = true;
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
      await tester.tap(find.byKey(const ValueKey('reset-settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认恢复'));
      await tester.pumpAndSettle();
      expect(repository.settings.theme, AppThemePreference.dark);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
      );
      expect(
        container.read(settingsControllerProvider).requireValue.theme,
        AppThemePreference.dark,
      );
      expect(find.text('恢复默认设置失败，请重试'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final fail in [false, true]) {
    testWidgets('wheel animation switches and rolls back failures: $fail', (
      tester,
    ) async {
      final repository = _SettingsRepository()
        ..settings = AppSettings(wheelDampingRatio: .75)
        ..failSave = fail;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: const Scaffold(
              body: SettingsScreen(category: SettingsCategory.shortcuts),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final spring = find.widgetWithText(ChoiceChip, '原有弹簧');
      final chromium = find.widgetWithText(ChoiceChip, 'Chromium 平滑');
      await tester.ensureVisible(spring);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(spring).selected, isTrue);
      await tester.tap(chromium);
      await tester.pumpAndSettle();
      expect(
        repository.settings.wheelScrollAnimation,
        fail ? WheelScrollAnimation.spring : WheelScrollAnimation.chromium,
      );
      expect(tester.widget<ChoiceChip>(chromium).selected, !fail);
      expect(repository.settings.wheelDampingRatio, .75);
      if (fail) {
        expect(find.text('设置保存失败，请重试'), findsOneWidget);
      } else {
        expect(find.text('滚轮阻尼比 · 0.75'), findsNothing);
        final container = ProviderScope.containerOf(tester.element(spring));
        container.invalidate(settingsControllerProvider);
        await tester.pumpAndSettle();
        expect(tester.widget<ChoiceChip>(chromium).selected, isTrue);
        await tester.ensureVisible(spring);
        await tester.pumpAndSettle();
        await tester.tap(spring);
        await tester.pumpAndSettle();
        expect(
          repository.settings.wheelScrollAnimation,
          WheelScrollAnimation.spring,
        );
        expect(repository.settings.wheelDampingRatio, .75);
        expect(find.text('滚轮阻尼比 · 0.75'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('wheel damping saves, reloads and restores the default', (
    tester,
  ) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.shortcuts),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final springChoice = find.text('原有弹簧');
    await tester.ensureVisible(springChoice);
    await tester.pumpAndSettle();
    await tester.tap(springChoice);
    await tester.pumpAndSettle();
    final slider = find.byWidgetPredicate(
      (widget) => widget is Slider && widget.min == .5 && widget.max == 2,
    );
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    final reset = find.byKey(const ValueKey('reset-wheel-damping-ratio'));
    expect(tester.widget<TextButton>(reset).onPressed, isNull);
    expect(find.text('滚轮阻尼比 · 1.30'), findsOneWidget);
    final control = tester.widget<Slider>(slider);
    control.onChanged?.call(1.55);
    await tester.pump();
    expect(repository.settings.wheelDampingRatio, 1.3);
    control.onChangeEnd?.call(1.55);
    await tester.pumpAndSettle();
    expect(repository.settings.wheelDampingRatio, 1.55);
    expect(find.text('滚轮阻尼比 · 1.55'), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(slider));
    container.invalidate(settingsControllerProvider);
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, 1.55);
    await tester.ensureVisible(reset);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(repository.settings.wheelDampingRatio, 1.3);
    expect(find.text('滚轮阻尼比 · 1.30'), findsOneWidget);
    expect(tester.widget<TextButton>(reset).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  for (final fail in [false, true]) {
    testWidgets(
      'wheel parameter controls persist, reload and handle failure=$fail',
      (tester) async {
        final repository = _SettingsRepository()
          ..settings = AppSettings(
            wheelScrollAnimation: WheelScrollAnimation.chromium,
            wheelDampingRatio: .75,
          )
          ..failSave = fail;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              builder: AppNoticeHost.builder,
              home: const Scaffold(
                body: SettingsScreen(category: SettingsCategory.shortcuts),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final impulse = find.widgetWithText(ChoiceChip, 'Impulse');
        await tester.ensureVisible(impulse);
        await tester.pumpAndSettle();
        await tester.tap(impulse);
        await tester.pumpAndSettle();
        expect(
          repository.settings.chromiumScrollCurve,
          fail ? ChromiumScrollCurve.easeInOut : ChromiumScrollCurve.impulse,
        );
        final distance = find.byWidgetPredicate(
          (widget) => widget is Slider && widget.min == .25 && widget.max == 4,
        );
        await tester.ensureVisible(distance);
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(distance).divisions, 75);
        tester.widget<Slider>(distance).onChanged?.call(1.75);
        await tester.pump();
        expect(repository.settings.wheelScrollDistanceMultiplier, 1);
        tester.widget<Slider>(distance).onChangeEnd?.call(1.75);
        await tester.pumpAndSettle();
        expect(
          repository.settings.wheelScrollDistanceMultiplier,
          fail ? 1 : 1.75,
        );
        final duration = find.byWidgetPredicate(
          (widget) => widget is Slider && widget.min == .25 && widget.max == 3,
        );
        await tester.ensureVisible(duration);
        await tester.pumpAndSettle();
        tester.widget<Slider>(duration).onChangeEnd?.call(2.5);
        await tester.pumpAndSettle();
        expect(
          repository.settings.wheelScrollDurationMultiplier,
          fail ? 1.3 : 2.5,
        );
        if (fail) {
          expect(find.text('设置保存失败，请重试'), findsOneWidget);
        } else {
          final container = ProviderScope.containerOf(tester.element(duration));
          container.invalidate(settingsControllerProvider);
          await tester.pumpAndSettle();
          expect(tester.widget<Slider>(distance).value, 1.75);
          expect(tester.widget<Slider>(duration).value, 2.5);
          final multi = find.widgetWithText(ChoiceChip, '多平台平滑');
          await tester.ensureVisible(multi);
          await tester.pumpAndSettle();
          await tester.tap(multi);
          await tester.pumpAndSettle();
          expect(
            repository.settings.wheelScrollAnimation,
            WheelScrollAnimation.multiplatform,
          );
          expect(find.text('Impulse'), findsNothing);
          final reset = find.byKey(
            const ValueKey('reset-wheel-scroll-parameters'),
          );
          await tester.ensureVisible(reset);
          await tester.pumpAndSettle();
          await tester.tap(reset);
          await tester.pumpAndSettle();
          expect(
            repository.settings.chromiumScrollCurve,
            ChromiumScrollCurve.easeInOut,
          );
          expect(repository.settings.wheelScrollDistanceMultiplier, 1);
          expect(repository.settings.wheelScrollDurationMultiplier, 1.3);
          expect(
            repository.settings.wheelScrollAnimation,
            WheelScrollAnimation.multiplatform,
          );
          expect(repository.settings.wheelDampingRatio, .75);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final inPlayer in [false, true]) {
    testWidgets('subtitle mode and offset persist (player: $inPlayer)', (
      tester,
    ) async {
      final repository = _SettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            home: Scaffold(
              body: inPlayer
                  ? Builder(
                      builder: (context) => TextButton(
                        onPressed: () => showPlayerSettings(context, tab: 2),
                        child: const Text('字幕设置'),
                      ),
                    )
                  : const SettingsScreen(category: SettingsCategory.subtitles),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (inPlayer) {
        await tester.tap(find.text('字幕设置'));
        await tester.pumpAndSettle();
      }
      expect(find.text('默认不显示字幕'), findsOneWidget);
      for (final (label, preference) in [
        ('优先选择非 AI 字幕', SubtitlePreference.preferNonAi),
        ('跳过 AI 字幕', SubtitlePreference.skipAi),
        ('静音下允许 AI 字幕', SubtitlePreference.allowAiWhenMuted),
      ]) {
        await chooseSetting(tester, '自动开启字幕', label);
        expect(repository.settings.subtitlePreference, preference);
        expect(find.text(label), findsOneWidget);
      }
      final slider = find.byWidgetPredicate(
        (widget) => widget is Slider && widget.max == 240,
      );
      await tester.scrollUntilVisible(
        slider,
        100,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      await tester.drag(slider, const Offset(800, 0));
      await tester.pumpAndSettle();
      expect(repository.settings.subtitleBottomPadding, 240);
      final container = ProviderScope.containerOf(tester.element(slider));
      container.invalidate(settingsControllerProvider);
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, 240);
    });
    testWidgets('sponsor distance and server save (player: $inPlayer)', (
      tester,
    ) async {
      final repository = _SettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            home: Scaffold(
              body: inPlayer
                  ? Builder(
                      builder: (context) => TextButton(
                        onPressed: () => showPlayerSettings(context, tab: 3),
                        child: const Text('空降设置'),
                      ),
                    )
                  : const SettingsScreen(
                      category: SettingsCategory.sponsorBlock,
                    ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (inPlayer) {
        await tester.tap(find.text('空降设置'));
        await tester.pumpAndSettle();
      }
      final serverTile = find.widgetWithText(ListTile, '服务器 URL');
      await tester.ensureVisible(serverTile);
      await tester.pumpAndSettle();
      expect(find.text('使用默认服务器'), findsOneWidget);
      await tester.tap(serverTile);
      await tester.pumpAndSettle();

      final dialog = find.widgetWithText(AlertDialog, '空降助手服务器');
      final field = find.descendant(
        of: dialog,
        matching: find.byType(TextFormField),
      );
      final save = find.widgetWithText(FilledButton, '保存');
      await tester.enterText(field, 'example.com');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.textContaining('请输入有效的 HTTP 或 HTTPS 地址'), findsOneWidget);
      expect(repository.settings.sponsorBlockServerUrl, isEmpty);

      const customUrl = 'https://example.com/sponsor';
      await tester.enterText(field, '$customUrl/');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.settings.sponsorBlockServerUrl, customUrl);
      expect(find.text(customUrl), findsOneWidget);

      await tester.tap(serverTile);
      await tester.pumpAndSettle();
      await tester.enterText(field, '');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repository.settings.sponsorBlockServerUrl, isEmpty);
      expect(find.text('使用默认服务器'), findsOneWidget);

      final slider = find.byWidgetPredicate(
        (widget) => widget is Slider && widget.max == 240,
      );
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, 120);
      await tester.drag(slider, const Offset(800, 0));
      await tester.pumpAndSettle();
      expect(repository.settings.sponsorBlockBottomPadding, 240);
      final container = ProviderScope.containerOf(tester.element(slider));
      container.invalidate(settingsControllerProvider);
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, 240);
    });
  }
  for (final inPlayer in [false, true]) {
    testWidgets(
      'high energy toggle persists in both settings entries: $inPlayer',
      (tester) async {
        final repository = _SettingsRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: inPlayer
                    ? Builder(
                        builder: (context) => TextButton(
                          onPressed: () => showPlayerSettings(context),
                          child: const Text('配置'),
                        ),
                      )
                    : const SettingsScreen(category: SettingsCategory.controls),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (inPlayer) {
          await tester.tap(find.text('配置'));
          await tester.pumpAndSettle();
        }
        final toggle = find.widgetWithText(
          SwitchListTile,
          inPlayer ? '高能进度条（有章节时不显示）' : '高能进度条',
        );
        await tester.scrollUntilVisible(
          toggle,
          120,
          scrollable: find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await Scrollable.ensureVisible(tester.element(toggle), alignment: .5);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.settings.highEnergyProgressEnabled, isTrue);
        expect(repository.settings.danmakuEnabled, isTrue);
        final container = ProviderScope.containerOf(tester.element(toggle));
        container.invalidate(settingsControllerProvider);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      },
    );
  }
  for (final inPlayer in [false, true]) {
    testWidgets('live default quality saves separately (player: $inPlayer)', (
      tester,
    ) async {
      final repository = _SettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            home: Scaffold(
              body: inPlayer
                  ? Builder(
                      builder: (context) => ElevatedButton(
                        onPressed: () => showPlayerSettings(context),
                        child: const Text('播放配置'),
                      ),
                    )
                  : const SettingsScreen(category: SettingsCategory.quality),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (inPlayer) {
        await tester.tap(find.text('播放配置'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('视频默认清晰度'),
          120,
          scrollable: find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
      }
      expect(find.text('视频默认清晰度'), findsOneWidget);
      if (inPlayer) {
        await tester.scrollUntilVisible(
          find.text('直播默认清晰度'),
          120,
          scrollable: find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
      }
      expect(find.text('直播默认清晰度'), findsOneWidget);
      final liveDropdown = find.byKey(const ValueKey('preferred-live-quality'));

      for (final (label, quality) in [('自动', 0), ('超清', 250)]) {
        if (inPlayer) {
          await Scrollable.ensureVisible(
            tester.element(liveDropdown),
            alignment: .5,
          );
          await tester.pumpAndSettle();
          await tester.tap(liveDropdown);
          await tester.pumpAndSettle();
          await tester.tap(find.text(label).last);
        } else {
          await chooseSetting(tester, '直播默认清晰度', label);
        }
        await tester.pumpAndSettle();
        expect(repository.settings.preferredLiveQuality, quality);
        expect(repository.settings.preferredQuality, 80);
        final container = ProviderScope.containerOf(
          tester.element(find.text('直播默认清晰度')),
        );
        container.invalidate(settingsControllerProvider);
        await tester.pumpAndSettle();
        if (inPlayer) {
          expect(
            tester.widget<DropdownButton<int>>(liveDropdown).value,
            quality,
          );
        } else {
          expect(
            tester
                .widget<SettingChoice<int>>(
                  find.widgetWithText(SettingChoice<int>, '直播默认清晰度'),
                )
                .value,
            quality,
          );
        }
      }
      final videoTile = find.widgetWithText(ListTile, '视频默认清晰度');
      if (inPlayer) {
        await tester.scrollUntilVisible(
          videoTile,
          -180,
          scrollable: find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        final videoDropdown = find.descendant(
          of: videoTile,
          matching: find.byType(DropdownButton<int>),
        );
        await tester.ensureVisible(videoDropdown);
        await tester.pumpAndSettle();
        await tester.tap(videoDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('720P60').last);
      } else {
        await chooseSetting(tester, '视频默认清晰度', '720P60');
      }
      await tester.pumpAndSettle();
      expect(repository.settings.preferredQuality, 74);
      expect(repository.settings.preferredLiveQuality, 250);
      expect(tester.takeException(), isNull);
    });
  }
  for (final failSave in [false, true]) {
    testWidgets(
      'hover playback toggle saves or rolls back (failure: $failSave)',
      (tester) async {
        final repository = _SettingsRepository()..failSave = failSave;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              builder: AppNoticeHost.builder,
              home: const Scaffold(
                body: SettingsScreen(category: SettingsCategory.playback),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final toggle = find.widgetWithText(SwitchListTile, '卡片悬停播放');
        expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.settings.videoCardHoverPlayback, failSave);
        expect(repository.settings.autoPlay, isTrue);
        expect(tester.widget<SwitchListTile>(toggle).value, failSave);
        if (failSave) {
          expect(find.text('设置保存失败，请重试'), findsOneWidget);
        }
        ProviderScope.containerOf(tester.element(toggle))
            .invalidate(settingsControllerProvider);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggle).value, failSave);
      },
    );
  }

  testWidgets('playback mode saves and reloads independently', (tester) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.playback),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.byType(SettingChoice<PlaybackMode>);
    expect(
      tester.widget<SettingChoice<PlaybackMode>>(toggle).value,
      PlaybackMode.pause,
    );
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    expect(find.textContaining('精选和上下滑单独设置'), findsOneWidget);
    for (final mode in PlaybackMode.values) {
      await chooseSetting(tester, '播放模式', mode.label);

      expect(repository.settings.playbackMode, mode);
      expect(repository.settings.autoPlay, isTrue);
      ProviderScope.containerOf(tester.element(toggle))
          .invalidate(settingsControllerProvider);
      await tester.pumpAndSettle();
      expect(tester.widget<SettingChoice<PlaybackMode>>(toggle).value, mode);
    }
  });
  for (final failSave in [false, true]) {
    testWidgets(
      'related autoplay saves independently and rolls back: $failSave',
      (tester) async {
        final repository = _SettingsRepository()..failSave = failSave;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              builder: AppNoticeHost.builder,
              home: const Scaffold(
                body: SettingsScreen(category: SettingsCategory.playback),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final toggle = find.text('连续播放顺序');
        expect(find.text('分 P → 视频列表 → 视频合集'), findsOneWidget);
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        final related = find.byKey(const ValueKey('continuation-related'));
        await tester.ensureVisible(related);
        await tester.pumpAndSettle();
        await tester.tap(related);
        await tester.tap(find.widgetWithText(FilledButton, '确定'));
        await tester.pumpAndSettle();
        expect(repository.settings.continuousRelatedPlayback, !failSave);
        expect(repository.settings.playbackMode, PlaybackMode.pause);
        expect(repository.settings.continuousPlayback, isFalse);
        expect(repository.settings.autoPlay, isTrue);
        ProviderScope.containerOf(tester.element(toggle))
            .invalidate(settingsControllerProvider);
        await tester.pumpAndSettle();
        expect(
          find.text(
            failSave ? '分 P → 视频列表 → 视频合集' : '分 P → 视频列表 → 视频合集 → 相关推荐',
          ),
          findsOneWidget,
        );
      },
    );
  }
  for (final inPlayer in [false, true]) {
    testWidgets(
      'control mode, double tap and featured overlays save independently (player: $inPlayer)',
      (tester) async {
        final repository = _SettingsRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              builder: AppNoticeHost.builder,
              home: Scaffold(
                body: inPlayer
                    ? Builder(
                        builder: (context) => ElevatedButton(
                          onPressed: () => showPlayerSettings(context),
                          child: const Text('播放配置'),
                        ),
                      )
                    : const SettingsScreen(category: SettingsCategory.controls),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (inPlayer) {
          await tester.tap(find.text('播放配置'));
          await tester.pumpAndSettle();
        }
        final click = find.widgetWithText(ChoiceChip, '点击');
        final dynamic = find.widgetWithText(ChoiceChip, '动态');
        final playPause = find.widgetWithText(ChoiceChip, '播放／暂停');
        final fullscreen = find.widgetWithText(ChoiceChip, '切换全屏');
        expect(tester.widget<ChoiceChip>(click).selected, isTrue);
        expect(tester.widget<ChoiceChip>(fullscreen).selected, isTrue);
        Future<void> reveal(Finder choice) async {
          if (choice.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              choice,
              150,
              scrollable: find
                  .descendant(
                    of: find.byType(ListView).first,
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
          }
          await Scrollable.ensureVisible(tester.element(choice), alignment: .5);
          await tester.pumpAndSettle();
        }

        Future<void> choose(Finder choice, {bool succeeds = true}) async {
          await reveal(choice);
          await tester.tap(choice);
          await tester.pumpAndSettle();
          expect(tester.widget<ChoiceChip>(choice).selected, succeeds);
          if (!succeeds) {
            expect(find.text('设置保存失败，请重试'), findsOneWidget);
          }
          final container = ProviderScope.containerOf(tester.element(choice));
          container.invalidate(settingsControllerProvider);
          await tester.pumpAndSettle();
          await reveal(choice);
          expect(tester.widget<ChoiceChip>(choice).selected, succeeds);
        }

        await choose(dynamic);
        expect(
          repository.settings.playerControlsMode,
          PlayerControlsMode.dynamic,
        );
        expect(find.textContaining('单击视频画面播放或暂停'), findsOneWidget);
        await choose(playPause);
        expect(
          repository.settings.playerDoubleTapAction,
          PlayerDoubleTapAction.playPause,
        );
        expect(tester.widget<ChoiceChip>(dynamic).selected, isTrue);
        expect(find.text('单击画面显示或隐藏控件。'), findsOneWidget);
        await choose(click);
        expect(
          repository.settings.playerControlsMode,
          PlayerControlsMode.click,
        );
        expect(tester.widget<ChoiceChip>(playPause).selected, isTrue);
        await choose(fullscreen);
        expect(
          repository.settings.playerDoubleTapAction,
          PlayerDoubleTapAction.toggleFullscreen,
        );
        expect(find.text('单击画面显示或隐藏控件。'), findsOneWidget);
        repository.failSave = true;
        await choose(playPause, succeeds: false);
        expect(tester.widget<ChoiceChip>(fullscreen).selected, isTrue);
        repository.failSave = false;
        final hidden = find.widgetWithText(ChoiceChip, '默认隐藏');
        final follow = find.widgetWithText(ChoiceChip, '跟随播放控件');
        await choose(hidden);
        expect(
          repository.settings.featuredOverlayMode,
          FeaturedOverlayMode.hidden,
        );
        await choose(follow);
        expect(
          repository.settings.featuredOverlayMode,
          FeaturedOverlayMode.followControls,
        );
        expect(
          repository.settings.playerControlsMode,
          PlayerControlsMode.click,
        );
        repository.failSave = true;
        await choose(hidden, succeeds: false);
        expect(tester.widget<ChoiceChip>(follow).selected, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('playback CDN choices persist and default to automatic', (
    tester,
  ) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.cache),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final (label, preference) in [
      ('优先常规 CDN', MediaCdnPreference.regular),
      ('优先腾讯云', MediaCdnPreference.tencent),
      ('自动（默认）', MediaCdnPreference.automatic),
    ]) {
      final tile = find.byKey(const ValueKey('cdn-settings'));
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      final choice = find.byKey(ValueKey('cdn-option-${preference.name}'));
      expect(find.text(label), findsOneWidget);
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(repository.settings.mediaCdn, preference);
      expect(find.text('当前：$label · 点击选择并测速'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
  testWidgets('settings save independent card cover ratios', (tester) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.layout),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    const labels = {
      CardCoverGroup.home: '首页卡片封面比例',
      CardCoverGroup.videoDynamic: '动态卡片封面比例',
      CardCoverGroup.mine: '我的卡片封面比例',
    };
    Finder choice(CardCoverGroup group, String label) => find.descendant(
      of: find
          .ancestor(
            of: find.text(labels[group]!),
            matching: find.byType(SettingControlRow),
          )
          .first,
      matching: find.widgetWithText(ChoiceChip, label),
    );
    for (final group in labels.keys) {
      expect(tester.widget<ChoiceChip>(choice(group, '16:9')).selected, isTrue);
      for (final (label, ratio) in [
        ('4:3', CardCoverRatio.standard),
        ('16:9', CardCoverRatio.widescreen),
      ]) {
        final chip = choice(group, label);
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
        for (final page in labels.keys) {
          expect(
            repository.settings.responsiveLayout.cardCoverRatioFor(page),
            page == group ? ratio : CardCoverRatio.widescreen,
          );
        }
        expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
      }
    }
  });

  testWidgets('settings save the shared playback sidebar width on release', (
    tester,
  ) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.controls),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final slider = find.byWidgetPredicate(
      (widget) => widget is Slider && widget.min == 300 && widget.max == 420,
    );
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    final control = tester.widget<Slider>(slider);
    expect(control.value, 380);
    expect(control.divisions, 12);
    control.onChanged!(300);
    await tester.pump();
    expect(find.text('播放页右侧栏宽度 · 300 逻辑像素'), findsOneWidget);
    expect(repository.settings.responsiveLayout.playbackSidebarWidth, 380);
    control.onChangeEnd!(300);
    await tester.pumpAndSettle();
    expect(repository.settings.responsiveLayout.playbackSidebarWidth, 300);
    expect(tester.widget<Slider>(slider).value, 300);
  });

  testWidgets(
    'player controls set the split style independently for each page',
    (tester) async {
      final repository = _SettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(
            home: Scaffold(
              body: SettingsScreen(category: SettingsCategory.controls),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder choice(String group, String title) => find.descendant(
        of: find
            .ancestor(
              of: find.text(group),
              matching: find.byType(SettingControlRow),
            )
            .first,
        matching: find.widgetWithText(ChoiceChip, title),
      );
      const choices = [
        ('视频页左右布局样式', '信息在下方'),
        ('番剧页左右布局样式', '自动'),
        ('直播页左右布局样式', '信息在下方'),
      ];
      for (final (group, _) in choices) {
        expect(
          tester.widget<ChoiceChip>(choice(group, '信息在右侧')).selected,
          isTrue,
        );
      }
      for (final (group, label) in choices) {
        final chip = choice(group, label);
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }
      expect(repository.settings.responsiveLayout.playbackSplitStyles, {
        PlaybackSplitPage.video: PlaybackSplitStyle.below,
        PlaybackSplitPage.pgc: PlaybackSplitStyle.automatic,
        PlaybackSplitPage.live: PlaybackSplitStyle.below,
      });
      for (final (group, label) in choices) {
        expect(
          tester.widget<ChoiceChip>(choice(group, label)).selected,
          isTrue,
        );
      }
      final right = choice('直播页左右布局样式', '信息在右侧');
      await tester.ensureVisible(right);
      await tester.pumpAndSettle();
      await tester.tap(right);
      await tester.pumpAndSettle();
      expect(repository.settings.responsiveLayout.playbackSplitStyles, {
        PlaybackSplitPage.video: PlaybackSplitStyle.below,
        PlaybackSplitPage.pgc: PlaybackSplitStyle.automatic,
        PlaybackSplitPage.live: PlaybackSplitStyle.right,
      });
    },
  );

  testWidgets('settings save each navigation mode', (tester) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.layout),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final barModeGroup = find
        .ancestor(
          of: find.text('导航栏模式'),
          matching: find.byType(SettingControlRow),
        )
        .first;
    expect(
      tester
          .widget<ChoiceChip>(
            find.descendant(
              of: barModeGroup,
              matching: find.widgetWithText(ChoiceChip, '自动'),
            ),
          )
          .selected,
      isTrue,
    );
    for (final (label, mode) in [
      ('单标签页', WorkspaceNavigationMode.singlePage),
      ('双标签页', WorkspaceNavigationMode.dualTabs),
      ('多标签页', WorkspaceNavigationMode.multipleTabs),
    ]) {
      await tester.tap(find.widgetWithText(ChoiceChip, label));
      await tester.pumpAndSettle();
      expect(repository.settings.navigationMode, mode);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label))
            .selected,
        isTrue,
      );
    }
  });
  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets(
      'concurrent playback switch respects ${mode.name} and retains its choice',
      (tester) async {
        final repository = _SettingsRepository()
          ..settings = AppSettings.defaults(navigationMode: mode);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: SettingsScreen(category: SettingsCategory.layout),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final toggle = find.widgetWithText(SwitchListTile, '允许多个标签页同时播放');
        final limit = find.byWidgetPredicate(
          (widget) => widget is Slider && widget.min == 0 && widget.max == 64,
        );
        expect(find.text('多标签页播放容量 · 16 个'), findsOneWidget);
        expect(
          tester.widget<Slider>(limit).onChanged != null,
          mode == WorkspaceNavigationMode.multipleTabs,
        );
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        expect(
          tester.widget<SwitchListTile>(toggle).onChanged != null,
          mode == WorkspaceNavigationMode.multipleTabs,
        );
        final container = ProviderScope.containerOf(
          tester.element(toggle),
          listen: false,
        );
        final controller = container.read(settingsControllerProvider.notifier);
        if (mode != WorkspaceNavigationMode.multipleTabs) {
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(repository.settings.allowConcurrentPlayback, isFalse);
          await controller.setNavigationMode(
            WorkspaceNavigationMode.multipleTabs,
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.settings.allowConcurrentPlayback, isTrue);
        tester.widget<Slider>(limit).onChangeEnd!(8);
        await tester.pumpAndSettle();
        expect(repository.settings.playbackTabLimit, 8);
        tester.widget<Slider>(limit).onChanged!(0);
        await tester.pump();
        expect(find.text('多标签页播放容量 · 无限制'), findsOneWidget);
        expect(repository.settings.playbackTabLimit, 8);
        tester.widget<Slider>(limit).onChangeEnd!(0);
        await tester.pumpAndSettle();
        expect(repository.settings.playbackTabLimit, 0);
        await controller.setNavigationMode(WorkspaceNavigationMode.dualTabs);
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(limit).onChanged, isNull);
        expect(find.text('多标签页播放容量 · 无限制'), findsOneWidget);
        expect(tester.widget<SwitchListTile>(toggle).onChanged, isNull);
        expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
        await controller.setNavigationMode(
          WorkspaceNavigationMode.multipleTabs,
        );
        await tester.pumpAndSettle();
        container.invalidate(settingsControllerProvider);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggle).onChanged, isNotNull);
        expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
        expect(tester.widget<Slider>(limit).value, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final inPlayer in [false, true]) {
    testWidgets(
      'row gap defaults to five and saves zero without a switch (player: $inPlayer)',
      (tester) async {
        final repository = _SettingsRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: inPlayer
                    ? Builder(
                        builder: (context) => ElevatedButton(
                          onPressed: () => showPlayerSettings(context, tab: 1),
                          child: const Text('弹幕配置'),
                        ),
                      )
                    : const SettingsScreen(category: SettingsCategory.danmaku),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (inPlayer) {
          await tester.tap(find.text('弹幕配置'));
          await tester.pumpAndSettle();
        }
        final toggle = find.widgetWithText(SwitchListTile, '使用默认弹幕行距');
        final slider = find.descendant(
          of: find.byKey(const ValueKey('danmaku-line-spacing')),
          matching: find.byType(Slider),
        );
        expect(toggle, findsNothing);
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        expect(repository.settings.danmakuLineSpacing, 5);
        expect(tester.widget<Slider>(slider).value, 5);
        expect(tester.widget<Slider>(slider).min, 0);
        final rect = tester.getRect(slider);
        final gesture = await tester.startGesture(
          Offset(rect.left + 24, rect.center.dy),
        );
        await gesture.moveTo(
          Offset(rect.left + rect.width * .4, rect.center.dy),
        );
        await gesture.up();
        await tester.pumpAndSettle();
        final saved = repository.settings.danmakuLineSpacing;
        expect(saved, inExclusiveRange(0, 100));
        if (inPlayer) {
          await tester.tap(findMaterialTooltip('关闭'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('弹幕配置'));
          await tester.pumpAndSettle();
        } else {
          ProviderScope.containerOf(
            tester.element(slider),
            listen: false,
          ).invalidate(settingsControllerProvider);
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(slider).value, saved);
        final zeroRect = tester.getRect(slider);
        await tester.tapAt(Offset(zeroRect.left + 24, zeroRect.center.dy));
        await tester.pumpAndSettle();
        expect(repository.settings.danmakuLineSpacing, 0);
        expect(tester.widget<Slider>(slider).value, 0);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets('top margin slider saves 4-pixel steps (player: $inPlayer)', (
      tester,
    ) async {
      final repository = _SettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            home: Scaffold(
              body: inPlayer
                  ? Builder(
                      builder: (context) => ElevatedButton(
                        onPressed: () => showPlayerSettings(context, tab: 1),
                        child: const Text('弹幕配置'),
                      ),
                    )
                  : const SettingsScreen(category: SettingsCategory.danmaku),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (inPlayer) {
        await tester.tap(find.text('弹幕配置'));
        await tester.pumpAndSettle();
      }
      final slider = find.byWidgetPredicate(
        (widget) => widget is Slider && widget.min == 0 && widget.max == 200,
      );
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, 0);
      expect(tester.widget<Slider>(slider).divisions, 50);
      final rect = tester.getRect(slider);
      final gesture = await tester.startGesture(
        Offset(rect.left + 24, rect.center.dy),
      );
      await gesture.moveTo(Offset(rect.left + rect.width * .4, rect.center.dy));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(repository.settings.danmakuTopMargin, inExclusiveRange(0, 200));
      expect(repository.settings.danmakuTopMargin % 4, 0);
      expect(
        tester.widget<Slider>(slider).value,
        repository.settings.danmakuTopMargin,
      );
      if (inPlayer) {
        await tester.tap(findMaterialTooltip('关闭'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('弹幕配置'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        expect(
          tester.widget<Slider>(slider).value,
          repository.settings.danmakuTopMargin,
        );
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('codec and decoding choices save in a narrow playback page', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final repository = _SettingsRepository();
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
    for (final (label, codec) in const [
      ('H.265 / HEVC', VideoCodecPreference.hevc),
      ('AV1', VideoCodecPreference.av1),
    ]) {
      await chooseSetting(tester, '优先视频编码', label);

      expect(repository.settings.preferredVideoCodec, codec);
      expect(find.text(label), findsOneWidget);
    }
    final software = find.widgetWithText(ChoiceChip, '软件解码');
    await tester.ensureVisible(software);
    await tester.pumpAndSettle();
    await tester.tap(software);
    await tester.pumpAndSettle();
    expect(repository.settings.videoDecoding, VideoDecodingPreference.software);
    expect(tester.widget<ChoiceChip>(software).selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('featured autoplay saves independently of regular autoplay', (
    tester,
  ) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.playback),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final featured = find.widgetWithText(SwitchListTile, '精选／上下滑自动播放');
    await tester.ensureVisible(featured);
    await tester.pumpAndSettle();
    await tester.tap(featured);
    await tester.pumpAndSettle();
    expect(repository.settings.featuredAutoPlay, isFalse);
    expect(repository.settings.autoPlay, isTrue);
    expect(tester.widget<SwitchListTile>(featured).value, isFalse);
    final advance = find.widgetWithText(SwitchListTile, '精选／上下滑自动连播');
    await tester.ensureVisible(advance);
    await tester.pumpAndSettle();
    await tester.tap(advance);
    await tester.pumpAndSettle();
    expect(repository.settings.featuredAutoAdvance, isTrue);
    expect(repository.settings.featuredAutoPlay, isFalse);
    expect(repository.settings.playbackMode, PlaybackMode.pause);
  });

  testWidgets('featured overlay background slider saves 0–100 percent', (
    tester,
  ) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.controls),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final slider = find.byWidgetPredicate(
      (widget) => widget is Slider && widget.divisions == 100,
    );
    await tester.ensureVisible(slider);
    final initial = tester.widget<Slider>(slider);
    expect(initial.min, 0);
    expect(initial.max, 100);
    expect(initial.value, 54);
    for (final opacity in [0.0, 100.0]) {
      final control = tester.widget<Slider>(slider);
      control.onChanged!(opacity);
      await tester.pump();
      expect(find.text('精选／上下滑背景不透明度 · ${opacity.toInt()}%'), findsOneWidget);
      control.onChangeEnd!(opacity);
      await tester.pumpAndSettle();
      expect(repository.settings.featuredOverlayBackgroundOpacity, opacity);
      expect(tester.widget<Slider>(slider).value, opacity);
    }
  });

  testWidgets('default volume saves a continuous dragged value', (
    tester,
  ) async {
    final repository = _SettingsRepository();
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
    final slider = find.byWidgetPredicate(
      (widget) => widget is Slider && widget.divisions == null,
    );
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).divisions, isNull);
    final rect = tester.getRect(slider);
    final gesture = await tester.startGesture(rect.center);
    await gesture.moveTo(Offset(rect.left + rect.width * .38, rect.center.dy));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(repository.settings.defaultVolume, inExclusiveRange(25, 50));
    expect(
      repository.settings.defaultVolume,
      isNot(repository.settings.defaultVolume.roundToDouble()),
    );
    expect(
      tester.widget<Slider>(slider).value,
      repository.settings.defaultVolume,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('cache category exposes persisted image toggle', (tester) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.cache),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('缓存图片'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(repository.settings.cacheImages, isFalse);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
  });
  testWidgets(
    'appearance offers the bundled default font and persists system font',
    (tester) async {
      final repository = _SettingsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('抖音美好体'), findsOneWidget);

      expect(find.text('自动播放'), findsNothing);
      await chooseSetting(tester, '界面字体', '系统默认');

      expect(repository.settings.font, AppFontPreference.system);
      expect(BiliTheme.light().textTheme.bodyMedium?.fontFamily, 'Douyin Sans');
      expect(BiliTheme.dark().textTheme.bodyMedium?.fontFamily, 'Douyin Sans');
      expect(
        BiliTheme.light(font: repository.settings.font)
            .textTheme
            .bodyMedium
            ?.fontFamily,
        isNot('Douyin Sans'),
      );
      await chooseSetting(tester, '界面字体', '抖音美好体');

      expect(repository.settings.font, AppFontPreference.douyinSans);
    },
  );
  testWidgets('default playback speed uses fixed choices including 3.0x', (
    tester,
  ) async {
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.playback),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await chooseSetting(tester, '默认播放倍速', '3.0x');

    expect(repository.settings.defaultPlaybackRate, 3);
    expect(find.widgetWithText(SettingChoice<double>, '3.0x'), findsOneWidget);
    expect(
      tester
          .widget<SettingChoice<double>>(
            find.widgetWithText(SettingChoice<double>, '默认播放倍速'),
          )
          .choices,
      isNot(contains(1.75)),
    );

    expect(tester.takeException(), isNull);
  });
  testWidgets('theme choices wrap at large text and still save changes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final repository = _SettingsRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          builder: AppNoticeHost.builder,
          theme: BiliTheme.light(),
          home: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: SettingsScreen(category: SettingsCategory.appearance),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final width in [320.0, 600.0, 1280.0, 400.0]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
      final reset = find.byKey(const ValueKey('reset-settings'));
      final export = find.byKey(const ValueKey('export-logs'));
      final more = find.byKey(const ValueKey('settings-more'));
      final title = find.byKey(const ValueKey('settings-page-title'));
      for (final button in width < 1200 ? [more] : [reset, export]) {
        expect(button.hitTestable(), findsOneWidget);
        expect(tester.getCenter(button).dy, tester.getCenter(title).dy);
        expect(tester.getRect(button).right, lessThanOrEqualTo(width));
      }
      if (width >= 1200) {
        expect(tester.getRect(reset).overlaps(tester.getRect(export)), isFalse);
      }

      expect(tester.takeException(), isNull);
    }
    final darkChoice = find.widgetWithText(ChoiceChip, '深色');
    await tester.ensureVisible(darkChoice);
    await tester.pumpAndSettle();
    expect(darkChoice.hitTestable(), findsOneWidget);
    final viewport = tester.getRect(
      find.byKey(const PageStorageKey('settings-appearance')),
    );
    final choice = tester.getRect(darkChoice);
    expect(choice.top, greaterThanOrEqualTo(viewport.top));
    expect(choice.bottom, lessThanOrEqualTo(viewport.bottom));
    await tester.tap(darkChoice);
    await tester.pumpAndSettle();
    expect(repository.settings.theme, AppThemePreference.dark);
    final neutral = find.widgetWithText(ChoiceChip, '中性深灰');
    await tester.ensureVisible(neutral);
    await tester.pumpAndSettle();
    await tester.tap(neutral);
    await tester.pumpAndSettle();
    expect(repository.settings.theme, AppThemePreference.darkNeutral);
    expect(tester.widget<ChoiceChip>(neutral).selected, isTrue);
    expect(tester.takeException(), isNull);
  });
  testWidgets('failed save rolls back visible preference and shows feedback', (
    tester,
  ) async {
    final repository = _SettingsRepository()..failSave = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          builder: AppNoticeHost.builder,
          home: const Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final neutral = find.widgetWithText(ChoiceChip, '中性深灰');
    await tester.ensureVisible(neutral);
    await tester.pumpAndSettle();
    await tester.tap(neutral);
    await tester.pumpAndSettle();
    expect(repository.settings.theme, AppThemePreference.system);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '跟随系统'))
          .selected,
      isTrue,
    );
    expect(find.text('设置保存失败，请重试'), findsOneWidget);
  });
}

final class _SettingsRepository implements SettingsRepository {
  AppSettings settings = const AppSettings.defaults();
  bool failSave = false;

  @override
  Future<AppSettings> load() async => settings;

  @override
  Future<void> save(AppSettings value) async {
    if (failSave) throw StateError("disk");
    settings = value;
  }
}
