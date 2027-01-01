import 'package:bili_player/android_audio_output.dart';
export 'package:bili_player/android_audio_output.dart';
import 'package:bili_player/playback_cache_limits.dart';
import 'package:bili_player/video_enhancements.dart';
export 'package:bili_player/video_enhancements.dart' show SuperResolution;

import '../../../domain/playback_rates.dart';
import '../../../domain/app_orientation.dart';
export '../../../domain/app_orientation.dart';
import '../../../domain/app_icon.dart';
export '../../../domain/app_icon.dart';
import '../../../domain/audio_normalization.dart';
export '../../../domain/audio_normalization.dart'
    show AudioNormalizationMode, AudioNormalizationLabel;
import '../../../domain/video_codec.dart';
import '../../../domain/video_quality.dart';
import '../../../domain/audio_quality.dart';
import '../../../domain/live_stream_preference.dart';
import '../../../domain/media_cdn.dart';
import '../../../domain/playback_mode.dart';
import '../../../domain/video_continuation.dart';
export '../../../domain/video_continuation.dart';
import '../../../domain/playback_network.dart';
import '../../../domain/playback_progress_reporting.dart';
import 'shortcut_settings.dart';
import 'home_tab_order.dart';
export 'home_tab_order.dart';
import 'app_update.dart' show normalizeUpdateMirror;
import '../../../domain/content_filter.dart';
import '../../../domain/recommendation_settings.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../../../domain/wheel_scroll_animation.dart';
export '../../../domain/wheel_scroll_animation.dart';

export '../../../domain/video_codec.dart';
export '../../../domain/video_quality.dart';
export '../../../domain/audio_quality.dart';
export '../../../domain/live_stream_preference.dart';
export '../../../domain/media_cdn.dart' show MediaCdnPreference;
export '../../../domain/playback_mode.dart';
export '../../../domain/playback_progress_reporting.dart';

enum MobileMiniPlayerMode {
  inApp('应用内小窗'),
  system('应用外小窗');

  const MobileMiniPlayerMode(this.label);
  final String label;
}

enum AppThemePreference { system, light, dark, darkNeutral }

enum AndroidInterfaceMode { automatic, standard, television }

typedef AndroidDanmakuDefaults = ({
  bool detectedTelevision,
  double televisionScale,
});

enum TvResourceMode { automatic, standard, economy }

enum WorkspaceNavigationMode { singlePage, multipleTabs, dualTabs }

enum NavigationBarMode { automatic, bottom, sidebar }

enum SidebarStyle { automatic, expanded, compact }

enum WideTabAlignment { left, center }

enum DynamicPageTab { dynamic, videoDynamic }

enum PlayerControlsMode { click, dynamic }

enum PlayerDoubleTapAction { playPause, toggleFullscreen }

enum FeaturedOverlayMode {
  shown('默认显示'),
  hidden('默认隐藏'),
  followControls('跟随播放控件');

  const FeaturedOverlayMode(this.label);
  final String label;

  static final choices = Map<FeaturedOverlayMode, String>.unmodifiable({
    for (final mode in values) mode: mode.label,
  });
}

enum SubtitlePreference {
  off('默认不显示字幕'),
  preferNonAi('优先选择非 AI 字幕'),
  skipAi('跳过 AI 字幕'),
  allowAiWhenMuted('静音下允许 AI 字幕');

  const SubtitlePreference(this.label);
  final String label;

  static final choices = Map<SubtitlePreference, String>.unmodifiable({
    for (final preference in values) preference: preference.label,
  });
}

enum SwipeVolumeTarget { system, player }

enum AppFontPreference { douyinSans, system, installed }

enum InterfaceScalePreference {
  automatic(null),
  percent75(75),
  percent90(90),
  percent100(100),
  percent110(110),
  percent125(125),
  percent150(150),
  percent175(175),
  percent200(200),
  percent250(250),
  percent300(300);

  const InterfaceScalePreference(this.percent);
  final int? percent;

  static InterfaceScalePreference fromPercent(Object? value) =>
      values.where((item) => item.percent == value).firstOrNull ?? automatic;
}

enum DanmakuFontPreference { system, installed, douyinSans }

enum SubtitleFontPreference {
  interface(null),
  system(AppFontPreference.system),
  douyinSans(AppFontPreference.douyinSans),
  installed(AppFontPreference.installed);

  const SubtitleFontPreference(this.preference);
  final AppFontPreference? preference;
}

extension AppFontFamily on AppFontPreference {
  String? resolveFamily(String installedFamily) => switch (this) {
    AppFontPreference.douyinSans => 'Douyin Sans',
    AppFontPreference.system => null,
    AppFontPreference.installed =>
      installedFamily.isEmpty ? null : installedFamily,
  };
}

extension DanmakuFontFamily on DanmakuFontPreference {
  String? resolveFamily(String installedFamily) => switch (this) {
    DanmakuFontPreference.douyinSans => 'Douyin Sans',
    DanmakuFontPreference.system => null,
    DanmakuFontPreference.installed =>
      installedFamily.isEmpty ? null : installedFamily,
  };
}

enum DanmakuStylePreference { shadow, stroke, plain }

enum SponsorBlockMode { disabled, manual, automatic }

enum PlaybackBackendPreference { mediaKit }

enum AndroidVideoOutputPreference {
  renderedTexture,
  directTexture,
  layeredSurface,
}

enum WindowsHdrSwitch {
  off,
  fullscreenOnly,
  always;

  bool allows({required bool fullScreen}) =>
      this == always || (this == fullscreenOnly && fullScreen);
}

typedef PlaybackCacheSettings = ({
  int videoForwardMiB,
  int videoBackwardMiB,
  int liveForwardMiB,
});

final class AppSettings {
  static const defaultFont = AppFontPreference.douyinSans;
  static const defaultSidebarStyle = SidebarStyle.compact;
  static const defaultWideTabAlignment = WideTabAlignment.left;
  static const defaultNavigationMode = WorkspaceNavigationMode.singlePage;
  static const defaultTvSafeInsetPercent = 4;
  static const maxTvSafeInsetPercent = 10;
  static const defaultPlaybackTabLimit = 16;
  static const maxPlaybackTabLimit = 64;
  static const defaultFeaturedOverlayBackgroundOpacity = 54.0;
  static const defaultAndroidVideoOutput =
      AndroidVideoOutputPreference.layeredSurface;
  static const defaultNativeVideoLayer = true;

  static const defaultPlaybackCache = (
    videoForwardMiB: defaultForwardCacheMiB,
    videoBackwardMiB: defaultVodBackwardCacheMiB,
    liveForwardMiB: defaultForwardCacheMiB,
  );

  AppSettings({
    this.recommendations = const RecommendationSettings.defaults(),
    this.commentFilter = const ContentFilter.disabled(),
    this.dynamicFilter = const ContentFilter.disabled(),
    this.shortcuts = const ShortcutSettings.defaults(),
    this.theme = AppThemePreference.system,
    this.orientation = AppOrientationPreference.automatic,
    this.fullScreenDirection = FullScreenDirection.automatic,
    this.appIcon = AppIconPreference.bilisail,
    this.navigationMode = defaultNavigationMode,
    this.androidInterfaceMode = AndroidInterfaceMode.automatic,
    this.tvResourceMode = TvResourceMode.automatic,
    this.tvSafeInsetPercent = defaultTvSafeInsetPercent,
    this.predictiveBackEnabled = true,
    this.recognizeClipboardLinks = true,
    this.transitionAnimations = true,
    this.closeTabOnMiddleClick = false,
    this.closeTabOnRightClick = false,
    this.closeTabOnDoubleClick = false,
    this.navigationBarMode = NavigationBarMode.automatic,
    Set<HomeTab> hiddenHomeTabs = const {},
    this.homeTabOrder = const HomeTabOrder(),
    this.showSidebarInPlaybackTabs = false,
    this.fullTextTooltips = true,
    this.sidebarStyle = defaultSidebarStyle,
    this.wideTabAlignment = defaultWideTabAlignment,
    this.sidebarCollapsed = false,
    this.responsiveLayout = const ResponsiveLayoutSettings.defaults(),
    this.defaultDynamicTab = DynamicPageTab.dynamic,
    this.allowConcurrentPlayback = false,
    this.playbackTabLimit = defaultPlaybackTabLimit,
    this.font = defaultFont,
    this.interfaceScale = InterfaceScalePreference.automatic,
    this.systemFontFamily = '',
    this.cacheImages = true,
    this.recordSearchHistory = true,
    this.checkPrereleaseUpdates = false,
    this.updateMirror = '',
    this.wheelDampingRatio = 1.3,
    this.wheelScrollAnimation = defaultWheelScrollAnimation,
    this.chromiumScrollCurve = ChromiumScrollCurve.easeInOut,
    this.wheelScrollDistanceMultiplier = 1,
    this.wheelScrollDurationMultiplier = defaultWheelScrollDurationMultiplier,
    this.danmakuEnabled = true,
    this.keepLiveSuperChats = false,
    this.danmakuShowVip = true,
    this.danmakuOpacity = 0.8,
    this._danmakuFontScale = 1.0,
    this.androidDanmakuDefaults,
    this.danmakuSendStyle = (mode: 1, color: 0xffffff, colorful: false),
    this.autoPlay = true,
    this.featuredAutoPlay = true,
    this.featuredAutoAdvance = false,
    this.backgroundPlayback = true,
    this.windowsMediaControls = true,
    this.mobileMiniPlayerMode = MobileMiniPlayerMode.inApp,
    this.autoMiniPlayerOnBack = false,
    this.allowAudioMixing = false,
    this.defaultShowComments = false,
    this.autoCollapsePlaybackSidebar = false,
    this.videoCardHoverPlayback = true,
    bool? continuousPlayback,
    bool continuousRelatedPlayback = false,
    VideoContinuation? videoContinuation,
    PlaybackMode? playbackMode,
    this.resumePlayback = true,
    this.playbackProgressReporting = PlaybackProgressReporting.automatic,
    this.autoSkipPgcIntroOutro = false,
    this.showCollapsedProgress = true,
    this.quickFavorite = false,
    this.highEnergyProgressEnabled = false,
    this.playerControlsMode = PlayerControlsMode.click,
    this.playerDoubleTapAction = PlayerDoubleTapAction.toggleFullscreen,
    this.featuredOverlayMode = FeaturedOverlayMode.shown,
    this.featuredOverlayBackgroundOpacity =
        defaultFeaturedOverlayBackgroundOpacity,
    this.fullscreenSwipeControls = true,
    this.swipeVolumeTarget = SwipeVolumeTarget.system,
    this.playerFullscreenGestureReverse = false,
    this.playerFullscreenGesture = true,
    this.playerShrinkVideo = true,
    this.preferredQuality = 80,
    this.preferredLiveQuality = networkLiveQuality,
    this.preferredMobileQuality = 80,
    this.preferredMobileLiveQuality = originalLiveQuality,
    this.liveStreamPreference = LiveStreamPreference.automatic,
    this.preferredAudioQuality = AudioQualityPreference.aac192,
    this.preferredVideoCodec = VideoCodecPreference.h264,
    this.mediaCdn = MediaCdnPreference.automatic,
    this.directedTrafficEnabled = false,
    this.superResolution = SuperResolution.off,
    this.animeOnlySuperResolution = true,
    this.frameInterpolation = false,
    this.videoDecoding = VideoDecodingPreference.automatic,
    this.windowsHdrSwitch = WindowsHdrSwitch.off,
    this.playbackBackend = PlaybackBackendPreference.mediaKit,
    this.androidVideoOutput = defaultAndroidVideoOutput,
    this.nativeVideoLayer = defaultNativeVideoLayer,
    this.androidAudioOutput = defaultAndroidAudioOutput,
    this.playbackCache = defaultPlaybackCache,
    this.defaultPlaybackRate = 1.0,
    List<double> playbackRates = PlaybackRates.values,
    this.rememberPlaybackRate = true,
    this.defaultVolume = 100.0,
    this.rememberVolumeGlobally = false,
    this.audioNormalization = AudioNormalizationMode.off,
    this.danmakuArea = 0.75,
    this.danmakuTopMargin = 0,
    this.danmakuLineSpacing = 5,
    this.danmakuSpeed = 1.0,
    this.danmakuMaxPerSecond = 20,
    this.danmakuMaxOnScreen = 0,
    this.danmakuScrollEnabled = true,
    this.danmakuTopEnabled = true,
    this.danmakuBottomEnabled = true,
    this.danmakuFont = DanmakuFontPreference.douyinSans,
    this.danmakuSystemFontFamily = '',
    this.danmakuBold = false,
    this.danmakuStyle = DanmakuStylePreference.shadow,
    this.danmakuInteractionEnabled = false,
    this.danmakuMergeDuplicates = false,
    this.danmakuBlockColored = false,
    this.danmakuMinimumWeight = 0,
    this.danmakuOffset = Duration.zero,
    List<String> danmakuBlockedWords = const [],
    this.subtitlePreference = SubtitlePreference.off,
    this.subtitleFont = SubtitleFontPreference.interface,
    this.subtitleSystemFontFamily = '',
    this.subtitleFontScale = 1.0,
    this.subtitleBackgroundOpacity = 0.45,
    this.subtitleBottomPadding = 24.0,
    this.sponsorBlockMode = SponsorBlockMode.manual,
    this.sponsorBlockServerUrl = '',
    this.sponsorBlockBottomPadding = 120.0,
    List<String> sponsorBlockCategories = supportedSponsorCategories,
  }) : hiddenHomeTabs = Set.unmodifiable(
         hiddenHomeTabs.where(HomeTab.optional.contains),
       ),
       playbackMode =
           playbackMode ??
           (continuousPlayback == true || continuousRelatedPlayback
               ? PlaybackMode.continuous
               : PlaybackMode.pause),
       continuousPlayback =
           continuousPlayback ?? playbackMode == PlaybackMode.continuous,
       videoContinuation =
           videoContinuation ??
           _legacyContinuation(
             playbackMode,
             continuousPlayback,
             continuousRelatedPlayback,
           ),
       playbackRates = PlaybackRates.normalize(playbackRates),
       _danmakuBlockedWords = List.unmodifiable(danmakuBlockedWords),
       _sponsorBlockCategories = List.unmodifiable(sponsorBlockCategories);

  /// Constant defaults have no caller-owned collection inputs.
  const AppSettings.defaults({
    this.orientation = AppOrientationPreference.automatic,
    this.fullScreenDirection = FullScreenDirection.automatic,
    this.recommendations = const RecommendationSettings.defaults(),
    this.commentFilter = const ContentFilter.disabled(),
    this.dynamicFilter = const ContentFilter.disabled(),
    this.shortcuts = const ShortcutSettings.defaults(),
    this.navigationMode = defaultNavigationMode,
    this.androidInterfaceMode = AndroidInterfaceMode.automatic,
    this.tvResourceMode = TvResourceMode.automatic,
    this.tvSafeInsetPercent = defaultTvSafeInsetPercent,
    this.predictiveBackEnabled = true,
    this.recognizeClipboardLinks = true,
    this.transitionAnimations = true,
    this.closeTabOnMiddleClick = false,
    this.closeTabOnRightClick = false,
    this.closeTabOnDoubleClick = false,
    this.navigationBarMode = NavigationBarMode.automatic,
    this.homeTabOrder = const HomeTabOrder(),
    this.showSidebarInPlaybackTabs = false,
    this.fullTextTooltips = true,
    this.sidebarStyle = defaultSidebarStyle,
    this.wideTabAlignment = defaultWideTabAlignment,
    this.sidebarCollapsed = false,
    this.responsiveLayout = const ResponsiveLayoutSettings.defaults(),
    this.defaultDynamicTab = DynamicPageTab.dynamic,
    this.allowConcurrentPlayback = false,
    this.playbackTabLimit = defaultPlaybackTabLimit,
    this.videoCardHoverPlayback = true,
    this.quickFavorite = false,
    this.mobileMiniPlayerMode = MobileMiniPlayerMode.inApp,
    this.highEnergyProgressEnabled = false,
    this.danmakuArea = 0.75,
    this._danmakuFontScale = 1.0,
    this.androidDanmakuDefaults,
    this.playerControlsMode = PlayerControlsMode.click,
    this.playerDoubleTapAction = PlayerDoubleTapAction.toggleFullscreen,
    this.featuredOverlayMode = FeaturedOverlayMode.shown,
    this.featuredOverlayBackgroundOpacity =
        defaultFeaturedOverlayBackgroundOpacity,
    this.fullscreenSwipeControls = true,
    this.swipeVolumeTarget = SwipeVolumeTarget.system,
    this.playerFullscreenGestureReverse = false,
    this.playerFullscreenGesture = true,
    this.playerShrinkVideo = true,
  }) : theme = AppThemePreference.system,
       appIcon = AppIconPreference.bilisail,
       font = defaultFont,
       interfaceScale = InterfaceScalePreference.automatic,
       systemFontFamily = '',
       cacheImages = true,
       recordSearchHistory = true,
       checkPrereleaseUpdates = false,
       updateMirror = '',
       wheelDampingRatio = 1.3,
       wheelScrollAnimation = defaultWheelScrollAnimation,
       chromiumScrollCurve = ChromiumScrollCurve.easeInOut,
       wheelScrollDistanceMultiplier = 1,
       wheelScrollDurationMultiplier = defaultWheelScrollDurationMultiplier,
       danmakuEnabled = true,
       keepLiveSuperChats = false,
       danmakuShowVip = true,
       danmakuOpacity = 0.8,
       danmakuSendStyle = (mode: 1, color: 0xffffff, colorful: false),
       autoPlay = true,
       featuredAutoPlay = true,
       featuredAutoAdvance = false,
       backgroundPlayback = true,
       windowsMediaControls = true,
       autoMiniPlayerOnBack = false,
       allowAudioMixing = false,
       defaultShowComments = false,
       autoCollapsePlaybackSidebar = false,
       continuousPlayback = false,
       videoContinuation = const VideoContinuation.defaults(),
       playbackMode = PlaybackMode.pause,
       resumePlayback = true,
       playbackProgressReporting = PlaybackProgressReporting.automatic,
       showCollapsedProgress = true,
       preferredQuality = 80,
       preferredLiveQuality = networkLiveQuality,
       preferredMobileQuality = 80,
       preferredMobileLiveQuality = originalLiveQuality,
       liveStreamPreference = LiveStreamPreference.automatic,
       preferredAudioQuality = AudioQualityPreference.aac192,
       preferredVideoCodec = VideoCodecPreference.h264,
       mediaCdn = MediaCdnPreference.automatic,
       directedTrafficEnabled = false,
       superResolution = SuperResolution.off,
       animeOnlySuperResolution = true,
       frameInterpolation = false,
       videoDecoding = VideoDecodingPreference.automatic,
       windowsHdrSwitch = WindowsHdrSwitch.off,
       playbackBackend = PlaybackBackendPreference.mediaKit,
       androidVideoOutput = defaultAndroidVideoOutput,
       nativeVideoLayer = defaultNativeVideoLayer,
       androidAudioOutput = defaultAndroidAudioOutput,
       playbackCache = defaultPlaybackCache,
       defaultPlaybackRate = 1.0,
       playbackRates = PlaybackRates.values,
       rememberPlaybackRate = true,
       defaultVolume = 100.0,
       rememberVolumeGlobally = false,
       audioNormalization = AudioNormalizationMode.off,
       danmakuTopMargin = 0,
       danmakuLineSpacing = 5,
       danmakuSpeed = 1.0,
       danmakuMaxPerSecond = 20,
       danmakuMaxOnScreen = 0,
       danmakuScrollEnabled = true,
       danmakuTopEnabled = true,
       danmakuBottomEnabled = true,
       danmakuFont = DanmakuFontPreference.douyinSans,
       danmakuSystemFontFamily = '',
       danmakuBold = false,
       danmakuStyle = DanmakuStylePreference.shadow,
       danmakuInteractionEnabled = false,
       danmakuMergeDuplicates = false,
       danmakuBlockColored = false,
       danmakuMinimumWeight = 0,
       danmakuOffset = Duration.zero,
       subtitlePreference = SubtitlePreference.off,
       subtitleFont = SubtitleFontPreference.interface,
       subtitleSystemFontFamily = '',
       subtitleFontScale = 1.0,
       subtitleBackgroundOpacity = 0.45,
       subtitleBottomPadding = 24.0,
       sponsorBlockMode = SponsorBlockMode.manual,
       sponsorBlockServerUrl = '',
       autoSkipPgcIntroOutro = false,
       sponsorBlockBottomPadding = 120.0,
       hiddenHomeTabs = const {},
       _danmakuBlockedWords = const [],
       _sponsorBlockCategories = supportedSponsorCategories;

  final ShortcutSettings shortcuts;
  final RecommendationSettings recommendations;
  final ContentFilter commentFilter, dynamicFilter;
  final AppThemePreference theme;
  final AppOrientationPreference orientation;
  final FullScreenDirection fullScreenDirection;
  final AppIconPreference appIcon;
  final WorkspaceNavigationMode navigationMode;
  final AndroidInterfaceMode androidInterfaceMode;
  final TvResourceMode tvResourceMode;
  final int tvSafeInsetPercent;
  final bool predictiveBackEnabled;
  final bool recognizeClipboardLinks;
  final bool transitionAnimations;
  final bool closeTabOnMiddleClick;
  final bool closeTabOnRightClick;
  final bool closeTabOnDoubleClick;
  final NavigationBarMode navigationBarMode;
  final Set<HomeTab> hiddenHomeTabs;
  final HomeTabOrder homeTabOrder;
  final bool showSidebarInPlaybackTabs;
  final bool fullTextTooltips;
  final SidebarStyle sidebarStyle;
  final WideTabAlignment wideTabAlignment;
  final bool sidebarCollapsed;
  final ResponsiveLayoutSettings responsiveLayout;
  final DynamicPageTab defaultDynamicTab;
  final bool allowConcurrentPlayback;

  /// Zero allows unlimited playback tabs in multi-tab mode.
  final int playbackTabLimit;
  bool get concurrentPlaybackEnabled =>
      navigationMode == WorkspaceNavigationMode.multipleTabs &&
      allowConcurrentPlayback;
  final AppFontPreference font;
  final InterfaceScalePreference interfaceScale;
  final String systemFontFamily;
  String? get fontFamily => font.resolveFamily(systemFontFamily);
  final bool cacheImages;
  final bool recordSearchHistory;
  final bool checkPrereleaseUpdates;
  final String updateMirror;

  /// Mouse-wheel spring damping ratio; 1 is critically damped.
  final double wheelDampingRatio;
  final WheelScrollAnimation wheelScrollAnimation;
  final ChromiumScrollCurve chromiumScrollCurve;
  final double wheelScrollDistanceMultiplier;
  final double wheelScrollDurationMultiplier;
  final bool danmakuEnabled;
  final bool keepLiveSuperChats;
  final bool danmakuShowVip;
  final double danmakuOpacity;
  final double _danmakuFontScale;
  // Keep following interface changes until the user explicitly chooses a size.
  final AndroidDanmakuDefaults? androidDanmakuDefaults;
  double get danmakuFontScale {
    final defaults = androidDanmakuDefaults;
    if (defaults == null) return _danmakuFontScale;
    final television = switch (androidInterfaceMode) {
      AndroidInterfaceMode.automatic => defaults.detectedTelevision,
      AndroidInterfaceMode.standard => false,
      AndroidInterfaceMode.television => true,
    };
    return television ? defaults.televisionScale : _danmakuFontScale;
  }

  final ({int mode, int color, bool colorful}) danmakuSendStyle;
  final bool autoPlay;
  final bool featuredAutoPlay;
  final bool featuredAutoAdvance;
  final bool backgroundPlayback;
  final bool windowsMediaControls;
  final MobileMiniPlayerMode mobileMiniPlayerMode;
  final bool autoMiniPlayerOnBack;
  final bool allowAudioMixing;
  final bool defaultShowComments;
  final bool autoCollapsePlaybackSidebar;
  final bool videoCardHoverPlayback;
  final bool continuousPlayback;
  final VideoContinuation videoContinuation;
  bool get continuousRelatedPlayback =>
      videoContinuation.enabled.contains(VideoContinuationSource.related);
  final PlaybackMode playbackMode;
  final bool resumePlayback;
  final PlaybackProgressReporting playbackProgressReporting;
  final bool showCollapsedProgress;
  final bool quickFavorite;
  final bool highEnergyProgressEnabled;
  final PlayerControlsMode playerControlsMode;
  final PlayerDoubleTapAction playerDoubleTapAction;
  final FeaturedOverlayMode featuredOverlayMode;
  final double featuredOverlayBackgroundOpacity;
  final bool fullscreenSwipeControls;
  final SwipeVolumeTarget swipeVolumeTarget;
  final bool playerFullscreenGestureReverse;
  final bool playerFullscreenGesture;
  final bool playerShrinkVideo;
  final int preferredQuality;
  final int preferredLiveQuality;
  final int preferredMobileQuality;
  final int preferredMobileLiveQuality;

  int get wifiLiveQuality => preferredLiveQuality == networkLiveQuality
      ? originalLiveQuality
      : preferredLiveQuality;

  final LiveStreamPreference liveStreamPreference;
  final AudioQualityPreference preferredAudioQuality;
  final VideoCodecPreference preferredVideoCodec;
  final MediaCdnPreference mediaCdn;
  final bool directedTrafficEnabled;

  MediaCdnPolicy mediaCdnFor(PlaybackNetwork? network) {
    if (directedTrafficEnabled &&
        network == PlaybackNetwork.mobile &&
        (mediaCdn == MediaCdnPreference.automatic ||
            mediaCdn == MediaCdnPreference.regular)) {
      return const DirectedTrafficCdn();
    }
    return mediaCdn;
  }

  final SuperResolution superResolution;
  final bool animeOnlySuperResolution;
  final bool frameInterpolation;
  final VideoDecodingPreference videoDecoding;
  final WindowsHdrSwitch windowsHdrSwitch;
  final PlaybackBackendPreference playbackBackend;

  final AndroidVideoOutputPreference androidVideoOutput;
  final bool nativeVideoLayer;
  final AndroidAudioOutput androidAudioOutput;
  final PlaybackCacheSettings playbackCache;

  PlaybackCacheLimits playbackCacheLimits({required bool live}) => live
      ? (forwardMiB: playbackCache.liveForwardMiB, backwardMiB: 0)
      : (
          forwardMiB: playbackCache.videoForwardMiB,
          backwardMiB: playbackCache.videoBackwardMiB,
        );

  final double defaultPlaybackRate;
  final List<double> playbackRates;
  final bool rememberPlaybackRate;
  final double defaultVolume;
  final bool rememberVolumeGlobally;
  final AudioNormalizationMode audioNormalization;
  final double danmakuArea;

  /// Distance from the video surface top, in Flutter logical pixels.
  final double danmakuTopMargin;

  /// Extra logical pixels between rows of text; zero lets them touch.
  final double danmakuLineSpacing;
  final double danmakuSpeed;
  final int danmakuMaxPerSecond;

  /// Zero keeps the renderer's fixed safety cap of 120 comments.
  final int danmakuMaxOnScreen;
  final bool danmakuScrollEnabled;
  final bool danmakuTopEnabled;
  final bool danmakuBottomEnabled;
  final DanmakuFontPreference danmakuFont;
  final String danmakuSystemFontFamily;
  String? get danmakuFontFamily =>
      danmakuFont.resolveFamily(danmakuSystemFontFamily);
  final bool danmakuBold;
  final DanmakuStylePreference danmakuStyle;
  final bool danmakuInteractionEnabled;
  final bool danmakuMergeDuplicates;
  final bool danmakuBlockColored;

  /// Zero disables the server weight filter; missing weights are zero.
  final int danmakuMinimumWeight;

  /// Positive values delay comments; negative values show them earlier.
  final Duration danmakuOffset;
  final List<String> _danmakuBlockedWords;
  List<String> get danmakuBlockedWords => _danmakuBlockedWords;
  final SubtitlePreference subtitlePreference;
  bool get subtitlesEnabled => subtitlePreference != SubtitlePreference.off;
  final SubtitleFontPreference subtitleFont;
  final String subtitleSystemFontFamily;
  String? get subtitleFontFamily =>
      subtitleFont.preference?.resolveFamily(subtitleSystemFontFamily);
  final double subtitleFontScale;
  final double subtitleBackgroundOpacity;
  final double subtitleBottomPadding;
  final SponsorBlockMode sponsorBlockMode;

  /// An empty URL uses the default community server.
  final String sponsorBlockServerUrl;
  final bool autoSkipPgcIntroOutro;
  final double sponsorBlockBottomPadding;
  final List<String> _sponsorBlockCategories;
  List<String> get sponsorBlockCategories => _sponsorBlockCategories;

  AppSettings withHomeTabVisible(HomeTab tab, bool visible) => copyWith(
    hiddenHomeTabs: visible
        ? hiddenHomeTabs.difference({tab})
        : {...hiddenHomeTabs, tab},
  );

  AppSettings copyWith({
    RecommendationSettings? recommendations,
    ContentFilter? commentFilter,
    ContentFilter? dynamicFilter,
    ShortcutSettings? shortcuts,
    AppThemePreference? theme,
    AppOrientationPreference? orientation,
    FullScreenDirection? fullScreenDirection,
    AppIconPreference? appIcon,
    WorkspaceNavigationMode? navigationMode,
    AndroidInterfaceMode? androidInterfaceMode,
    TvResourceMode? tvResourceMode,
    int? tvSafeInsetPercent,
    bool? predictiveBackEnabled,
    bool? recognizeClipboardLinks,
    bool? transitionAnimations,
    bool? closeTabOnMiddleClick,
    bool? closeTabOnRightClick,
    bool? closeTabOnDoubleClick,
    NavigationBarMode? navigationBarMode,
    Set<HomeTab>? hiddenHomeTabs,
    HomeTabOrder? homeTabOrder,
    bool? showSidebarInPlaybackTabs,
    bool? fullTextTooltips,
    SidebarStyle? sidebarStyle,
    WideTabAlignment? wideTabAlignment,
    bool? sidebarCollapsed,
    ResponsiveLayoutSettings? responsiveLayout,
    DynamicPageTab? defaultDynamicTab,
    bool? allowConcurrentPlayback,
    int? playbackTabLimit,
    AppFontPreference? font,
    InterfaceScalePreference? interfaceScale,
    String? systemFontFamily,
    bool? cacheImages,
    bool? recordSearchHistory,
    bool? checkPrereleaseUpdates,
    String? updateMirror,
    double? wheelDampingRatio,
    WheelScrollAnimation? wheelScrollAnimation,
    ChromiumScrollCurve? chromiumScrollCurve,
    double? wheelScrollDistanceMultiplier,
    double? wheelScrollDurationMultiplier,
    bool? danmakuEnabled,
    bool? keepLiveSuperChats,
    bool? danmakuShowVip,
    double? danmakuOpacity,
    double? danmakuFontScale,
    ({int mode, int color, bool colorful})? danmakuSendStyle,
    bool? autoPlay,
    bool? featuredAutoPlay,
    bool? featuredAutoAdvance,
    bool? backgroundPlayback,
    bool? windowsMediaControls,
    MobileMiniPlayerMode? mobileMiniPlayerMode,
    bool? autoMiniPlayerOnBack,
    bool? allowAudioMixing,
    bool? defaultShowComments,
    bool? autoCollapsePlaybackSidebar,
    bool? videoCardHoverPlayback,
    bool? continuousPlayback,
    bool? continuousRelatedPlayback,
    VideoContinuation? videoContinuation,
    PlaybackMode? playbackMode,
    bool? resumePlayback,
    PlaybackProgressReporting? playbackProgressReporting,
    bool? showCollapsedProgress,
    bool? quickFavorite,
    bool? highEnergyProgressEnabled,
    PlayerControlsMode? playerControlsMode,
    PlayerDoubleTapAction? playerDoubleTapAction,
    FeaturedOverlayMode? featuredOverlayMode,
    double? featuredOverlayBackgroundOpacity,
    bool? fullscreenSwipeControls,
    SwipeVolumeTarget? swipeVolumeTarget,
    bool? playerFullscreenGestureReverse,
    bool? playerFullscreenGesture,
    bool? playerShrinkVideo,
    int? preferredQuality,
    int? preferredLiveQuality,
    int? preferredMobileQuality,
    int? preferredMobileLiveQuality,
    LiveStreamPreference? liveStreamPreference,
    AudioQualityPreference? preferredAudioQuality,
    VideoCodecPreference? preferredVideoCodec,
    MediaCdnPreference? mediaCdn,
    bool? directedTrafficEnabled,
    SuperResolution? superResolution,
    bool? animeOnlySuperResolution,
    bool? frameInterpolation,
    VideoDecodingPreference? videoDecoding,
    WindowsHdrSwitch? windowsHdrSwitch,
    PlaybackBackendPreference? playbackBackend,
    AndroidVideoOutputPreference? androidVideoOutput,
    bool? nativeVideoLayer,
    AndroidAudioOutput? androidAudioOutput,
    PlaybackCacheSettings? playbackCache,
    double? defaultPlaybackRate,
    List<double>? playbackRates,
    bool? rememberPlaybackRate,
    double? defaultVolume,
    bool? rememberVolumeGlobally,
    AudioNormalizationMode? audioNormalization,
    double? danmakuArea,
    double? danmakuTopMargin,
    double? danmakuLineSpacing,
    double? danmakuSpeed,
    int? danmakuMaxPerSecond,
    int? danmakuMaxOnScreen,
    bool? danmakuScrollEnabled,
    bool? danmakuTopEnabled,
    bool? danmakuBottomEnabled,
    DanmakuFontPreference? danmakuFont,
    String? danmakuSystemFontFamily,
    bool? danmakuBold,
    DanmakuStylePreference? danmakuStyle,
    bool? danmakuInteractionEnabled,
    bool? danmakuMergeDuplicates,
    bool? danmakuBlockColored,
    int? danmakuMinimumWeight,
    Duration? danmakuOffset,
    List<String>? danmakuBlockedWords,
    SubtitlePreference? subtitlePreference,
    SubtitleFontPreference? subtitleFont,
    String? subtitleSystemFontFamily,
    double? subtitleFontScale,
    double? subtitleBackgroundOpacity,
    double? subtitleBottomPadding,
    SponsorBlockMode? sponsorBlockMode,
    String? sponsorBlockServerUrl,
    bool? autoSkipPgcIntroOutro,
    double? sponsorBlockBottomPadding,
    List<String>? sponsorBlockCategories,
  }) => AppSettings(
    shortcuts: shortcuts ?? this.shortcuts,
    recommendations: recommendations ?? this.recommendations,
    commentFilter: commentFilter ?? this.commentFilter,
    dynamicFilter: dynamicFilter ?? this.dynamicFilter,
    theme: theme ?? this.theme,
    orientation: orientation ?? this.orientation,
    fullScreenDirection: fullScreenDirection ?? this.fullScreenDirection,
    appIcon: appIcon ?? this.appIcon,
    navigationMode: navigationMode ?? this.navigationMode,
    androidInterfaceMode: androidInterfaceMode ?? this.androidInterfaceMode,
    tvResourceMode: tvResourceMode ?? this.tvResourceMode,
    tvSafeInsetPercent: tvSafeInsetPercent ?? this.tvSafeInsetPercent,
    predictiveBackEnabled: predictiveBackEnabled ?? this.predictiveBackEnabled,
    recognizeClipboardLinks:
        recognizeClipboardLinks ?? this.recognizeClipboardLinks,
    transitionAnimations: transitionAnimations ?? this.transitionAnimations,
    closeTabOnMiddleClick: closeTabOnMiddleClick ?? this.closeTabOnMiddleClick,
    closeTabOnRightClick: closeTabOnRightClick ?? this.closeTabOnRightClick,
    closeTabOnDoubleClick: closeTabOnDoubleClick ?? this.closeTabOnDoubleClick,
    navigationBarMode: navigationBarMode ?? this.navigationBarMode,
    hiddenHomeTabs: hiddenHomeTabs ?? this.hiddenHomeTabs,
    homeTabOrder: homeTabOrder ?? this.homeTabOrder,
    showSidebarInPlaybackTabs:
        showSidebarInPlaybackTabs ?? this.showSidebarInPlaybackTabs,
    fullTextTooltips: fullTextTooltips ?? this.fullTextTooltips,
    sidebarStyle: sidebarStyle ?? this.sidebarStyle,
    wideTabAlignment: wideTabAlignment ?? this.wideTabAlignment,
    sidebarCollapsed: sidebarCollapsed ?? this.sidebarCollapsed,
    responsiveLayout: responsiveLayout ?? this.responsiveLayout,
    defaultDynamicTab: defaultDynamicTab ?? this.defaultDynamicTab,
    allowConcurrentPlayback:
        allowConcurrentPlayback ?? this.allowConcurrentPlayback,
    playbackTabLimit: playbackTabLimit ?? this.playbackTabLimit,
    font: font ?? this.font,
    interfaceScale: interfaceScale ?? this.interfaceScale,
    systemFontFamily: systemFontFamily ?? this.systemFontFamily,
    cacheImages: cacheImages ?? this.cacheImages,
    recordSearchHistory: recordSearchHistory ?? this.recordSearchHistory,
    checkPrereleaseUpdates:
        checkPrereleaseUpdates ?? this.checkPrereleaseUpdates,
    updateMirror: updateMirror ?? this.updateMirror,
    wheelDampingRatio: wheelDampingRatio ?? this.wheelDampingRatio,
    wheelScrollAnimation: wheelScrollAnimation ?? this.wheelScrollAnimation,
    chromiumScrollCurve: chromiumScrollCurve ?? this.chromiumScrollCurve,
    wheelScrollDistanceMultiplier:
        wheelScrollDistanceMultiplier ?? this.wheelScrollDistanceMultiplier,
    wheelScrollDurationMultiplier:
        wheelScrollDurationMultiplier ?? this.wheelScrollDurationMultiplier,
    danmakuEnabled: danmakuEnabled ?? this.danmakuEnabled,
    keepLiveSuperChats: keepLiveSuperChats ?? this.keepLiveSuperChats,
    danmakuShowVip: danmakuShowVip ?? this.danmakuShowVip,
    danmakuOpacity: danmakuOpacity ?? this.danmakuOpacity,
    danmakuFontScale: danmakuFontScale ?? _danmakuFontScale,
    androidDanmakuDefaults: danmakuFontScale == null
        ? androidDanmakuDefaults
        : null,
    danmakuSendStyle: danmakuSendStyle ?? this.danmakuSendStyle,
    autoPlay: autoPlay ?? this.autoPlay,
    featuredAutoPlay: featuredAutoPlay ?? this.featuredAutoPlay,
    featuredAutoAdvance: featuredAutoAdvance ?? this.featuredAutoAdvance,
    backgroundPlayback: backgroundPlayback ?? this.backgroundPlayback,
    windowsMediaControls: windowsMediaControls ?? this.windowsMediaControls,
    mobileMiniPlayerMode: mobileMiniPlayerMode ?? this.mobileMiniPlayerMode,
    autoMiniPlayerOnBack: autoMiniPlayerOnBack ?? this.autoMiniPlayerOnBack,
    allowAudioMixing: allowAudioMixing ?? this.allowAudioMixing,
    defaultShowComments: defaultShowComments ?? this.defaultShowComments,
    autoCollapsePlaybackSidebar:
        autoCollapsePlaybackSidebar ?? this.autoCollapsePlaybackSidebar,
    videoCardHoverPlayback:
        videoCardHoverPlayback ?? this.videoCardHoverPlayback,
    playbackMode:
        playbackMode ??
        (continuousPlayback != null
            ? (continuousPlayback ||
                      (continuousRelatedPlayback ??
                          this.continuousRelatedPlayback)
                  ? PlaybackMode.continuous
                  : PlaybackMode.pause)
            : continuousRelatedPlayback == true &&
                  this.playbackMode == PlaybackMode.pause
            ? PlaybackMode.continuous
            : this.playbackMode),
    continuousPlayback: playbackMode != null
        ? playbackMode == PlaybackMode.continuous
        : continuousPlayback ?? this.continuousPlayback,
    videoContinuation:
        videoContinuation ??
        _continuationFor(
          playbackMode,
          continuousPlayback,
          continuousRelatedPlayback,
        ),
    resumePlayback: resumePlayback ?? this.resumePlayback,
    playbackProgressReporting:
        playbackProgressReporting ?? this.playbackProgressReporting,
    showCollapsedProgress: showCollapsedProgress ?? this.showCollapsedProgress,
    quickFavorite: quickFavorite ?? this.quickFavorite,
    highEnergyProgressEnabled:
        highEnergyProgressEnabled ?? this.highEnergyProgressEnabled,
    playerControlsMode: playerControlsMode ?? this.playerControlsMode,
    playerDoubleTapAction: playerDoubleTapAction ?? this.playerDoubleTapAction,
    featuredOverlayMode: featuredOverlayMode ?? this.featuredOverlayMode,
    featuredOverlayBackgroundOpacity:
        featuredOverlayBackgroundOpacity ??
        this.featuredOverlayBackgroundOpacity,
    playerFullscreenGestureReverse:
        playerFullscreenGestureReverse ?? this.playerFullscreenGestureReverse,
    playerFullscreenGesture:
        playerFullscreenGesture ?? this.playerFullscreenGesture,
    playerShrinkVideo: playerShrinkVideo ?? this.playerShrinkVideo,
    fullscreenSwipeControls:
        fullscreenSwipeControls ?? this.fullscreenSwipeControls,
    swipeVolumeTarget: swipeVolumeTarget ?? this.swipeVolumeTarget,
    preferredQuality: preferredQuality ?? this.preferredQuality,
    preferredLiveQuality: preferredLiveQuality ?? this.preferredLiveQuality,
    preferredMobileQuality:
        preferredMobileQuality ?? this.preferredMobileQuality,
    preferredMobileLiveQuality:
        preferredMobileLiveQuality ?? this.preferredMobileLiveQuality,
    liveStreamPreference: liveStreamPreference ?? this.liveStreamPreference,
    preferredAudioQuality: preferredAudioQuality ?? this.preferredAudioQuality,
    preferredVideoCodec: preferredVideoCodec ?? this.preferredVideoCodec,
    mediaCdn: mediaCdn ?? this.mediaCdn,
    directedTrafficEnabled:
        directedTrafficEnabled ?? this.directedTrafficEnabled,
    superResolution: superResolution ?? this.superResolution,
    animeOnlySuperResolution:
        animeOnlySuperResolution ?? this.animeOnlySuperResolution,
    frameInterpolation: frameInterpolation ?? this.frameInterpolation,
    videoDecoding: videoDecoding ?? this.videoDecoding,
    windowsHdrSwitch: windowsHdrSwitch ?? this.windowsHdrSwitch,
    playbackBackend: playbackBackend ?? this.playbackBackend,
    androidVideoOutput: androidVideoOutput ?? this.androidVideoOutput,
    nativeVideoLayer: nativeVideoLayer ?? this.nativeVideoLayer,
    androidAudioOutput: androidAudioOutput ?? this.androidAudioOutput,
    playbackCache: playbackCache ?? this.playbackCache,
    defaultPlaybackRate: defaultPlaybackRate ?? this.defaultPlaybackRate,
    playbackRates: playbackRates ?? this.playbackRates,
    rememberPlaybackRate: rememberPlaybackRate ?? this.rememberPlaybackRate,
    defaultVolume: defaultVolume ?? this.defaultVolume,
    rememberVolumeGlobally:
        rememberVolumeGlobally ?? this.rememberVolumeGlobally,
    audioNormalization: audioNormalization ?? this.audioNormalization,
    danmakuArea: danmakuArea ?? this.danmakuArea,
    danmakuTopMargin: danmakuTopMargin ?? this.danmakuTopMargin,
    danmakuLineSpacing: danmakuLineSpacing ?? this.danmakuLineSpacing,
    danmakuSpeed: danmakuSpeed ?? this.danmakuSpeed,
    danmakuMaxPerSecond: danmakuMaxPerSecond ?? this.danmakuMaxPerSecond,
    danmakuMaxOnScreen: danmakuMaxOnScreen ?? this.danmakuMaxOnScreen,
    danmakuScrollEnabled: danmakuScrollEnabled ?? this.danmakuScrollEnabled,
    danmakuTopEnabled: danmakuTopEnabled ?? this.danmakuTopEnabled,
    danmakuBottomEnabled: danmakuBottomEnabled ?? this.danmakuBottomEnabled,
    danmakuFont: danmakuFont ?? this.danmakuFont,
    danmakuSystemFontFamily:
        danmakuSystemFontFamily ?? this.danmakuSystemFontFamily,
    danmakuBold: danmakuBold ?? this.danmakuBold,
    danmakuStyle: danmakuStyle ?? this.danmakuStyle,
    danmakuInteractionEnabled:
        danmakuInteractionEnabled ?? this.danmakuInteractionEnabled,
    danmakuMergeDuplicates:
        danmakuMergeDuplicates ?? this.danmakuMergeDuplicates,
    danmakuBlockColored: danmakuBlockColored ?? this.danmakuBlockColored,
    danmakuMinimumWeight: danmakuMinimumWeight ?? this.danmakuMinimumWeight,
    danmakuOffset: danmakuOffset ?? this.danmakuOffset,
    danmakuBlockedWords: List.unmodifiable(
      danmakuBlockedWords ?? this.danmakuBlockedWords,
    ),
    subtitlePreference: subtitlePreference ?? this.subtitlePreference,
    subtitleFont: subtitleFont ?? this.subtitleFont,
    subtitleSystemFontFamily:
        subtitleSystemFontFamily ?? this.subtitleSystemFontFamily,
    subtitleFontScale: subtitleFontScale ?? this.subtitleFontScale,
    subtitleBackgroundOpacity:
        subtitleBackgroundOpacity ?? this.subtitleBackgroundOpacity,
    subtitleBottomPadding: subtitleBottomPadding ?? this.subtitleBottomPadding,
    sponsorBlockMode: sponsorBlockMode ?? this.sponsorBlockMode,
    sponsorBlockServerUrl: sponsorBlockServerUrl ?? this.sponsorBlockServerUrl,
    autoSkipPgcIntroOutro: autoSkipPgcIntroOutro ?? this.autoSkipPgcIntroOutro,
    sponsorBlockBottomPadding:
        sponsorBlockBottomPadding ?? this.sponsorBlockBottomPadding,
    sponsorBlockCategories: List.unmodifiable(
      sponsorBlockCategories ?? this.sponsorBlockCategories,
    ),
  );

  static final supportedQualities = List<int>.unmodifiable(
    videoQualityOptions.keys,
  );
  // Live qn values are independent of VOD; zero asks the server to choose.
  static const networkLiveQuality = -1;
  static const originalLiveQuality = 10000;
  static const liveQualityOptions = {
    networkLiveQuality: '随网络（默认）',
    0: '自动',
    80: '流畅',
    150: '高清',
    250: '超清',
    400: '蓝光',
    originalLiveQuality: '原画',
    15000: '2K',
    20000: '4K',
    30000: '杜比',
  };
  static const supportedSponsorCategories = [
    'sponsor',
    'intro',
    'outro',
    'selfpromo',
    'interaction',
    'preview',
  ];

  static VideoContinuation _legacyContinuation(
    PlaybackMode? mode,
    bool? continuous,
    bool related,
  ) {
    const defaults = VideoContinuation.defaults();
    if (!related) {
      // Older users could turn off their last remaining recommendation
      // switch while the selected mode still said "continuous".
      return mode == PlaybackMode.continuous && continuous == false
          ? VideoContinuation(enabled: const {})
          : defaults;
    }
    final normalAdvance = continuous ?? mode == PlaybackMode.continuous;
    if (!normalAdvance && (mode == null || mode == PlaybackMode.continuous)) {
      return const VideoContinuation.relatedAtEnd();
    }
    return defaults.withSource(VideoContinuationSource.related, true);
  }

  VideoContinuation _continuationFor(
    PlaybackMode? mode,
    bool? continuous,
    bool? related,
  ) {
    if (videoContinuation.relatedAtEndOnly &&
        (mode == PlaybackMode.continuous || continuous == true)) {
      return const VideoContinuation.defaults().withSource(
        VideoContinuationSource.related,
        related ?? true,
      );
    }
    if (related == null || related == continuousRelatedPlayback) {
      return videoContinuation;
    }
    if (related &&
        mode == null &&
        continuous != true &&
        playbackMode == PlaybackMode.pause &&
        videoContinuation == const VideoContinuation.defaults()) {
      return const VideoContinuation.relatedAtEnd();
    }
    return videoContinuation.withSource(
      VideoContinuationSource.related,
      related,
    );
  }

  AppSettings normalized() {
    String family(String value) {
      final trimmed = value.trim();
      return trimmed.length <= 200 &&
              !RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)
          ? trimmed
          : '';
    }

    double bounded(double value, double min, double max, double fallback) =>
        value.isFinite ? value.clamp(min, max) : fallback;
    int cacheMiB(int value, int min, int fallback) =>
        value >= min && value <= maximumPlaybackCacheMiB ? value : fallback;
    final subtitleFamily = family(subtitleSystemFontFamily);
    return copyWith(
      updateMirror: normalizeUpdateMirror(updateMirror) ?? '',
      tvSafeInsetPercent:
          tvSafeInsetPercent >= 0 && tvSafeInsetPercent <= maxTvSafeInsetPercent
          ? tvSafeInsetPercent
          : defaultTvSafeInsetPercent,
      playbackTabLimit:
          playbackTabLimit >= 0 && playbackTabLimit <= maxPlaybackTabLimit
          ? playbackTabLimit
          : defaultPlaybackTabLimit,
      playbackCache: (
        videoForwardMiB: cacheMiB(
          playbackCache.videoForwardMiB,
          1,
          defaultPlaybackCache.videoForwardMiB,
        ),
        videoBackwardMiB: cacheMiB(
          playbackCache.videoBackwardMiB,
          0,
          defaultPlaybackCache.videoBackwardMiB,
        ),
        liveForwardMiB: cacheMiB(
          playbackCache.liveForwardMiB,
          1,
          defaultPlaybackCache.liveForwardMiB,
        ),
      ),
      wheelDampingRatio: bounded(wheelDampingRatio, .5, 2, 1.3),
      wheelScrollDistanceMultiplier: bounded(
        wheelScrollDistanceMultiplier,
        .25,
        4,
        1,
      ),
      wheelScrollDurationMultiplier: bounded(
        wheelScrollDurationMultiplier,
        .25,
        3,
        defaultWheelScrollDurationMultiplier,
      ),
      systemFontFamily: family(systemFontFamily),
      danmakuSystemFontFamily: family(danmakuSystemFontFamily),
      preferredQuality: supportedQualities.contains(preferredQuality)
          ? preferredQuality
          : 80,
      preferredLiveQuality: liveQualityOptions.containsKey(preferredLiveQuality)
          ? preferredLiveQuality
          : networkLiveQuality,
      preferredMobileQuality:
          supportedQualities.contains(preferredMobileQuality)
          ? preferredMobileQuality
          : 80,
      preferredMobileLiveQuality:
          preferredMobileLiveQuality != networkLiveQuality &&
              liveQualityOptions.containsKey(preferredMobileLiveQuality)
          ? preferredMobileLiveQuality
          : originalLiveQuality,
      liveStreamPreference: LiveStreamPreference.fromJson(
        liveStreamPreference.toJson(),
      ),
      defaultPlaybackRate: PlaybackRates.nearest(
        defaultPlaybackRate,
        playbackRates,
      ),
      defaultVolume: bounded(defaultVolume, 0, 100, 100),
      featuredOverlayBackgroundOpacity: bounded(
        featuredOverlayBackgroundOpacity,
        0,
        100,
        defaultFeaturedOverlayBackgroundOpacity,
      ),
      danmakuOpacity: bounded(danmakuOpacity, .2, 1, .8),
      danmakuFontScale: androidDanmakuDefaults == null
          ? bounded(danmakuFontScale, .2, 1.5, 1)
          : null,
      danmakuSendStyle: (
        colorful: danmakuSendStyle.colorful,
        mode: const [1, 4, 5].contains(danmakuSendStyle.mode)
            ? danmakuSendStyle.mode
            : 1,
        color: danmakuSendStyle.color >= 0 && danmakuSendStyle.color <= 0xffffff
            ? danmakuSendStyle.color
            : 0xffffff,
      ),
      danmakuArea: bounded(danmakuArea, .25, 1, .75),
      danmakuTopMargin: bounded(danmakuTopMargin, 0, 200, 0),
      danmakuLineSpacing: bounded(danmakuLineSpacing, 0, 100, 5),
      danmakuSpeed: bounded(danmakuSpeed, .5, 2, 1),
      danmakuMaxPerSecond: danmakuMaxPerSecond.clamp(0, 100),
      danmakuMaxOnScreen: danmakuMaxOnScreen.clamp(0, 120),
      danmakuMinimumWeight: danmakuMinimumWeight.clamp(0, 10),
      danmakuOffset: Duration(
        milliseconds: danmakuOffset.inMilliseconds.clamp(-60000, 60000),
      ),
      danmakuBlockedWords: danmakuBlockedWords
          .map((word) => word.trim())
          .where((word) => word.isNotEmpty)
          .map((word) => word.length > 100 ? word.substring(0, 100) : word)
          .toSet()
          .take(200)
          .toList(),
      subtitleFont:
          subtitleFont == SubtitleFontPreference.installed &&
              subtitleFamily.isEmpty
          ? SubtitleFontPreference.interface
          : subtitleFont,
      subtitleSystemFontFamily: subtitleFamily,
      subtitleFontScale: bounded(subtitleFontScale, .5, 2, 1),
      subtitleBackgroundOpacity: bounded(subtitleBackgroundOpacity, 0, 1, .45),
      subtitleBottomPadding: bounded(subtitleBottomPadding, 0, 240, 24),
      sponsorBlockServerUrl:
          normalizeSponsorBlockServerUrl(sponsorBlockServerUrl) ?? '',
      sponsorBlockBottomPadding: bounded(
        sponsorBlockBottomPadding,
        0,
        240,
        120,
      ),
      sponsorBlockCategories: sponsorBlockCategories
          .where(supportedSponsorCategories.contains)
          .toSet()
          .toList(),
    );
  }

  static String? normalizeSponsorBlockServerUrl(String input) {
    final value = input.trim();
    if (value.isEmpty) return '';
    if (RegExp(r'[\s\\]').hasMatch(value)) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      return null;
    }
    return uri
        .replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''))
        .toString();
  }
}
