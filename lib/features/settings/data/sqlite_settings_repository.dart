import 'dart:convert';

import '../../../domain/playback_rates.dart';

import '../../../domain/content_filter.dart';
import '../../../domain/recommendation_settings.dart';
import '../../../domain/responsive_layout_settings.dart';

import '../../../core/storage/app_database.dart';
import '../domain/app_settings.dart';
import '../domain/app_update.dart';
import '../domain/shortcut_settings.dart';
import '../domain/settings_repository.dart';

// Missing preferences (including legacy recommendation-only playback) are
// reconstructed from the original switches by AppSettings.
VideoContinuation? _readVideoContinuation(Object? value) {
  if (value is! Map<String, Object?>) return null;
  Set<VideoContinuationSource>? sources(Object? values) {
    if (values is! List) return null;
    final result = <VideoContinuationSource>{};
    for (final name in values) {
      final source = VideoContinuationSource.values
          .where((s) => s.name == name)
          .firstOrNull;
      if (source != null) result.add(source);
    }
    return values.isNotEmpty && result.isEmpty ? null : result;
  }

  return VideoContinuation(
    order: sources(value['order']) ?? VideoContinuationSource.values,
    enabled:
        sources(value['enabled']) ?? const VideoContinuation.defaults().enabled,
    allowLeavingQueue: value['allowLeavingQueue'] == true,
  );
}

class SqliteSettingsRepository
    implements SettingsRepository, QuickSetupRepository, FontMigrationStore {
  static const _quickSetupKey = 'onboarding.quickSetup.v1';

  @override
  Future<QuickSetupEntry> quickSetupEntry() async {
    final value = await database.readSetting(_quickSetupKey);
    if (QuickSetupOutcome.values.any((status) => status.name == value)) {
      return QuickSetupEntry.handled;
    }
    return await database.readSetting(_snapshotKey) == null
        ? QuickSetupEntry.firstUse
        : QuickSetupEntry.upgrade;
  }

  @override
  Future<void> finishQuickSetup(
    QuickSetupOutcome outcome,
    AppSettings? changes,
  ) => database.transaction(() async {
    if (outcome == QuickSetupOutcome.completed && changes != null) {
      await save(changes);
    }
    await database.writeSetting(_quickSetupKey, outcome.name);
  });

  static const _snapshotKey = 'preferences.v1';
  static const _snapshotVersion = 108;
  static const _firstNeutralThemeVersion = 97;
  static const _firstMobileQualityVersion = 87;
  static const _fontMigrationKey = 'onboarding.removedHarmonyOsSans.v1';

  @override
  Future<Set<MigratedFont>> pendingFontMigration() async {
    final names = await database.readSetting(_fontMigrationKey);
    if (names == null || names.isEmpty) return const {};
    final pending = names.split(',');
    return MigratedFont.values
        .where((font) => pending.contains(font.name))
        .toSet();
  }

  @override
  Future<void> markFontMigrationShown() =>
      database.writeSetting(_fontMigrationKey, '');

  SqliteSettingsRepository(
    this.database, {
    this.defaultNavigationMode = AppSettings.defaultNavigationMode,
    this.defaultOrientation = AppOrientationPreference.automatic,
    this.defaultRecommendationSource = RecommendationSource.web,
    this.defaultMobileMiniPlayerMode = MobileMiniPlayerMode.inApp,
    this.defaultQuickFavorite = false,
    this.defaultHighEnergyProgressEnabled = false,
    this.defaultDanmakuArea = 0.75,
    this.defaultDanmakuFontScale = 1.0,
    this.androidDanmakuDefaults,
    this.defaultPlayerControlsMode = PlayerControlsMode.click,
    this.defaultPlayerDoubleTapAction = PlayerDoubleTapAction.toggleFullscreen,
    this.defaultVideoCardHoverPlayback = true,
    this.defaultFullTextTooltips = true,
    this.defaultShortcuts = const ShortcutSettings.defaults(),
    CardCoverRatio defaultHomeCardCoverRatio = CardCoverRatio.widescreen,
  }) : _defaultResponsiveLayout = ResponsiveLayoutSettings(
         cardCoverRatios: {CardCoverGroup.home: defaultHomeCardCoverRatio},
       );
  final AppDatabase database;
  final WorkspaceNavigationMode defaultNavigationMode;
  final AppOrientationPreference defaultOrientation;
  final RecommendationSource defaultRecommendationSource;
  final MobileMiniPlayerMode defaultMobileMiniPlayerMode;
  final bool defaultQuickFavorite;
  final bool defaultHighEnergyProgressEnabled;
  final double defaultDanmakuArea;
  final double defaultDanmakuFontScale;
  final AndroidDanmakuDefaults? androidDanmakuDefaults;
  final PlayerControlsMode defaultPlayerControlsMode;
  final PlayerDoubleTapAction defaultPlayerDoubleTapAction;
  final bool defaultVideoCardHoverPlayback;
  final bool defaultFullTextTooltips;
  final ShortcutSettings defaultShortcuts;
  final ResponsiveLayoutSettings _defaultResponsiveLayout;

  AppSettings get defaults => AppSettings.defaults(
    shortcuts: defaultShortcuts,
    recommendations: RecommendationSettings.defaults(
      source: defaultRecommendationSource,
    ),
    navigationMode: defaultNavigationMode,
    orientation: defaultOrientation,
    responsiveLayout: _defaultResponsiveLayout,
    mobileMiniPlayerMode: defaultMobileMiniPlayerMode,
    quickFavorite: defaultQuickFavorite,
    highEnergyProgressEnabled: defaultHighEnergyProgressEnabled,
    danmakuArea: defaultDanmakuArea,
    danmakuFontScale: defaultDanmakuFontScale,
    androidDanmakuDefaults: androidDanmakuDefaults,
    playerControlsMode: defaultPlayerControlsMode,
    playerDoubleTapAction: defaultPlayerDoubleTapAction,
    videoCardHoverPlayback: defaultVideoCardHoverPlayback,
    fullTextTooltips: defaultFullTextTooltips,
  );

  @override
  Future<AppSettings> load() => database.transaction(() async {
    final value = await database.readSetting(_snapshotKey);
    if (value == null) {
      return defaults;
    }
    final Object? decoded = jsonDecode(value);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Invalid settings snapshot');
    }
    bool boolean(String key, bool fallback) =>
        decoded[key] is bool ? decoded[key] as bool : fallback;
    int integer(String key, int fallback) =>
        decoded[key] is int ? decoded[key] as int : fallback;
    double number(String key, double fallback) {
      final value = decoded[key];
      return value is num ? value.toDouble() : fallback;
    }

    List<String> strings(String key, List<String> fallback) {
      final value = decoded[key];
      return value is List ? value.whereType<String>().toList() : fallback;
    }

    final version = integer('schemaVersion', 0);
    if (version < _firstNeutralThemeVersion &&
        decoded['theme'] == 'darkAmoled') {
      decoded['theme'] = AppThemePreference.darkNeutral.name;
    }
    // Seed both mobile preferences before any migration advances the version.
    if (version < _firstMobileQualityVersion) {
      if (decoded['preferredQuality'] case final int quality) {
        decoded['preferredMobileQuality'] ??= quality;
      }
      if (decoded['preferredLiveQuality'] case final int live) {
        decoded['preferredMobileLiveQuality'] ??=
            live == AppSettings.networkLiveQuality
            ? AppSettings.originalLiveQuality
            : live;
      }
    }
    // Match only the removed bundled option, never an installed family name.
    const fontFields = {
      'font': MigratedFont.interface,
      'danmakuFont': MigratedFont.danmaku,
      'subtitleFont': MigratedFont.subtitle,
    };
    final migrated = <String>[];
    for (final field in fontFields.entries) {
      if (decoded[field.key] != 'harmonyOsSans') continue;
      decoded[field.key] = AppFontPreference.douyinSans.name;
      migrated.add(field.value.name);
    }
    if (migrated.isNotEmpty) {
      if (version < _snapshotVersion) {
        decoded['schemaVersion'] = _snapshotVersion;
      }
      await database.writeSetting(_snapshotKey, jsonEncode(decoded));
      await database.writeSetting(_fontMigrationKey, migrated.join(','));
    }

    final danmakuArea = number('danmakuArea', defaultDanmakuArea);
    final danmakuFontScale = switch (decoded['danmakuFontScale']) {
      final num scale
          when scale.isFinite &&
              (androidDanmakuDefaults == null ||
                  (scale >= .2 && scale <= 1.5)) =>
        scale.toDouble(),
      _ => null,
    };
    return AppSettings(
      commentFilter: ContentFilter.fromJson(decoded['commentFilter']),
      dynamicFilter: ContentFilter.fromJson(decoded['dynamicFilter']),
      recommendations: RecommendationSettings.fromJson(
        decoded['recommendations'],
        defaultSource: defaultRecommendationSource,
      ),
      navigationMode:
          WorkspaceNavigationMode.values
              .where((item) => item.name == decoded['navigationMode'])
              .firstOrNull ??
          defaultNavigationMode,
      androidInterfaceMode:
          AndroidInterfaceMode.values
              .where((item) => item.name == decoded['androidInterfaceMode'])
              .firstOrNull ??
          AndroidInterfaceMode.automatic,
      tvResourceMode:
          TvResourceMode.values
              .where((item) => item.name == decoded['tvResourceMode'])
              .firstOrNull ??
          TvResourceMode.automatic,
      tvSafeInsetPercent: integer(
        'tvSafeInsetPercent',
        AppSettings.defaultTvSafeInsetPercent,
      ),
      shortcuts: ShortcutSettings.fromJson(
        decoded['shortcuts'],
        useAppleDefaults: defaultShortcuts.useAppleDefaults,
        desktopShortcuts: defaultShortcuts.desktopShortcuts,
      ),
      sidebarStyle:
          SidebarStyle.values
              .where((item) => item.name == decoded['sidebarStyle'])
              .firstOrNull ??
          AppSettings.defaultSidebarStyle,
      wideTabAlignment:
          WideTabAlignment.values
              .where((item) => item.name == decoded['wideTabAlignment'])
              .firstOrNull ??
          AppSettings.defaultWideTabAlignment,
      navigationBarMode:
          NavigationBarMode.values
              .where((item) => item.name == decoded['navigationBarMode'])
              .firstOrNull ??
          NavigationBarMode.automatic,
      hiddenHomeTabs: switch (decoded['hiddenHomeTabs']) {
        final List<Object?> names => {
          for (final tab in HomeTab.optional)
            if (names.contains(tab.name)) tab,
        },
        _ => {if (!boolean('showFeaturedNavigation', true)) HomeTab.featured},
      },
      homeTabOrder: HomeTabOrder.fromJson(decoded['homeTabOrder']),
      showSidebarInPlaybackTabs: boolean('showSidebarInPlaybackTabs', false),
      fullTextTooltips: boolean('fullTextTooltips', defaultFullTextTooltips),
      sidebarCollapsed: boolean('sidebarCollapsed', false),
      predictiveBackEnabled: boolean('predictiveBackEnabled', true),
      recognizeClipboardLinks: boolean('recognizeClipboardLinks', true),
      transitionAnimations: boolean('transitionAnimations', true),
      responsiveLayout: _responsiveLayout(decoded['responsiveLayout']),
      defaultDynamicTab:
          DynamicPageTab.values
              .where((item) => item.name == decoded['defaultDynamicTab'])
              .firstOrNull ??
          DynamicPageTab.dynamic,
      allowConcurrentPlayback: boolean('allowConcurrentPlayback', false),
      playbackTabLimit: integer(
        'playbackTabLimit',
        AppSettings.defaultPlaybackTabLimit,
      ),
      closeTabOnMiddleClick: boolean('closeTabOnMiddleClick', false),
      closeTabOnRightClick: boolean('closeTabOnRightClick', false),
      closeTabOnDoubleClick: boolean('closeTabOnDoubleClick', false),
      cacheImages: boolean('cacheImages', true),
      recordSearchHistory: boolean('recordSearchHistory', true),
      checkPrereleaseUpdates: boolean('checkPrereleaseUpdates', false),
      updateMirror: normalizeUpdateMirror(decoded['updateMirror']) ?? '',
      wheelDampingRatio: number('wheelDampingRatio', 1.3),
      wheelScrollAnimation:
          WheelScrollAnimation.values
              .where((item) => item.name == decoded['wheelScrollAnimation'])
              .firstOrNull ??
          defaultWheelScrollAnimation,
      chromiumScrollCurve:
          ChromiumScrollCurve.values
              .where((item) => item.name == decoded['chromiumScrollCurve'])
              .firstOrNull ??
          ChromiumScrollCurve.easeInOut,
      wheelScrollDistanceMultiplier: number('wheelScrollDistanceMultiplier', 1),
      wheelScrollDurationMultiplier: number(
        'wheelScrollDurationMultiplier',
        defaultWheelScrollDurationMultiplier,
      ),
      systemFontFamily: decoded['systemFontFamily'] is String
          ? decoded['systemFontFamily'] as String
          : '',
      danmakuSystemFontFamily: decoded['danmakuSystemFontFamily'] is String
          ? decoded['danmakuSystemFontFamily'] as String
          : '',
      interfaceScale: InterfaceScalePreference.fromPercent(
        decoded['interfaceScalePercent'],
      ),
      font:
          AppFontPreference.values
              .where((item) => item.name == decoded['font'])
              .firstOrNull ??
          AppSettings.defaultFont,
      theme:
          AppThemePreference.values
              .where((item) => item.name == decoded['theme'])
              .firstOrNull ??
          AppThemePreference.system,
      orientation:
          AppOrientationPreference.values
              .where((item) => item.name == decoded['orientation'])
              .firstOrNull ??
          defaultOrientation,
      fullScreenDirection:
          FullScreenDirection.values
              .where((item) => item.name == decoded['fullScreenDirection'])
              .firstOrNull ??
          FullScreenDirection.automatic,
      appIcon:
          AppIconPreference.values
              .where((item) => item.name == decoded['appIcon'])
              .firstOrNull ??
          AppIconPreference.bilisail,
      danmakuEnabled: boolean('danmakuEnabled', true),
      keepLiveSuperChats: boolean('keepLiveSuperChats', false),
      danmakuShowVip: boolean('danmakuShowVip', true),
      danmakuOpacity: number('danmakuOpacity', 0.8),
      danmakuSendStyle: (
        colorful: boolean('danmakuSendColorful', false),
        mode: switch (decoded['danmakuSendMode']) {
          final int mode => mode,
          _ => 1,
        },
        color: switch (decoded['danmakuSendColor']) {
          final int color => color,
          _ => 0xffffff,
        },
      ),
      danmakuFontScale: danmakuFontScale ?? defaultDanmakuFontScale,
      androidDanmakuDefaults: danmakuFontScale == null
          ? androidDanmakuDefaults
          : null,
      autoPlay: boolean('autoPlay', true),
      featuredAutoPlay: boolean('featuredAutoPlay', true),
      featuredAutoAdvance: boolean('featuredAutoAdvance', false),
      backgroundPlayback: boolean('backgroundPlayback', true),
      windowsMediaControls: boolean('windowsMediaControls', true),
      mobileMiniPlayerMode:
          MobileMiniPlayerMode.values
              .where((mode) => mode.name == decoded['mobileMiniPlayerMode'])
              .firstOrNull ??
          defaultMobileMiniPlayerMode,
      autoMiniPlayerOnBack: boolean('autoMiniPlayerOnBack', false),
      allowAudioMixing: boolean('allowAudioMixing', false),
      defaultShowComments: boolean('defaultShowComments', false),
      autoCollapsePlaybackSidebar: boolean(
        'autoCollapsePlaybackSidebar',
        false,
      ),
      videoCardHoverPlayback: boolean(
        'videoCardHoverPlayback',
        defaultVideoCardHoverPlayback,
      ),
      continuousPlayback: boolean(
        'continuousPlayback',
        decoded['playbackMode'] == PlaybackMode.continuous.name,
      ),
      continuousRelatedPlayback: boolean('continuousRelatedPlayback', false),
      videoContinuation: _readVideoContinuation(decoded['videoContinuation']),
      playbackMode: decoded.containsKey('playbackMode')
          ? PlaybackMode.values
                    .where((mode) => mode.name == decoded['playbackMode'])
                    .firstOrNull ??
                PlaybackMode.pause
          : null,
      resumePlayback: boolean('resumePlayback', true),
      playbackProgressReporting:
          PlaybackProgressReporting.values
              .where(
                (item) => item.name == decoded['playbackProgressReporting'],
              )
              .firstOrNull ??
          PlaybackProgressReporting.automatic,
      showCollapsedProgress: boolean('showCollapsedProgress', true),
      quickFavorite: boolean('quickFavorite', defaultQuickFavorite),
      highEnergyProgressEnabled: boolean(
        'highEnergyProgressEnabled',
        defaultHighEnergyProgressEnabled,
      ),
      playerControlsMode:
          PlayerControlsMode.values
              .where((item) => item.name == decoded['playerControlsMode'])
              .firstOrNull ??
          defaultPlayerControlsMode,
      playerDoubleTapAction:
          PlayerDoubleTapAction.values
              .where((item) => item.name == decoded['playerDoubleTapAction'])
              .firstOrNull ??
          defaultPlayerDoubleTapAction,
      featuredOverlayMode:
          FeaturedOverlayMode.values
              .where((mode) => mode.name == decoded['featuredOverlayMode'])
              .firstOrNull ??
          defaults.featuredOverlayMode,
      featuredOverlayBackgroundOpacity: number(
        'featuredOverlayBackgroundOpacity',
        defaults.featuredOverlayBackgroundOpacity,
      ),
      preferredQuality: switch (decoded['preferredQuality']) {
        final int quality => quality,
        _ => 80,
      },
      preferredLiveQuality: switch (decoded['preferredLiveQuality']) {
        final int quality => quality,
        _ => AppSettings.networkLiveQuality,
      },
      preferredMobileQuality: integer('preferredMobileQuality', 80),
      preferredMobileLiveQuality: integer(
        'preferredMobileLiveQuality',
        AppSettings.originalLiveQuality,
      ),
      preferredVideoCodec:
          VideoCodecPreference.values
              .where((item) => item.name == decoded['preferredVideoCodec'])
              .firstOrNull ??
          VideoCodecPreference.h264,
      liveStreamPreference: LiveStreamPreference.fromJson(
        decoded['liveStreamPreference'],
      ),
      preferredAudioQuality:
          AudioQualityPreference.values
              .where((item) => item.name == decoded['preferredAudioQuality'])
              .firstOrNull ??
          AudioQualityPreference.aac192,
      directedTrafficEnabled: boolean('directedTrafficEnabled', false),
      mediaCdn:
          MediaCdnPreference.values
              .where((item) => item.name == decoded['mediaCdn'])
              .firstOrNull ??
          MediaCdnPreference.automatic,
      superResolution:
          SuperResolution.values
              .where((item) => item.name == decoded['superResolution'])
              .firstOrNull ??
          SuperResolution.off,
      animeOnlySuperResolution: boolean('animeOnlySuperResolution', true),
      frameInterpolation: boolean('frameInterpolation', false),
      videoDecoding:
          VideoDecodingPreference.values
              .where((item) => item.name == decoded['videoDecoding'])
              .firstOrNull ??
          VideoDecodingPreference.automatic,
      windowsHdrSwitch:
          WindowsHdrSwitch.values
              .where((item) => item.name == decoded['windowsHdrSwitch'])
              .firstOrNull ??
          WindowsHdrSwitch.off,
      // Unknown or retired backends fall back without resetting the snapshot.
      playbackBackend:
          PlaybackBackendPreference.values
              .where((item) => item.name == decoded['playbackBackend'])
              .firstOrNull ??
          PlaybackBackendPreference.mediaKit,
      androidAudioOutput: _androidAudioOutput(decoded),
      nativeVideoLayer: boolean(
        'nativeVideoLayer',
        AppSettings.defaultNativeVideoLayer,
      ),
      androidVideoOutput:
          AndroidVideoOutputPreference.values
              .where((item) => item.name == decoded['androidVideoOutput'])
              .firstOrNull ??
          AppSettings.defaultAndroidVideoOutput,
      playbackCache: (
        videoForwardMiB: integer(
          'videoForwardCacheMiB',
          AppSettings.defaultPlaybackCache.videoForwardMiB,
        ),
        videoBackwardMiB: integer(
          'videoBackwardCacheMiB',
          AppSettings.defaultPlaybackCache.videoBackwardMiB,
        ),
        liveForwardMiB: integer(
          'liveForwardCacheMiB',
          AppSettings.defaultPlaybackCache.liveForwardMiB,
        ),
      ),
      defaultPlaybackRate: number('defaultPlaybackRate', 1.0),
      playbackRates: PlaybackRates.fromJson(decoded['playbackRates']),
      rememberPlaybackRate: boolean('rememberPlaybackRate', true),
      fullscreenSwipeControls: boolean('fullscreenSwipeControls', true),
      swipeVolumeTarget:
          SwipeVolumeTarget.values.asNameMap()[decoded['swipeVolumeTarget']] ??
          SwipeVolumeTarget.system,
      playerFullscreenGestureReverse: boolean(
        'playerFullscreenGestureReverse',
        false,
      ),
      playerFullscreenGesture: boolean('playerFullscreenGesture', true),
      playerShrinkVideo: boolean('playerShrinkVideo', true),
      defaultVolume: number('defaultVolume', 100.0),
      rememberVolumeGlobally: boolean('rememberVolumeGlobally', false),
      audioNormalization:
          AudioNormalizationMode.values
              .where((item) => item.name == decoded['audioNormalization'])
              .firstOrNull ??
          AudioNormalizationMode.off,
      danmakuArea: danmakuArea.isFinite ? danmakuArea : defaultDanmakuArea,
      danmakuTopMargin: number('danmakuTopMargin', 0),
      danmakuLineSpacing: number('danmakuLineSpacing', 5),
      danmakuSpeed: number('danmakuSpeed', 1.0),
      danmakuMaxPerSecond: number('danmakuMaxPerSecond', 20.0).isFinite
          ? number('danmakuMaxPerSecond', 20.0).toInt()
          : 20,
      danmakuScrollEnabled: boolean('danmakuScrollEnabled', true),
      danmakuMaxOnScreen: number('danmakuMaxOnScreen', 0).isFinite
          ? number('danmakuMaxOnScreen', 0).clamp(0, 120).toInt()
          : 0,
      danmakuTopEnabled: boolean('danmakuTopEnabled', true),
      danmakuBottomEnabled: boolean('danmakuBottomEnabled', true),
      danmakuFont:
          DanmakuFontPreference.values
              .where((v) => v.name == decoded['danmakuFont'])
              .firstOrNull ??
          defaults.danmakuFont,
      danmakuBold: boolean('danmakuBold', false),
      danmakuStyle:
          DanmakuStylePreference.values
              .where((v) => v.name == decoded['danmakuStyle'])
              .firstOrNull ??
          DanmakuStylePreference.shadow,
      danmakuInteractionEnabled: boolean('danmakuInteractionEnabled', false),
      danmakuMergeDuplicates: boolean('danmakuMergeDuplicates', false),
      danmakuBlockColored: boolean('danmakuBlockColored', false),
      danmakuMinimumWeight: number('danmakuMinimumWeight', 0).isFinite
          ? number('danmakuMinimumWeight', 0).toInt()
          : 0,
      danmakuOffset: Duration(
        milliseconds: number('danmakuOffsetMs', 0).isFinite
            ? number('danmakuOffsetMs', 0).clamp(-60000, 60000).toInt()
            : 0,
      ),
      danmakuBlockedWords: strings('danmakuBlockedWords', const []),
      subtitlePreference:
          !decoded.containsKey('subtitlePreference') &&
              boolean('subtitlesEnabled', false)
          ? SubtitlePreference.preferNonAi
          : SubtitlePreference.values
                    .where((p) => p.name == decoded['subtitlePreference'])
                    .firstOrNull ??
                defaults.subtitlePreference,
      subtitleFont:
          SubtitleFontPreference.values
              .where((font) => font.name == decoded['subtitleFont'])
              .firstOrNull ??
          defaults.subtitleFont,
      subtitleSystemFontFamily: decoded['subtitleSystemFontFamily'] is String
          ? decoded['subtitleSystemFontFamily'] as String
          : '',
      subtitleFontScale: number('subtitleFontScale', 1.0),
      subtitleBackgroundOpacity: number('subtitleBackgroundOpacity', 0.45),
      subtitleBottomPadding: number('subtitleBottomPadding', 24.0),
      sponsorBlockMode:
          SponsorBlockMode.values
              .where((item) => item.name == decoded['sponsorBlockMode'])
              .firstOrNull ??
          const AppSettings.defaults().sponsorBlockMode,
      sponsorBlockServerUrl: decoded['sponsorBlockServerUrl'] is String
          ? decoded['sponsorBlockServerUrl'] as String
          : defaults.sponsorBlockServerUrl,
      autoSkipPgcIntroOutro: boolean(
        'autoSkipPgcIntroOutro',
        defaults.autoSkipPgcIntroOutro,
      ),
      sponsorBlockCategories: strings(
        'sponsorBlockCategories',
        AppSettings.supportedSponsorCategories,
      ),
      sponsorBlockBottomPadding: number(
        'sponsorBlockBottomPadding',
        defaults.sponsorBlockBottomPadding,
      ),
    ).normalized();
  });

  @override
  Future<void> save(AppSettings settings) {
    final value = settings.normalized();
    return database.writeSetting(
      _snapshotKey,
      jsonEncode({
        'schemaVersion': _snapshotVersion,
        'appIcon': value.appIcon.name,
        'recommendations': value.recommendations.toJson(),
        'commentFilter': value.commentFilter.toJson(),
        'dynamicFilter': value.dynamicFilter.toJson(),
        'navigationBarMode': value.navigationBarMode.name,
        'hiddenHomeTabs': [for (final tab in value.hiddenHomeTabs) tab.name],
        'homeTabOrder': value.homeTabOrder.toJson(),
        'showSidebarInPlaybackTabs': value.showSidebarInPlaybackTabs,
        'fullTextTooltips': value.fullTextTooltips,
        'sidebarStyle': value.sidebarStyle.name,
        'wideTabAlignment': value.wideTabAlignment.name,
        'sidebarCollapsed': value.sidebarCollapsed,
        'responsiveLayout': {
          'videoGridMinWidths': value.responsiveLayout.videoGridMinWidths,
          'cardCoverRatios': {
            for (final group in CardCoverGroup.values)
              group.name: value.responsiveLayout.cardCoverRatioFor(group).name,
          },
          'navigationBarBreakpoint':
              value.responsiveLayout.navigationBarBreakpoint,
          'sidebarExpandedWidth': value.responsiveLayout.sidebarExpandedWidth,
          'playbackSplitStyles': {
            for (final page in PlaybackSplitPage.values)
              page.name: value.responsiveLayout
                  .playbackSplitStyleFor(page)
                  .name,
          },
          'playbackSideBySideWidth':
              value.responsiveLayout.playbackSideBySideWidth,
          // Keep the original preference key when sharing the width.
          'videoSidebarWidth': value.responsiveLayout.playbackSidebarWidth,
          'articleWidthFraction': value.responsiveLayout.articleWidthFraction,
        },
        'defaultDynamicTab': value.defaultDynamicTab.name,
        'fullscreenSwipeControls': value.fullscreenSwipeControls,
        'swipeVolumeTarget': value.swipeVolumeTarget.name,
        'playerFullscreenGestureReverse': value.playerFullscreenGestureReverse,
        'playerFullscreenGesture': value.playerFullscreenGesture,
        'playerShrinkVideo': value.playerShrinkVideo,
        'navigationMode': value.navigationMode.name,
        'androidInterfaceMode': value.androidInterfaceMode.name,
        'tvResourceMode': value.tvResourceMode.name,
        'tvSafeInsetPercent': value.tvSafeInsetPercent,
        'predictiveBackEnabled': value.predictiveBackEnabled,
        'recognizeClipboardLinks': value.recognizeClipboardLinks,
        'transitionAnimations': value.transitionAnimations,
        'closeTabOnMiddleClick': value.closeTabOnMiddleClick,
        'closeTabOnRightClick': value.closeTabOnRightClick,
        'closeTabOnDoubleClick': value.closeTabOnDoubleClick,
        'allowConcurrentPlayback': value.allowConcurrentPlayback,
        'playbackTabLimit': value.playbackTabLimit,
        'cacheImages': value.cacheImages,
        'recordSearchHistory': value.recordSearchHistory,
        'checkPrereleaseUpdates': value.checkPrereleaseUpdates,
        'updateMirror': normalizeUpdateMirror(value.updateMirror) ?? '',
        'wheelDampingRatio': value.wheelDampingRatio,
        'wheelScrollAnimation': value.wheelScrollAnimation.name,
        'chromiumScrollCurve': value.chromiumScrollCurve.name,
        'wheelScrollDistanceMultiplier': value.wheelScrollDistanceMultiplier,
        'wheelScrollDurationMultiplier': value.wheelScrollDurationMultiplier,
        'shortcuts': value.shortcuts.toJson(),
        'theme': value.theme.name,
        'orientation': value.orientation.name,
        'fullScreenDirection': value.fullScreenDirection.name,
        'font': value.font.name,
        'interfaceScalePercent': value.interfaceScale.percent,
        'systemFontFamily': value.systemFontFamily,
        'danmakuSystemFontFamily': value.danmakuSystemFontFamily,
        'danmakuEnabled': value.danmakuEnabled,
        'keepLiveSuperChats': value.keepLiveSuperChats,
        'danmakuOpacity': value.danmakuOpacity,
        'danmakuSendMode': value.danmakuSendStyle.mode,
        'danmakuSendColor': value.danmakuSendStyle.color,
        'danmakuSendColorful': value.danmakuSendStyle.colorful,
        'danmakuShowVip': value.danmakuShowVip,
        if (value.androidDanmakuDefaults == null)
          'danmakuFontScale': value.danmakuFontScale,
        'autoPlay': value.autoPlay,
        'featuredAutoPlay': value.featuredAutoPlay,
        'featuredAutoAdvance': value.featuredAutoAdvance,
        'backgroundPlayback': value.backgroundPlayback,
        'windowsMediaControls': value.windowsMediaControls,
        'mobileMiniPlayerMode': value.mobileMiniPlayerMode.name,
        'autoMiniPlayerOnBack': value.autoMiniPlayerOnBack,
        'allowAudioMixing': value.allowAudioMixing,
        'defaultShowComments': value.defaultShowComments,
        'autoCollapsePlaybackSidebar': value.autoCollapsePlaybackSidebar,
        'videoCardHoverPlayback': value.videoCardHoverPlayback,
        'continuousPlayback': value.continuousPlayback,
        'continuousRelatedPlayback': value.continuousRelatedPlayback,
        if (!value.videoContinuation.relatedAtEndOnly)
          'videoContinuation': {
            'order': value.videoContinuation.order
                .map((item) => item.name)
                .toList(),
            'enabled': value.videoContinuation.active
                .map((item) => item.name)
                .toList(),
            'allowLeavingQueue': value.videoContinuation.allowLeavingQueue,
          },
        'playbackMode': value.playbackMode.name,
        'resumePlayback': value.resumePlayback,
        'playbackProgressReporting': value.playbackProgressReporting.name,
        'showCollapsedProgress': value.showCollapsedProgress,
        'quickFavorite': value.quickFavorite,
        'highEnergyProgressEnabled': value.highEnergyProgressEnabled,
        'playerControlsMode': value.playerControlsMode.name,
        'playerDoubleTapAction': value.playerDoubleTapAction.name,
        'featuredOverlayMode': value.featuredOverlayMode.name,
        'featuredOverlayBackgroundOpacity':
            value.featuredOverlayBackgroundOpacity,
        'preferredQuality': value.preferredQuality,
        'preferredLiveQuality': value.preferredLiveQuality,
        'preferredMobileQuality': value.preferredMobileQuality,
        'preferredMobileLiveQuality': value.preferredMobileLiveQuality,
        'liveStreamPreference': value.liveStreamPreference.toJson(),
        'preferredAudioQuality': value.preferredAudioQuality.name,
        'preferredVideoCodec': value.preferredVideoCodec.name,
        'mediaCdn': value.mediaCdn.name,
        'directedTrafficEnabled': value.directedTrafficEnabled,
        'superResolution': value.superResolution.name,
        'animeOnlySuperResolution': value.animeOnlySuperResolution,
        'frameInterpolation': value.frameInterpolation,
        'videoDecoding': value.videoDecoding.name,
        'windowsHdrSwitch': value.windowsHdrSwitch.name,
        'androidAudioDriver': value.androidAudioOutput.driver.name,
        'androidAudioPerformanceMode': value.androidAudioOutput.mode.name,
        'androidVideoOutput': value.androidVideoOutput.name,
        'nativeVideoLayer': value.nativeVideoLayer,
        'videoForwardCacheMiB': value.playbackCache.videoForwardMiB,
        'videoBackwardCacheMiB': value.playbackCache.videoBackwardMiB,
        'liveForwardCacheMiB': value.playbackCache.liveForwardMiB,
        'playbackBackend': value.playbackBackend.name,
        'defaultPlaybackRate': value.defaultPlaybackRate,
        'playbackRates': value.playbackRates,
        'rememberPlaybackRate': value.rememberPlaybackRate,
        'defaultVolume': value.defaultVolume,
        'rememberVolumeGlobally': value.rememberVolumeGlobally,
        'audioNormalization': value.audioNormalization.name,
        'danmakuArea': value.danmakuArea,
        'danmakuTopMargin': value.danmakuTopMargin,
        'danmakuLineSpacing': value.danmakuLineSpacing,
        'danmakuSpeed': value.danmakuSpeed,
        'danmakuMaxPerSecond': value.danmakuMaxPerSecond,
        'danmakuMaxOnScreen': value.danmakuMaxOnScreen,
        'danmakuScrollEnabled': value.danmakuScrollEnabled,
        'danmakuTopEnabled': value.danmakuTopEnabled,
        'danmakuBottomEnabled': value.danmakuBottomEnabled,
        'danmakuFont': value.danmakuFont.name,
        'danmakuBold': value.danmakuBold,
        'danmakuStyle': value.danmakuStyle.name,
        'danmakuInteractionEnabled': value.danmakuInteractionEnabled,
        'danmakuMergeDuplicates': value.danmakuMergeDuplicates,
        'danmakuBlockColored': value.danmakuBlockColored,
        'danmakuMinimumWeight': value.danmakuMinimumWeight,
        'danmakuOffsetMs': value.danmakuOffset.inMilliseconds,
        'danmakuBlockedWords': value.danmakuBlockedWords,
        'subtitlePreference': value.subtitlePreference.name,
        'subtitleFont': value.subtitleFont.name,
        'subtitleSystemFontFamily': value.subtitleSystemFontFamily,
        'subtitleFontScale': value.subtitleFontScale,
        'subtitleBackgroundOpacity': value.subtitleBackgroundOpacity,
        'subtitleBottomPadding': value.subtitleBottomPadding,
        'sponsorBlockMode': value.sponsorBlockMode.name,
        'sponsorBlockServerUrl': value.sponsorBlockServerUrl,
        'autoSkipPgcIntroOutro': value.autoSkipPgcIntroOutro,
        'sponsorBlockBottomPadding': value.sponsorBlockBottomPadding,
        'sponsorBlockCategories': value.sponsorBlockCategories,
      }),
    );
  }

  AndroidAudioOutput _androidAudioOutput(Map<String, Object?> snapshot) {
    final driver =
        AndroidAudioDriver.values.asNameMap()[snapshot['androidAudioDriver']] ??
        defaultAndroidAudioOutput.driver;
    final modes = AndroidAudioPerformanceMode.values.asNameMap();
    if (snapshot.containsKey('androidAudioPerformanceMode')) {
      return (
        driver: driver,
        mode:
            modes[snapshot['androidAudioPerformanceMode']] ??
            defaultAndroidAudioOutput.mode,
      );
    }

    // Resolve old per-driver modes using the Auto order from those versions.
    final aaudio = modes[snapshot['aaudioPerformanceMode']];
    final audioTrack = modes[snapshot['audioTrackPerformanceMode']];
    final openSl = switch (snapshot['openSlPerformanceMode']) {
      'latency' || 'latencyEffects' => AndroidAudioPerformanceMode.lowLatency,
      'none' => AndroidAudioPerformanceMode.none,
      'powerSaving' => AndroidAudioPerformanceMode.powerSaving,
      _ => null,
    };
    final legacyMode = switch (driver) {
      AndroidAudioDriver.auto => aaudio ?? openSl ?? audioTrack,
      AndroidAudioDriver.aaudio => aaudio,
      AndroidAudioDriver.opensles => openSl,
      AndroidAudioDriver.audiotrack => audioTrack,
    };
    return (driver: driver, mode: legacyMode ?? defaultAndroidAudioOutput.mode);
  }

  ResponsiveLayoutSettings _responsiveLayout(Object? value) {
    if (value is! Map<String, Object?>) {
      return _defaultResponsiveLayout;
    }
    final ratios = value['cardCoverRatios'];
    final ratiosByName = CardCoverRatio.values.asNameMap();
    final legacyRatio = ratiosByName[value['cardCoverRatio']];
    final widths = value['videoGridMinWidths'];
    final splitStyles = value['playbackSplitStyles'];
    final stylesByName = PlaybackSplitStyle.values.asNameMap();
    final legacyStyle = stylesByName[value['playbackSplitStyle']];
    return ResponsiveLayoutSettings(
      videoGridMinWidths: widths is List && widths.every((item) => item is int)
          ? widths.cast<int>()
          : null,
      cardCoverRatios: {
        ..._defaultResponsiveLayout.cardCoverRatios,
        for (final group in CardCoverGroup.values)
          group: ?(ratios is Map<String, Object?>
              ? ratiosByName[ratios[group.name]]
              : legacyRatio),
      },
      navigationBarBreakpoint: value['navigationBarBreakpoint'] is int
          ? value['navigationBarBreakpoint'] as int
          : 600,
      sidebarExpandedWidth: value['sidebarExpandedWidth'] is int
          ? value['sidebarExpandedWidth'] as int
          : 1600,
      playbackSplitStyles: {
        for (final page in PlaybackSplitPage.values)
          page:
              (splitStyles is Map<String, Object?>
                  ? stylesByName[splitStyles[page.name]]
                  : legacyStyle) ??
              ResponsiveLayoutSettings.defaultPlaybackSplitStyle,
      },
      playbackSideBySideWidth: value['playbackSideBySideWidth'] is int
          ? value['playbackSideBySideWidth'] as int
          : 1000,
      playbackSidebarWidth: switch (value['videoSidebarWidth']) {
        final num width => width.toDouble(),
        _ => ResponsiveLayoutSettings.defaultPlaybackSidebarWidth,
      },
      articleWidthFraction: switch (value['articleWidthFraction']) {
        final num fraction => fraction.toDouble(),
        _ => null,
      },
    );
  }

  // Keep frequent player changes separate from preference snapshots so a
  // concurrent settings save cannot overwrite the most recent volume.
  Future<double?> loadRememberedVolume() async {
    final stored = await database.readSetting('playback.volume.v1');
    final volume = stored == null ? null : double.tryParse(stored);
    return volume != null && volume.isFinite && volume >= 0 && volume <= 100
        ? volume
        : null;
  }

  Future<void> saveRememberedVolume(double volume) {
    if (!volume.isFinite || volume < 0 || volume > 100) {
      throw ArgumentError.value(volume, 'volume');
    }
    return database.writeSetting('playback.volume.v1', volume.toString());
  }
}
