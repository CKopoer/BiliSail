import 'package:flutter/foundation.dart';

import '../domain/recommendation_settings.dart';
import '../domain/responsive_layout_settings.dart';
import '../features/settings/domain/app_settings.dart';
import '../features/settings/domain/shortcut_settings.dart';

AppOrientationPreference orientationForPlatform(
  TargetPlatform platform, {
  required bool television,
}) => platform == TargetPlatform.android && television
    ? AppOrientationPreference.landscape
    : AppOrientationPreference.automatic;

ShortcutSettings shortcutSettingsForPlatform(TargetPlatform platform) =>
    ShortcutSettings.defaults(
      useAppleDefaults:
          platform == TargetPlatform.macOS || platform == TargetPlatform.iOS,
      desktopShortcuts: switch (platform) {
        TargetPlatform.windows ||
        TargetPlatform.macOS ||
        TargetPlatform.linux => true,
        _ => false,
      },
    );

ShortcutSettings get defaultShortcuts =>
    shortcutSettingsForPlatform(defaultTargetPlatform);

/// Mobile navigation uses system back without desktop workspace chrome.
bool workspaceHeaderVisibleForPlatform(TargetPlatform platform) =>
    platform != TargetPlatform.android && platform != TargetPlatform.iOS;

bool get workspaceHeaderVisible =>
    workspaceHeaderVisibleForPlatform(defaultTargetPlatform);

MobileMiniPlayerMode mobileMiniPlayerModeForPlatform(TargetPlatform platform) =>
    platform == TargetPlatform.android
    ? MobileMiniPlayerMode.system
    : MobileMiniPlayerMode.inApp;

bool quickFavoriteForPlatform(
  TargetPlatform platform, {
  bool television = false,
}) =>
    platform == TargetPlatform.iOS ||
    (platform == TargetPlatform.android && !television);

bool highEnergyProgressEnabledForPlatform(TargetPlatform platform) =>
    platform == TargetPlatform.windows || platform == TargetPlatform.macOS;

bool get defaultHighEnergyProgressEnabled =>
    highEnergyProgressEnabledForPlatform(defaultTargetPlatform);

bool videoCardHoverPlaybackForPlatform(TargetPlatform platform) =>
    platform != TargetPlatform.android;

bool get defaultVideoCardHoverPlayback =>
    videoCardHoverPlaybackForPlatform(defaultTargetPlatform);

bool fullTextTooltipsForPlatform(TargetPlatform platform) =>
    platform != TargetPlatform.android && platform != TargetPlatform.iOS;

bool get defaultFullTextTooltips =>
    fullTextTooltipsForPlatform(defaultTargetPlatform);

CardCoverRatio homeCardCoverRatioForPlatform(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.android || TargetPlatform.iOS => CardCoverRatio.standard,
      _ => CardCoverRatio.widescreen,
    };

CardCoverRatio get defaultHomeCardCoverRatio =>
    homeCardCoverRatioForPlatform(defaultTargetPlatform);

RecommendationSource recommendationSourceForPlatform(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.android || TargetPlatform.iOS => RecommendationSource.app,
      _ => RecommendationSource.web,
    };

RecommendationSource get defaultRecommendationSource =>
    recommendationSourceForPlatform(defaultTargetPlatform);

double danmakuAreaForPlatform(TargetPlatform platform) =>
    platform == TargetPlatform.android ? .5 : .75;

double get defaultDanmakuArea => danmakuAreaForPlatform(defaultTargetPlatform);

double danmakuFontScaleForPlatform(
  TargetPlatform platform, {
  bool television = false,
}) => switch (platform) {
  TargetPlatform.android => television ? .85 : .6,
  TargetPlatform.windows || TargetPlatform.macOS || TargetPlatform.linux => .8,
  _ => 1.0,
};

double get defaultDanmakuFontScale =>
    danmakuFontScaleForPlatform(defaultTargetPlatform);

PlayerControlsMode playerControlsModeForPlatform(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.windows ||
      TargetPlatform.macOS ||
      TargetPlatform.linux => PlayerControlsMode.dynamic,
      _ => PlayerControlsMode.click,
    };

PlayerControlsMode get defaultPlayerControlsMode =>
    playerControlsModeForPlatform(defaultTargetPlatform);

PlayerDoubleTapAction playerDoubleTapActionForPlatform(
  TargetPlatform platform,
) => switch (platform) {
  TargetPlatform.windows ||
  TargetPlatform.macOS ||
  TargetPlatform.linux => PlayerDoubleTapAction.toggleFullscreen,
  _ => PlayerDoubleTapAction.playPause,
};

PlayerDoubleTapAction get defaultPlayerDoubleTapAction =>
    playerDoubleTapActionForPlatform(defaultTargetPlatform);

FeaturedSource featuredSourceForPlatform(
  FeaturedSource preference,
  TargetPlatform platform,
) {
  if (preference != FeaturedSource.automatic) return preference;
  return switch (platform) {
    TargetPlatform.android || TargetPlatform.iOS => FeaturedSource.mobile,
    _ => FeaturedSource.desktop,
  };
}
