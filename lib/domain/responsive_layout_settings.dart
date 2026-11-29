enum PlaybackSplitStyle { automatic, right, below }

enum PlaybackSplitPage { video, pgc, live, course }

enum CardCoverGroup { home, videoDynamic, mine }

enum CardCoverRatio {
  widescreen(16 / 9),
  standard(4 / 3);

  const CardCoverRatio(this.aspectRatio);

  final double aspectRatio;
}

/// Responsive layout preferences, with width breakpoints in logical pixels.
final class ResponsiveLayoutSettings {
  ResponsiveLayoutSettings({
    List<int>? videoGridMinWidths,
    Map<CardCoverGroup, CardCoverRatio> cardCoverRatios = const {},
    int navigationBarBreakpoint = 600,
    int sidebarExpandedWidth = 1600,
    int playbackSideBySideWidth = 1000,
    double playbackSidebarWidth = defaultPlaybackSidebarWidth,
    Map<PlaybackSplitPage, PlaybackSplitStyle> playbackSplitStyles = const {},
    double? articleWidthFraction,
  }) : cardCoverRatios = Map.unmodifiable(cardCoverRatios),
       videoGridMinWidths =
           videoGridMinWidths != null &&
               validVideoGridWidths(videoGridMinWidths)
           ? List.unmodifiable(videoGridMinWidths)
           : null,
       navigationBarBreakpoint =
           navigationBarBreakpoint >= 320 && navigationBarBreakpoint <= 6000
           ? navigationBarBreakpoint
           : 600,
       sidebarExpandedWidth =
           sidebarExpandedWidth >= 600 && sidebarExpandedWidth <= 6000
           ? sidebarExpandedWidth
           : 1600,
       playbackSideBySideWidth =
           playbackSideBySideWidth >= minPlaybackSideBySideWidth &&
               playbackSideBySideWidth <= 6000
           ? playbackSideBySideWidth
           : 1000,
       playbackSidebarWidth =
           playbackSidebarWidth >= minPlaybackSidebarWidth &&
               playbackSidebarWidth <= maxPlaybackSidebarWidth
           ? playbackSidebarWidth
           : defaultPlaybackSidebarWidth,
       playbackSplitStyles = Map.unmodifiable(playbackSplitStyles),
       articleWidthFraction =
           articleWidthFraction != null &&
               articleWidthFraction >= minArticleWidthFraction &&
               articleWidthFraction <= maxArticleWidthFraction
           ? articleWidthFraction
           : null;

  const ResponsiveLayoutSettings.defaults()
    : cardCoverRatios = const {},
      videoGridMinWidths = null,
      navigationBarBreakpoint = 600,
      sidebarExpandedWidth = 1600,
      playbackSideBySideWidth = 1000,
      playbackSidebarWidth = defaultPlaybackSidebarWidth,
      playbackSplitStyles = const {},
      articleWidthFraction = null;

  static const defaultPlaybackSplitStyle = PlaybackSplitStyle.right;
  static const minPlaybackSideBySideWidth = 600;
  static const minPlaybackSidebarWidth = 300.0;
  static const defaultPlaybackSidebarWidth = 380.0;
  static const maxPlaybackSidebarWidth = 420.0;
  static const minArticleWidthFraction = .3;
  static const maxArticleWidthFraction = .7;

  static const defaultVideoGridMinWidths = [
    300,
    492,
    1100,
    1380,
    1660,
    1940,
    2220,
    2500,
    2780,
    3060,
    3340,
  ];

  /// Null retains the original card-width and nonlinear font-scaling rules.
  /// Custom entries are the minimum grid widths for 2 through 12 columns.
  final List<int>? videoGridMinWidths;
  final Map<CardCoverGroup, CardCoverRatio> cardCoverRatios;

  CardCoverRatio cardCoverRatioFor(CardCoverGroup group) =>
      cardCoverRatios[group] ?? CardCoverRatio.widescreen;

  final int navigationBarBreakpoint;
  final int sidebarExpandedWidth;
  final int playbackSideBySideWidth;
  final double playbackSidebarWidth;
  final Map<PlaybackSplitPage, PlaybackSplitStyle> playbackSplitStyles;

  PlaybackSplitStyle playbackSplitStyleFor(PlaybackSplitPage page) =>
      playbackSplitStyles[page] ?? defaultPlaybackSplitStyle;

  /// Null uses the reader's automatic width based on the available space.
  final double? articleWidthFraction;

  static bool validVideoGridWidths(List<int>? values) {
    if (values == null || values.length != 11) return false;
    var previous = 199;
    for (final width in values) {
      if (width <= previous || width > 12000) return false;
      previous = width;
    }
    return true;
  }

  ResponsiveLayoutSettings copyWith({
    List<int>? videoGridMinWidths,
    bool resetVideoGrid = false,
    Map<CardCoverGroup, CardCoverRatio>? cardCoverRatios,
    int? navigationBarBreakpoint,
    int? sidebarExpandedWidth,
    int? playbackSideBySideWidth,
    double? playbackSidebarWidth,
    Map<PlaybackSplitPage, PlaybackSplitStyle>? playbackSplitStyles,
    double? articleWidthFraction,
  }) => ResponsiveLayoutSettings(
    videoGridMinWidths: resetVideoGrid
        ? null
        : videoGridMinWidths ?? this.videoGridMinWidths,
    cardCoverRatios: cardCoverRatios ?? this.cardCoverRatios,
    navigationBarBreakpoint:
        navigationBarBreakpoint ?? this.navigationBarBreakpoint,
    sidebarExpandedWidth: sidebarExpandedWidth ?? this.sidebarExpandedWidth,
    playbackSplitStyles: playbackSplitStyles ?? this.playbackSplitStyles,
    playbackSideBySideWidth:
        playbackSideBySideWidth ?? this.playbackSideBySideWidth,
    playbackSidebarWidth: playbackSidebarWidth ?? this.playbackSidebarWidth,
    articleWidthFraction: articleWidthFraction ?? this.articleWidthFraction,
  );
}
