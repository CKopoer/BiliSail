import 'dart:async';

import '../../../domain/content_filter.dart';
import '../../../domain/recommendation_settings.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/responsive_layout_settings.dart';
import '../domain/app_settings.dart';
import '../domain/shortcut_settings.dart';
import '../domain/settings_repository.dart';

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) =>
      throw UnimplementedError('SettingsRepository must be provided by app'),
);

final settingsFileRepositoryProvider = Provider<SettingsFileRepository>(
  (ref) => throw UnimplementedError('Settings files must be provided by app'),
);

final networkQualitySupportedProvider = Provider<bool>((ref) => false);

final quickSetupRepositoryProvider = Provider<QuickSetupRepository?>(
  (ref) => null,
);
final quickSetupStartupProvider =
    AsyncNotifierProvider<QuickSetupStartup, QuickSetupEntry>(
      QuickSetupStartup.new,
    );

final pendingQuickSetupProvider = Provider<QuickSetupEntry?>((ref) {
  final entry = ref.watch(quickSetupStartupProvider).value;
  if (entry == null || entry == QuickSetupEntry.handled) return null;
  return ref.watch(settingsControllerProvider).hasValue ? entry : null;
});

final class QuickSetupStartup extends AsyncNotifier<QuickSetupEntry> {
  @override
  FutureOr<QuickSetupEntry> build() {
    final repository = ref.watch(quickSetupRepositoryProvider);
    return repository?.quickSetupEntry() ?? QuickSetupEntry.handled;
  }

  void enterWorkspace() => state = const AsyncData(QuickSetupEntry.handled);
}

final settingsDefaultsProvider = Provider<AppSettings>(
  (ref) => const AppSettings.defaults(),
);

final appIconServiceProvider = Provider<AppIconService>(
  (ref) => const UnsupportedAppIconService(),
);

final settingsControllerProvider =
    AsyncNotifierProvider<SettingsController, AppSettings>(
      SettingsController.new,
    );

// The UI updates optimistically. A failed guest opt-out must never cause
// the next feed request to carry account credentials.
final savedRecommendationsProvider = Provider<RecommendationSettings?>((ref) {
  ref.watch(settingsControllerProvider);
  return ref
      .read(settingsControllerProvider.notifier)
      ._persisted
      ?.recommendations;
});

// Filtering must not hide rows or advance pagination for a failed write.
final savedCommentFilterProvider = _savedFilter((s) => s.commentFilter);
final savedDynamicFilterProvider = _savedFilter((s) => s.dynamicFilter);

Provider<ContentFilter> _savedFilter(
  ContentFilter Function(AppSettings) read,
) => Provider((ref) {
  ref.watch(settingsControllerProvider);
  final saved = ref.read(settingsControllerProvider.notifier)._persisted;
  return read(saved ?? ref.watch(settingsDefaultsProvider));
});

// Only prune retained messages once disabling retention has been saved.
final savedKeepLiveSuperChatsProvider = Provider<bool>((ref) {
  ref.watch(settingsControllerProvider);
  return ref
          .read(settingsControllerProvider.notifier)
          ._persisted
          ?.keepLiveSuperChats ??
      false;
});

// Stop reads immediately on opt-out. Only start after loading or saving
// succeeds, even though the switch itself updates optimistically.
final clipboardLinksEnabledProvider = Provider<bool>((ref) {
  final settings = ref.watch(settingsControllerProvider).asData?.value;
  final saved = ref.read(settingsControllerProvider.notifier)._persisted;
  return settings?.recognizeClipboardLinks == true &&
      saved?.recognizeClipboardLinks == true;
});

final class SettingsController extends AsyncNotifier<AppSettings> {
  Future<void> _writeQueue = Future<void>.value();
  AppSettings? _persisted;
  int _revision = 0;
  int _interfaceRevision = 0;
  int _shortcutCommitRevision = 0;
  bool iconRestoreFailed = false;
  Future<void>? _draftWrite;

  Future<bool> exportSettings(int viewId) async {
    await _writeQueue;
    final saved = _persisted;
    if (!ref.mounted || saved == null) throw StateError('Settings unavailable');
    return ref.read(settingsFileRepositoryProvider).export(viewId, saved);
  }

  Future<void> importSettings(AppSettings imported) => _commitDraft(
    apply: (saved) => imported.copyWith(
      appIcon: saved.appIcon,
      androidInterfaceMode: saved.androidInterfaceMode,
      sponsorBlockServerUrl: saved.sponsorBlockServerUrl,
      updateMirror: saved.updateMirror,
    ),
  );

  /// Commit only the user's edits against the last successful write. Unlike
  /// ordinary toggles, a draft never becomes visible before storage succeeds.
  Future<void> commitQuickSetup({
    AppSettings Function(AppSettings)? apply,
    QuickSetupOutcome? outcome,
  }) => _commitDraft(apply: apply, outcome: outcome);

  Future<void> _commitDraft({
    AppSettings Function(AppSettings)? apply,
    QuickSetupOutcome? outcome,
  }) async {
    if (_draftWrite != null) throw StateError('Settings already saving');
    final write = _writeQueue.then((_) async {
      final saved = _persisted;
      if (!ref.mounted || saved == null) {
        throw StateError('Settings unavailable');
      }
      final next = outcome == QuickSetupOutcome.skipped
          ? null
          : apply?.call(saved).normalized();
      if (outcome != null) {
        final repository = ref.read(quickSetupRepositoryProvider);
        if (repository == null) throw StateError('Quick setup unavailable');
        await repository.finishQuickSetup(outcome, next);
      } else if (next != null) {
        await ref.read(settingsRepositoryProvider).save(next);
      }
      if (next != null) {
        _persisted = next;
        if (ref.mounted) state = AsyncData(next);
      }
    });
    _writeQueue = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _draftWrite = _writeQueue;
    try {
      await write;
    } finally {
      _draftWrite = null;
    }
  }

  @override
  Future<AppSettings> build() async {
    final revision = ++_revision;
    _interfaceRevision = 0;
    await _writeQueue;
    var loaded = await ref.read(settingsRepositoryProvider).load();
    // A slow startup read can finish after the user retried it.
    if (!ref.mounted || revision != _revision) return loaded;
    iconRestoreFailed = false;
    try {
      final actual = await ref
          .read(appIconServiceProvider)
          .restore(loaded.appIcon);
      if (!ref.mounted || revision != _revision) return loaded;
      if (actual != loaded.appIcon) {
        loaded = loaded.copyWith(appIcon: actual);
        await ref.read(settingsRepositoryProvider).save(loaded);
      }
    } on Exception {
      // An icon failure must not prevent the rest of the app from starting.
      // Settings exposes the failure and lets the user retry explicitly.
      if (!ref.mounted || revision != _revision) return loaded;
      iconRestoreFailed = true;
    }
    if (ref.mounted && revision == _revision) _persisted = loaded;
    return loaded;
  }

  Future<void> setShortcuts(ShortcutSettings value) async {
    if (_draftWrite case final pending?) await pending;
    if (value.conflict case final String conflict) {
      throw ArgumentError(conflict);
    }
    await future;
    final write = _writeQueue.then((_) async {
      if (!ref.mounted) return;
      final current = state.requireValue;
      final next = current.copyWith(
        shortcuts: value,
        androidInterfaceMode: _persisted?.androidInterfaceMode,
      );
      await ref.read(settingsRepositoryProvider).save(next);
      _persisted = next;
      ++_shortcutCommitRevision;
      if (ref.mounted) {
        // Other settings can change while persistence is in flight.
        state = AsyncData(state.requireValue.copyWith(shortcuts: value));
      }
    });
    _writeQueue = write.then((_) {}, onError: (Object _, StackTrace _) {});
    await write;
  }

  Future<void> setTheme(AppThemePreference value) =>
      update((current) => current.copyWith(theme: value));
  Future<void> setOrientation(AppOrientationPreference value) =>
      update((current) => current.copyWith(orientation: value));

  Future<void> setFullScreenDirection(FullScreenDirection value) =>
      update((current) => current.copyWith(fullScreenDirection: value));
  Future<void> setAppIcon(AppIconPreference value) async {
    await _updateSettings((current) => current, appIcon: value);
  }

  Future<void> setRecommendations(RecommendationSettings value) =>
      update((current) => current.copyWith(recommendations: value));
  Future<void> setNavigationMode(WorkspaceNavigationMode value) =>
      update((current) => current.copyWith(navigationMode: value));
  Future<void> setAndroidInterfaceMode(AndroidInterfaceMode value) =>
      _updateSettings(
        (current) => current.copyWith(androidInterfaceMode: value),
        commitsInterface: true,
      );
  Future<void> setTvResourceMode(TvResourceMode value) =>
      update((current) => current.copyWith(tvResourceMode: value));
  Future<void> setTvSafeInsetPercent(int value) =>
      update((current) => current.copyWith(tvSafeInsetPercent: value));
  Future<void> setPredictiveBackEnabled(bool value) =>
      update((current) => current.copyWith(predictiveBackEnabled: value));
  Future<void> setRecognizeClipboardLinks(bool value) =>
      update((current) => current.copyWith(recognizeClipboardLinks: value));
  Future<void> setTransitionAnimations(bool value) =>
      update((current) => current.copyWith(transitionAnimations: value));
  Future<void> setCloseTabOnMiddleClick(bool value) =>
      update((current) => current.copyWith(closeTabOnMiddleClick: value));
  Future<void> setCloseTabOnRightClick(bool value) =>
      update((current) => current.copyWith(closeTabOnRightClick: value));
  Future<void> setCloseTabOnDoubleClick(bool value) =>
      update((current) => current.copyWith(closeTabOnDoubleClick: value));
  Future<void> setNavigationBarMode(NavigationBarMode value) =>
      update((current) => current.copyWith(navigationBarMode: value));
  Future<void> setHomeTabs(HomeTabChanges changes) => update((current) {
    final hidden = current.hiddenHomeTabs.toSet();
    for (final MapEntry(key: tab, value: visible)
        in changes.visibility.entries) {
      if (visible) {
        hidden.remove(tab);
      } else {
        hidden.add(tab);
      }
    }
    return current.copyWith(
      hiddenHomeTabs: hidden,
      homeTabOrder: current.homeTabOrder.updated(changes.orders),
    );
  });
  Future<void> setShowSidebarInPlaybackTabs(bool value) =>
      update((current) => current.copyWith(showSidebarInPlaybackTabs: value));
  Future<void> setFullTextTooltips(bool value) =>
      update((current) => current.copyWith(fullTextTooltips: value));
  Future<void> setSidebarStyle(SidebarStyle value) =>
      update((current) => current.copyWith(sidebarStyle: value));
  Future<void> setWideTabAlignment(WideTabAlignment value) =>
      update((current) => current.copyWith(wideTabAlignment: value));
  Future<void> setSidebarCollapsed(bool value) =>
      update((current) => current.copyWith(sidebarCollapsed: value));
  Future<void> setCardCoverRatio(CardCoverGroup group, CardCoverRatio value) =>
      update(
        (current) => current.copyWith(
          responsiveLayout: current.responsiveLayout.copyWith(
            cardCoverRatios: {
              ...current.responsiveLayout.cardCoverRatios,
              group: value,
            },
          ),
        ),
      );
  Future<void> setVideoGridMinWidths(List<int>? value) => update(
    (current) => current.copyWith(
      responsiveLayout: current.responsiveLayout.copyWith(
        videoGridMinWidths: value,
        resetVideoGrid: value == null,
      ),
    ),
  );
  Future<void> setNavigationBreakpoints(
    int navigationBarBreakpoint,
    int sidebarExpandedWidth,
  ) => update(
    (current) => current.copyWith(
      responsiveLayout: current.responsiveLayout.copyWith(
        navigationBarBreakpoint: navigationBarBreakpoint,
        sidebarExpandedWidth: sidebarExpandedWidth,
      ),
    ),
  );
  Future<void> setPlaybackSideBySideWidth(int value) => update(
    (current) => current.copyWith(
      responsiveLayout: current.responsiveLayout.copyWith(
        playbackSideBySideWidth: value,
      ),
    ),
  );
  Future<void> setPlaybackSidebarWidth(double value) => update(
    (current) => current.copyWith(
      responsiveLayout: current.responsiveLayout.copyWith(
        playbackSidebarWidth: value,
      ),
    ),
  );
  Future<void> setPlaybackSplitStyle(
    PlaybackSplitPage page,
    PlaybackSplitStyle value,
  ) => update(
    (current) => current.copyWith(
      responsiveLayout: current.responsiveLayout.copyWith(
        playbackSplitStyles: {
          ...current.responsiveLayout.playbackSplitStyles,
          page: value,
        },
      ),
    ),
  );
  Future<void> setArticleWidthFraction(double value) => update(
    (current) => current.copyWith(
      responsiveLayout: current.responsiveLayout.copyWith(
        articleWidthFraction: value,
      ),
    ),
  );
  Future<void> setDefaultDynamicTab(DynamicPageTab value) =>
      update((current) => current.copyWith(defaultDynamicTab: value));
  Future<void> setAllowConcurrentPlayback(bool value) =>
      update((current) => current.copyWith(allowConcurrentPlayback: value));

  Future<void> setPlaybackTabLimit(int value) =>
      update((current) => current.copyWith(playbackTabLimit: value));
  Future<void> setFont(AppFontPreference value) =>
      update((current) => current.copyWith(font: value));
  Future<void> setInterfaceScale(InterfaceScalePreference value) =>
      update((current) => current.copyWith(interfaceScale: value));
  Future<void> setSystemFont(String family) => update(
    (current) => current.copyWith(
      font: AppFontPreference.installed,
      systemFontFamily: family,
    ),
  );
  Future<void> setCacheImages(bool value) =>
      update((current) => current.copyWith(cacheImages: value));
  Future<void> setRecordSearchHistory(bool value) =>
      update((current) => current.copyWith(recordSearchHistory: value));
  Future<void> setCheckPrereleaseUpdates(bool value) =>
      update((current) => current.copyWith(checkPrereleaseUpdates: value));
  Future<void> setUpdateMirror(String value) =>
      update((current) => current.copyWith(updateMirror: value));
  Future<void> setWheelDampingRatio(double value) =>
      update((current) => current.copyWith(wheelDampingRatio: value));
  Future<void> setWheelScrollAnimation(WheelScrollAnimation value) =>
      update((current) => current.copyWith(wheelScrollAnimation: value));
  Future<void> setChromiumScrollCurve(ChromiumScrollCurve value) =>
      update((current) => current.copyWith(chromiumScrollCurve: value));
  Future<void> setWheelScrollDistanceMultiplier(double value) => update(
    (current) => current.copyWith(wheelScrollDistanceMultiplier: value),
  );
  Future<void> setWheelScrollDurationMultiplier(double value) => update(
    (current) => current.copyWith(wheelScrollDurationMultiplier: value),
  );
  Future<void> resetWheelScrollParameters() => update(
    (current) => current.copyWith(
      chromiumScrollCurve: ChromiumScrollCurve.easeInOut,
      wheelScrollDistanceMultiplier: 1,
      wheelScrollDurationMultiplier: defaultWheelScrollDurationMultiplier,
    ),
  );
  Future<void> setDanmakuEnabled(bool value) =>
      update((current) => current.copyWith(danmakuEnabled: value));
  Future<void> setKeepLiveSuperChats(bool value) =>
      update((current) => current.copyWith(keepLiveSuperChats: value));
  Future<void> setShowCollapsedProgress(bool value) =>
      update((current) => current.copyWith(showCollapsedProgress: value));
  Future<void> setQuickFavorite(bool value) =>
      update((current) => current.copyWith(quickFavorite: value));
  Future<void> setHighEnergyProgressEnabled(bool value) =>
      update((current) => current.copyWith(highEnergyProgressEnabled: value));
  Future<void> setPlayerControlsMode(PlayerControlsMode value) =>
      update((current) => current.copyWith(playerControlsMode: value));
  Future<void> setPlayerDoubleTapAction(PlayerDoubleTapAction value) =>
      update((current) => current.copyWith(playerDoubleTapAction: value));
  Future<void> setFeaturedOverlayMode(FeaturedOverlayMode value) =>
      update((current) => current.copyWith(featuredOverlayMode: value));
  Future<void> setFeaturedOverlayBackgroundOpacity(double value) => update(
    (current) => current.copyWith(featuredOverlayBackgroundOpacity: value),
  );
  Future<void> setFullscreenSwipeControls(bool value) =>
      update((current) => current.copyWith(fullscreenSwipeControls: value));
  Future<void> setSwipeVolumeTarget(SwipeVolumeTarget value) =>
      update((current) => current.copyWith(swipeVolumeTarget: value));
  Future<void> setDanmakuShowVip(bool value) =>
      update((current) => current.copyWith(danmakuShowVip: value));
  Future<void> setDanmakuOpacity(double value) =>
      update((current) => current.copyWith(danmakuOpacity: value));
  Future<void> setDanmakuFontScale(double value) =>
      update((current) => current.copyWith(danmakuFontScale: value));
  Future<void> setDanmakuSendStyle(
    ({int mode, int color, bool colorful}) value,
  ) => update((current) => current.copyWith(danmakuSendStyle: value));
  Future<void> setAutoPlay(bool value) =>
      update((current) => current.copyWith(autoPlay: value));
  Future<void> setFeaturedAutoPlay(bool value) =>
      update((current) => current.copyWith(featuredAutoPlay: value));

  Future<void> setFeaturedAutoAdvance(bool value) =>
      update((current) => current.copyWith(featuredAutoAdvance: value));
  Future<void> setBackgroundPlayback(bool value) =>
      update((current) => current.copyWith(backgroundPlayback: value));
  Future<void> setWindowsMediaControls(bool value) => _updateSettings(
    (current) => current.copyWith(windowsMediaControls: value),
    commitsMediaControls: true,
  );

  Future<void> setAllowAudioMixing(bool value) =>
      update((current) => current.copyWith(allowAudioMixing: value));
  Future<void> setDefaultShowComments(bool value) =>
      update((current) => current.copyWith(defaultShowComments: value));
  Future<void> setAutoCollapsePlaybackSidebar(bool value) =>
      update((current) => current.copyWith(autoCollapsePlaybackSidebar: value));
  Future<void> setVideoCardHoverPlayback(bool value) =>
      update((current) => current.copyWith(videoCardHoverPlayback: value));

  Future<void> setVideoContinuation(VideoContinuation value) =>
      update((current) => current.copyWith(videoContinuation: value));
  Future<void> setPlaybackMode(PlaybackMode value) =>
      update((current) => current.copyWith(playbackMode: value));
  Future<void> setResumePlayback(bool value) =>
      update((current) => current.copyWith(resumePlayback: value));

  Future<void> setPlaybackProgressReporting(PlaybackProgressReporting value) =>
      update((current) => current.copyWith(playbackProgressReporting: value));
  Future<void> setPreferredQuality(int value) =>
      update((current) => current.copyWith(preferredQuality: value));
  Future<void> setPreferredLiveQuality(int value) =>
      update((current) => current.copyWith(preferredLiveQuality: value));
  Future<void> setLiveStreamPreference(LiveStreamPreference value) =>
      update((current) => current.copyWith(liveStreamPreference: value));
  Future<void> setPreferredAudioQuality(AudioQualityPreference value) =>
      update((current) => current.copyWith(preferredAudioQuality: value));
  Future<void> setPreferredVideoCodec(VideoCodecPreference value) =>
      update((current) => current.copyWith(preferredVideoCodec: value));
  Future<void> setMediaCdn(MediaCdnPreference value) =>
      update((current) => current.copyWith(mediaCdn: value));
  Future<void> setSuperResolution(SuperResolution value) =>
      update((current) => current.copyWith(superResolution: value));
  Future<void> setAnimeOnlySuperResolution(bool value) =>
      update((current) => current.copyWith(animeOnlySuperResolution: value));
  Future<void> setFrameInterpolation(bool value) =>
      update((current) => current.copyWith(frameInterpolation: value));
  Future<void> setVideoDecoding(VideoDecodingPreference value) =>
      update((current) => current.copyWith(videoDecoding: value));
  Future<void> setWindowsHdrSwitch(WindowsHdrSwitch value) => _updateSettings(
    (current) => current.copyWith(windowsHdrSwitch: value),
    commitsHdr: true,
  );
  Future<void> setAndroidVideoOutput(AndroidVideoOutputPreference value) =>
      update((current) => current.copyWith(androidVideoOutput: value));

  Future<void> setNativeVideoLayer(bool value) =>
      update((current) => current.copyWith(nativeVideoLayer: value));
  Future<void> setDefaultPlaybackRate(double value) =>
      update((current) => current.copyWith(defaultPlaybackRate: value));
  Future<void> setPlaybackRates(List<double> values) => update(
    (current) => current.copyWith(
      playbackRates: values,
      defaultPlaybackRate: values.contains(current.defaultPlaybackRate)
          ? current.defaultPlaybackRate
          : 1.0,
    ),
  );
  Future<void> setRememberPlaybackRate(bool value) =>
      update((current) => current.copyWith(rememberPlaybackRate: value));
  Future<void> setDefaultVolume(double value) =>
      update((current) => current.copyWith(defaultVolume: value));
  Future<void> setRememberVolumeGlobally(bool value) =>
      update((current) => current.copyWith(rememberVolumeGlobally: value));
  Future<void> setDanmakuArea(double value) =>
      update((current) => current.copyWith(danmakuArea: value));
  Future<void> setDanmakuTopMargin(double value) =>
      update((current) => current.copyWith(danmakuTopMargin: value));
  Future<void> setDanmakuLineSpacing(double value) =>
      update((current) => current.copyWith(danmakuLineSpacing: value));
  Future<void> setDanmakuSpeed(double value) =>
      update((current) => current.copyWith(danmakuSpeed: value));
  Future<void> setDanmakuMaxPerSecond(int value) =>
      update((current) => current.copyWith(danmakuMaxPerSecond: value));
  Future<void> setDanmakuMaxOnScreen(int value) =>
      update((c) => c.copyWith(danmakuMaxOnScreen: value));
  Future<void> setDanmakuScrollEnabled(bool value) =>
      update((current) => current.copyWith(danmakuScrollEnabled: value));
  Future<void> setDanmakuTopEnabled(bool value) =>
      update((current) => current.copyWith(danmakuTopEnabled: value));
  Future<void> setDanmakuBottomEnabled(bool value) =>
      update((current) => current.copyWith(danmakuBottomEnabled: value));
  Future<void> setDanmakuFont(DanmakuFontPreference value) =>
      update((c) => c.copyWith(danmakuFont: value));
  Future<void> setDanmakuBold(bool value) =>
      update((c) => c.copyWith(danmakuBold: value));
  Future<void> setDanmakuStyle(DanmakuStylePreference value) =>
      update((c) => c.copyWith(danmakuStyle: value));
  Future<void> setDanmakuInteractionEnabled(bool value) =>
      update((c) => c.copyWith(danmakuInteractionEnabled: value));
  Future<void> setDanmakuMergeDuplicates(bool value) =>
      update((c) => c.copyWith(danmakuMergeDuplicates: value));
  Future<void> setDanmakuBlockColored(bool value) =>
      update((c) => c.copyWith(danmakuBlockColored: value));
  Future<void> setDanmakuMinimumWeight(int value) =>
      update((c) => c.copyWith(danmakuMinimumWeight: value));
  Future<void> setDanmakuOffset(Duration value) =>
      update((c) => c.copyWith(danmakuOffset: value));
  Future<void> setDanmakuBlockedWords(List<String> value) =>
      update((current) => current.copyWith(danmakuBlockedWords: value));
  Future<void> setSubtitlePreference(SubtitlePreference value) =>
      update((current) => current.copyWith(subtitlePreference: value));
  Future<void> setSubtitleFontScale(double value) =>
      update((current) => current.copyWith(subtitleFontScale: value));
  Future<void> setSubtitleBackgroundOpacity(double value) =>
      update((current) => current.copyWith(subtitleBackgroundOpacity: value));
  Future<void> setSubtitleBottomPadding(double value) =>
      update((current) => current.copyWith(subtitleBottomPadding: value));
  Future<void> setSponsorBlockMode(SponsorBlockMode value) =>
      update((current) => current.copyWith(sponsorBlockMode: value));
  Future<void> setSponsorBlockServerUrl(String value) =>
      update((current) => current.copyWith(sponsorBlockServerUrl: value));
  Future<void> setAutoSkipPgcIntroOutro(bool value) =>
      update((current) => current.copyWith(autoSkipPgcIntroOutro: value));
  Future<void> setSponsorBlockBottomPadding(double value) =>
      update((current) => current.copyWith(sponsorBlockBottomPadding: value));
  Future<void> setSponsorBlockCategories(List<String> value) =>
      update((current) => current.copyWith(sponsorBlockCategories: value));

  Future<void> resetToDefaults() async {
    final defaults = ref.read(settingsDefaultsProvider);
    await _updateSettings(
      (current) => defaults.copyWith(
        shortcuts: current.shortcuts,
        appIcon: current.appIcon,
      ),
      shortcuts: defaults.shortcuts,
      commitsInterface: true,
      commitsHdr: true,
      commitsMediaControls: true,
      appIcon:
          ref.read(appIconServiceProvider).surface == AppIconSurface.unsupported
          ? null
          : defaults.appIcon,
    );
  }

  @override
  Future<AppSettings> update(
    FutureOr<AppSettings> Function(AppSettings) cb, {
    FutureOr<AppSettings> Function(Object, StackTrace)? onError,
  }) => _updateSettings(cb);

  Future<AppSettings> _updateSettings(
    FutureOr<AppSettings> Function(AppSettings) cb, {
    ShortcutSettings? shortcuts,
    AppIconPreference? appIcon,
    bool commitsInterface = false,
    bool commitsHdr = false,
    bool commitsMediaControls = false,
  }) async {
    if (_draftWrite case final pending?) await pending;
    final previous = state.asData?.value ?? await future;
    final shortcutRevision = _shortcutCommitRevision;
    final candidate = cb(previous);
    final next =
        (candidate is Future<AppSettings> ? await candidate : candidate)
            .normalized();
    final revision = ++_revision;
    final writesHdr =
        commitsHdr || next.windowsHdrSwitch != previous.windowsHdrSwitch;
    final writesMediaControls =
        commitsMediaControls ||
        next.windowsMediaControls != previous.windowsMediaControls;
    final writesInterface =
        commitsInterface ||
        next.androidInterfaceMode != previous.androidInterfaceMode;
    if (writesInterface) _interfaceRevision = revision;
    final visible = state.requireValue;
    state = AsyncData(
      next.copyWith(
        appIcon: visible.appIcon,
        // A failed preference write must not blank the user's monitor.
        windowsHdrSwitch: visible.windowsHdrSwitch,
        // Never publish media metadata for an unsaved opt-in.
        windowsMediaControls: visible.windowsMediaControls,
        androidInterfaceMode: writesInterface
            ? next.androidInterfaceMode
            : visible.androidInterfaceMode,
      ),
    );
    final repository = ref.read(settingsRepositoryProvider);
    final write = _writeQueue.then((_) async {
      // A queued appearance/player setting must preserve a shortcut snapshot
      // committed after this optimistic update was prepared.
      final candidate = shortcuts != null
          ? next.copyWith(shortcuts: shortcuts)
          : shortcutRevision == _shortcutCommitRevision
          ? next
          : next.copyWith(shortcuts: _persisted?.shortcuts ?? next.shortcuts);
      // Icon changes are committed only after the OS and storage both succeed.
      // Concurrent theme/player edits keep the most recently committed icon.
      final previousIcon = _persisted?.appIcon ?? previous.appIcon;
      // A queued unrelated edit must not reapply a failed layout switch.
      final persisted = candidate.copyWith(
        appIcon: appIcon ?? previousIcon,
        windowsHdrSwitch: writesHdr
            ? next.windowsHdrSwitch
            : _persisted?.windowsHdrSwitch,
        windowsMediaControls: writesMediaControls
            ? next.windowsMediaControls
            : _persisted?.windowsMediaControls,
        androidInterfaceMode: writesInterface
            ? next.androidInterfaceMode
            : _persisted?.androidInterfaceMode,
      );
      final icons = ref.read(appIconServiceProvider);
      try {
        if (appIcon != null) await icons.apply(appIcon);
        await repository.save(persisted);
      } catch (_) {
        if (appIcon != null) {
          try {
            await icons.apply(previousIcon);
          } on Exception {
            iconRestoreFailed = true;
          }
        }
        rethrow;
      }
      _persisted = persisted;
      if (ref.mounted) {
        state = AsyncData(
          state.requireValue.copyWith(
            appIcon: persisted.appIcon,
            windowsHdrSwitch: persisted.windowsHdrSwitch,
            windowsMediaControls: persisted.windowsMediaControls,
          ),
        );
        if (appIcon != null) iconRestoreFailed = false;
      }
      if (shortcuts != null) {
        // Reset shortcuts only after saving, just like an explicit shortcut edit.
        ++_shortcutCommitRevision;
        if (ref.mounted) {
          state = AsyncData(state.requireValue.copyWith(shortcuts: shortcuts));
        }
      }
    });
    // A failed write must not prevent a newer setting from reaching storage.
    _writeQueue = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    try {
      await write;
      return next;
    } catch (_) {
      if (ref.mounted && revision == _revision) {
        state = AsyncData(_persisted ?? previous);
      } else if (ref.mounted && revision == _interfaceRevision) {
        state = AsyncData(
          state.requireValue.copyWith(
            androidInterfaceMode: (_persisted ?? previous).androidInterfaceMode,
          ),
        );
      }
      rethrow;
    }
  }
}
