import 'dart:convert';

import 'package:bilisail/app/platform_defaults.dart';
import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/domain/recommendation_source.dart';
import 'package:bilisail/domain/responsive_layout_settings.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final detected in [true, false]) {
    test(
      'Android follows TV mode until a size is saved (TV detected: $detected)',
      () async {
        final database = AppDatabase(NativeDatabase.memory());
        addTearDown(database.close);
        const android = TargetPlatform.android;
        final repository = SqliteSettingsRepository(
          database,
          defaultDanmakuFontScale: danmakuFontScaleForPlatform(android),
          androidDanmakuDefaults: (
            detectedTelevision: detected,
            televisionScale: danmakuFontScaleForPlatform(
              android,
              television: true,
            ),
          ),
        );
        final automatic = detected ? .85 : .6;
        expect((await repository.load()).danmakuFontScale, automatic);
        await database.writeSetting(
          'preferences.v1',
          '{"danmakuFontScale":"invalid"}',
        );
        final container = ProviderContainer(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(repository),
            settingsDefaultsProvider.overrideWithValue(repository.defaults),
          ],
        );
        addTearDown(container.dispose);
        final loaded = await container.read(settingsControllerProvider.future);
        expect(loaded.danmakuFontScale, automatic);
        final controller = container.read(settingsControllerProvider.notifier);
        Future<void> checkScale(double expected) async {
          expect(
            container
                .read(settingsControllerProvider)
                .requireValue
                .danmakuFontScale,
            expected,
          );
          expect((await repository.load()).danmakuFontScale, expected);
        }

        await controller.setDanmakuOpacity(.7);
        await controller.setAndroidInterfaceMode(AndroidInterfaceMode.standard);
        await checkScale(.6);
        await controller.setAndroidInterfaceMode(
          AndroidInterfaceMode.television,
        );
        await checkScale(.85);
        await controller.setDanmakuFontScale(.6);
        await checkScale(.6);
        await controller.setAndroidInterfaceMode(
          AndroidInterfaceMode.automatic,
        );
        await checkScale(.6);
        await controller.resetToDefaults();
        await checkScale(automatic);
        await controller.setAndroidInterfaceMode(
          AndroidInterfaceMode.television,
        );
        await checkScale(.85);
      },
    );
  }
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.iOS,
  ]) {
    test('reset saves and reloads all defaults for $platform', () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = SqliteSettingsRepository(
        database,
        defaultRecommendationSource: recommendationSourceForPlatform(platform),
        defaultShortcuts: shortcutSettingsForPlatform(platform),
        defaultQuickFavorite: quickFavoriteForPlatform(platform),
        defaultHighEnergyProgressEnabled: highEnergyProgressEnabledForPlatform(
          platform,
        ),
        defaultDanmakuArea: danmakuAreaForPlatform(platform),
        defaultDanmakuFontScale: danmakuFontScaleForPlatform(platform),
        defaultPlayerControlsMode: playerControlsModeForPlatform(platform),
        defaultPlayerDoubleTapAction: playerDoubleTapActionForPlatform(
          platform,
        ),
        defaultVideoCardHoverPlayback: videoCardHoverPlaybackForPlatform(
          platform,
        ),
        defaultHomeCardCoverRatio: homeCardCoverRatioForPlatform(platform),
        defaultFullTextTooltips: fullTextTooltipsForPlatform(platform),
      );
      final expectedHomeRatio = switch (platform) {
        TargetPlatform.android || TargetPlatform.iOS => CardCoverRatio.standard,
        _ => CardCoverRatio.widescreen,
      };
      final customHomeRatio = expectedHomeRatio == CardCoverRatio.standard
          ? CardCoverRatio.widescreen
          : CardCoverRatio.standard;
      final defaults = await repository.load();
      expect(defaults.navigationMode, WorkspaceNavigationMode.singlePage);
      expect(
        defaults.responsiveLayout.cardCoverRatioFor(CardCoverGroup.home),
        expectedHomeRatio,
      );
      await repository.save(defaults);
      final expected = jsonDecode(
        (await database.readSetting('preferences.v1'))!,
      );
      await database.writeSetting('downloads.v1', '{"concurrency":2}');
      await repository.save(
        defaults.copyWith(
          theme: AppThemePreference.dark,
          orientation: AppOrientationPreference.landscape,
          defaultDynamicTab: DynamicPageTab.videoDynamic,
          wideTabAlignment: WideTabAlignment.center,
          navigationMode: WorkspaceNavigationMode.multipleTabs,
          recommendations: defaults.recommendations.copyWith(
            source: RecommendationSource.desktop,
          ),
          responsiveLayout: defaults.responsiveLayout.copyWith(
            playbackSidebarWidth: 420,
            cardCoverRatios: {
              CardCoverGroup.home: customHomeRatio,
              CardCoverGroup.videoDynamic: CardCoverRatio.standard,
              CardCoverGroup.mine: CardCoverRatio.standard,
            },
          ),
          closeTabOnMiddleClick: true,
          closeTabOnRightClick: true,
          closeTabOnDoubleClick: true,
          allowConcurrentPlayback: true,
          playbackTabLimit: 4,
          font: AppFontPreference.installed,
          systemFontFamily: 'Custom font',
          cacheImages: false,
          checkPrereleaseUpdates: true,
          updateMirror: 'https://mirror.example/',
          wheelDampingRatio: .5,
          wheelScrollAnimation: WheelScrollAnimation.spring,
          chromiumScrollCurve: ChromiumScrollCurve.impulse,
          wheelScrollDistanceMultiplier: 4,
          wheelScrollDurationMultiplier: 3,
          autoPlay: false,
          featuredAutoPlay: false,
          featuredAutoAdvance: true,
          androidAudioOutput: defaultAndroidAudioOutput.copyWith(
            driver: AndroidAudioDriver.audiotrack,
            mode: AndroidAudioPerformanceMode.powerSaving,
          ),
          playbackCache: (
            videoForwardMiB: 32,
            videoBackwardMiB: 0,
            liveForwardMiB: 24,
          ),
          autoCollapsePlaybackSidebar: true,
          videoCardHoverPlayback: !defaults.videoCardHoverPlayback,
          fullTextTooltips: !defaults.fullTextTooltips,
          transitionAnimations: false,
          quickFavorite: !defaults.quickFavorite,
          continuousPlayback: true,
          continuousRelatedPlayback: true,
          preferredQuality: 120,
          defaultPlaybackRate: 2,
          rememberPlaybackRate: false,
          defaultVolume: 20,
          rememberVolumeGlobally: true,
          danmakuEnabled: false,
          danmakuArea: .25,
          danmakuFontScale: 1.5,
          danmakuFont: DanmakuFontPreference.system,
          highEnergyProgressEnabled: !defaults.highEnergyProgressEnabled,
          featuredOverlayMode: FeaturedOverlayMode.hidden,
          featuredOverlayBackgroundOpacity: 0,
          playerControlsMode:
              defaults.playerControlsMode == PlayerControlsMode.click
              ? PlayerControlsMode.dynamic
              : PlayerControlsMode.click,
          playerDoubleTapAction:
              defaults.playerDoubleTapAction == PlayerDoubleTapAction.playPause
              ? PlayerDoubleTapAction.toggleFullscreen
              : PlayerDoubleTapAction.playPause,
          danmakuBlockedWords: ['blocked'],
          subtitlePreference: SubtitlePreference.allowAiWhenMuted,
          sponsorBlockMode: SponsorBlockMode.disabled,
          sponsorBlockServerUrl: 'https://example.com/sponsor',
          sponsorBlockBottomPadding: 40,
          sponsorBlockCategories: [],
          shortcuts: const ShortcutSettings.defaults()
              .withEnabled(false)
              .withKeys(ShortcutAction.closeTab, ['MouseForward']),
        ),
      );
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          settingsDefaultsProvider.overrideWithValue(repository.defaults),
        ],
      );
      addTearDown(container.dispose);
      final custom = await container.read(settingsControllerProvider.future);
      expect(custom.responsiveLayout.playbackSidebarWidth, 420);
      expect(
        custom.responsiveLayout.cardCoverRatioFor(CardCoverGroup.home),
        customHomeRatio,
      );

      await container
          .read(settingsControllerProvider.notifier)
          .resetToDefaults();

      expect(
        jsonDecode((await database.readSetting('preferences.v1'))!),
        expected,
      );
      expect(await database.readSetting('downloads.v1'), '{"concurrency":2}');
      void expectPlatformDefaults(AppSettings settings) {
        expect(
          settings.shortcuts.keysFor(ShortcutAction.closeTab),
          defaults.shortcuts.keysFor(ShortcutAction.closeTab),
        );
        expect(
          settings.shortcuts.keysFor(ShortcutAction.nextTab),
          defaults.shortcuts.keysFor(ShortcutAction.nextTab),
        );
        expect(settings.theme, AppThemePreference.system);
        expect(settings.font, AppFontPreference.douyinSans);
        expect(settings.autoCollapsePlaybackSidebar, isFalse);
        expect(settings.rememberPlaybackRate, isTrue);
        expect(settings.subtitlePreference, SubtitlePreference.off);
        expect(settings.featuredOverlayMode, FeaturedOverlayMode.shown);
        expect(settings.featuredOverlayBackgroundOpacity, 54);
        expect(settings.featuredAutoPlay, isTrue);
        expect(settings.featuredAutoAdvance, isFalse);
        expect(settings.defaultDynamicTab, DynamicPageTab.dynamic);
        expect(settings.wideTabAlignment, WideTabAlignment.left);
        expect(settings.responsiveLayout.playbackSidebarWidth, 380);
        expect(settings.checkPrereleaseUpdates, isFalse);
        expect(settings.updateMirror, isEmpty);
        expect(settings.navigationMode, defaults.navigationMode);
        expect(settings.playbackTabLimit, 16);
        expect(
          settings.recommendations.source,
          defaults.recommendations.source,
        );
        expect(
          CardCoverGroup.values.map(
            settings.responsiveLayout.cardCoverRatioFor,
          ),
          [
            expectedHomeRatio,
            CardCoverRatio.widescreen,
            CardCoverRatio.widescreen,
          ],
        );
        expect(settings.closeTabOnMiddleClick, isFalse);
        expect(settings.closeTabOnRightClick, isFalse);
        expect(settings.closeTabOnDoubleClick, isFalse);
        expect(settings.danmakuArea, defaults.danmakuArea);
        expect(settings.danmakuFontScale, defaults.danmakuFontScale);
        expect(settings.danmakuFont, DanmakuFontPreference.douyinSans);
        expect(settings.danmakuFontFamily, 'Douyin Sans');
        expect(settings.androidAudioOutput, defaultAndroidAudioOutput);
        expect(settings.playerControlsMode, defaults.playerControlsMode);
        expect(settings.quickFavorite, quickFavoriteForPlatform(platform));
        expect(
          settings.playerDoubleTapAction,
          playerDoubleTapActionForPlatform(platform),
        );
        expect(
          settings.fullTextTooltips,
          fullTextTooltipsForPlatform(platform),
        );
        expect(settings.transitionAnimations, isTrue);
        expect(
          settings.videoCardHoverPlayback,
          defaults.videoCardHoverPlayback,
        );
        expect(
          settings.highEnergyProgressEnabled,
          defaults.highEnergyProgressEnabled,
        );
        expect(settings.shortcuts.toJson(), defaults.shortcuts.toJson());
      }

      expectPlatformDefaults(
        container.read(settingsControllerProvider).requireValue,
      );
      container.invalidate(settingsControllerProvider);
      expectPlatformDefaults(
        await container.read(settingsControllerProvider.future),
      );
    });
  }
}
