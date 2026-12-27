import 'video.dart';
import 'recommendation_source.dart';
export 'recommendation_source.dart';

enum FeaturedSource { automatic, desktop, mobile }

enum RecommendationSurface { recommended, discovery, related }

final class RecommendationSettings {
  RecommendationSettings({
    this.source = RecommendationSource.web,
    int appColumn = defaultAppRecommendationColumn,
    this.featuredSource = FeaturedSource.automatic,
    this.homeAsGuest = false,
    this.popularAsGuest = false,
    this.featuredAsGuest = false,
    this.liveAsGuest = false,
    this.openStoryCardsInFeed = _defaultOpenStoryCardsInFeed,
    this.reportInteractions = _defaultReportInteractions,
    this.keepPrevious = false,
    this.showPreviousMarker = true,
    int minimumLikeRatio = 0,
    int minimumDurationSeconds = 0,
    int minimumPlayCount = 0,
    List<String> titleKeywords = const [],
    List<String> uploaderKeywords = const [],
    List<String> categoryKeywords = const [],
    this.exemptFollowed = true,
    this.filterRelated = true,
  }) : appColumn = appRecommendationColumns.contains(appColumn)
           ? appColumn
           : defaultAppRecommendationColumn,
       minimumLikeRatio =
           minimumLikeRatio >= 0 && minimumLikeRatio <= maximumLikeRatio
           ? minimumLikeRatio
           : 0,
       minimumDurationSeconds =
           minimumDurationSeconds >= 0 &&
               minimumDurationSeconds <= maximumDurationSeconds
           ? minimumDurationSeconds
           : 0,
       minimumPlayCount =
           minimumPlayCount >= 0 && minimumPlayCount <= maximumPlayCount
           ? minimumPlayCount
           : 0,
       titleKeywords = _keywords(titleKeywords),
       uploaderKeywords = _keywords(
         uploaderKeywords,
         maximum: maximumUploaderKeywords,
       ),
       categoryKeywords = _keywords(categoryKeywords);

  const RecommendationSettings.defaults({
    this.source = RecommendationSource.web,
    this.featuredSource = FeaturedSource.automatic,
  }) : appColumn = defaultAppRecommendationColumn,
       homeAsGuest = false,
       popularAsGuest = false,
       featuredAsGuest = false,
       liveAsGuest = false,
       openStoryCardsInFeed = _defaultOpenStoryCardsInFeed,
       reportInteractions = _defaultReportInteractions,
       keepPrevious = false,
       showPreviousMarker = true,
       minimumLikeRatio = 0,
       minimumDurationSeconds = 0,
       minimumPlayCount = 0,
       titleKeywords = const [],
       uploaderKeywords = const [],
       categoryKeywords = const [],
       exemptFollowed = true,
       filterRelated = true;

  static const _defaultOpenStoryCardsInFeed = false;
  static const _defaultReportInteractions = true;
  static const likeRatios = [0, 1, 2, 3, 4];
  static const durations = [0, 30, 60, 90, 120];
  static const playCounts = [0, 50, 100, 500, 1000];
  static const maximumKeywords = 256;
  static const maximumUploaderKeywords = 1000;
  static const maximumKeywordLength = 64;
  static const maximumLikeRatio = 100;
  static const maximumDurationSeconds = 604800;
  static const maximumPlayCount = 2147483647;

  final bool homeAsGuest, popularAsGuest, featuredAsGuest, liveAsGuest;
  final bool openStoryCardsInFeed, reportInteractions;
  final bool keepPrevious, showPreviousMarker, exemptFollowed, filterRelated;
  final RecommendationSource source;
  final int appColumn;
  final FeaturedSource featuredSource;
  final int minimumLikeRatio, minimumDurationSeconds, minimumPlayCount;
  final List<String> titleKeywords, uploaderKeywords, categoryKeywords;

  Object get filterKey => (
    minimumLikeRatio,
    minimumDurationSeconds,
    minimumPlayCount,
    titleKeywords.join('\u0000'),
    uploaderKeywords.join('\u0000'),
    categoryKeywords.join('\u0000'),
    exemptFollowed,
    filterRelated,
  );

  static List<String> _keywords(
    List<String> input, {
    int maximum = maximumKeywords,
  }) => List.unmodifiable(
    input
        .take(maximum)
        .map((word) => word.trim())
        .where(
          (word) =>
              word.isNotEmpty &&
              word.length <= maximumKeywordLength &&
              !word.contains('\u0000'),
        )
        .toSet(),
  );

  factory RecommendationSettings.fromJson(
    Object? value, {
    RecommendationSource defaultSource = RecommendationSource.web,
  }) {
    if (value is! Map<String, Object?>) {
      return RecommendationSettings.defaults(source: defaultSource);
    }
    bool flag(String key, bool fallback) =>
        value[key] is bool ? value[key] as bool : fallback;
    int number(String key) => value[key] is int ? value[key] as int : 0;
    List<String> words(String key, {int maximum = maximumKeywords}) =>
        value[key] is List
        ? (value[key] as List).take(maximum).whereType<String>().toList()
        : const [];
    return RecommendationSettings(
      source:
          RecommendationSource.values
              .where((item) => item.name == value['source'])
              .firstOrNull ??
          defaultSource,
      appColumn: number('appColumn'),
      featuredSource:
          FeaturedSource.values
              .where((s) => s.name == value['featuredSource'])
              .firstOrNull ??
          FeaturedSource.automatic,
      homeAsGuest: flag('homeAsGuest', false),
      popularAsGuest: flag('popularAsGuest', false),
      featuredAsGuest: flag('featuredAsGuest', false),
      liveAsGuest: flag('liveAsGuest', false),
      openStoryCardsInFeed: flag(
        'openStoryCardsInFeed',
        _defaultOpenStoryCardsInFeed,
      ),
      reportInteractions: flag(
        'reportInteractions',
        _defaultReportInteractions,
      ),
      keepPrevious: flag('keepPrevious', false),
      showPreviousMarker: flag('showPreviousMarker', true),
      minimumLikeRatio: number('minimumLikeRatio'),
      minimumDurationSeconds: number('minimumDurationSeconds'),
      minimumPlayCount: number('minimumPlayCount'),
      titleKeywords: words('titleKeywords'),
      uploaderKeywords: words(
        'uploaderKeywords',
        maximum: maximumUploaderKeywords,
      ),
      categoryKeywords: words('categoryKeywords'),
      exemptFollowed: flag('exemptFollowed', true),
      filterRelated: flag('filterRelated', true),
    );
  }

  Map<String, Object?> toJson() => {
    'source': source.name,
    'appColumn': appColumn,
    'featuredSource': featuredSource.name,
    'homeAsGuest': homeAsGuest,
    'popularAsGuest': popularAsGuest,
    'featuredAsGuest': featuredAsGuest,
    'liveAsGuest': liveAsGuest,
    'openStoryCardsInFeed': openStoryCardsInFeed,
    'reportInteractions': reportInteractions,
    'keepPrevious': keepPrevious,
    'showPreviousMarker': showPreviousMarker,
    'minimumLikeRatio': minimumLikeRatio,
    'minimumDurationSeconds': minimumDurationSeconds,
    'minimumPlayCount': minimumPlayCount,
    'titleKeywords': titleKeywords,
    'uploaderKeywords': uploaderKeywords,
    'categoryKeywords': categoryKeywords,
    'exemptFollowed': exemptFollowed,
    'filterRelated': filterRelated,
  };

  RecommendationSettings copyWith({
    RecommendationSource? source,
    int? appColumn,
    FeaturedSource? featuredSource,
    bool? homeAsGuest,
    bool? popularAsGuest,
    bool? featuredAsGuest,
    bool? liveAsGuest,
    bool? openStoryCardsInFeed,
    bool? reportInteractions,
    bool? keepPrevious,
    bool? showPreviousMarker,
    int? minimumLikeRatio,
    int? minimumDurationSeconds,
    int? minimumPlayCount,
    List<String>? titleKeywords,
    List<String>? uploaderKeywords,
    List<String>? categoryKeywords,
    bool? exemptFollowed,
    bool? filterRelated,
  }) => RecommendationSettings(
    source: source ?? this.source,
    appColumn: appColumn ?? this.appColumn,
    featuredSource: featuredSource ?? this.featuredSource,
    homeAsGuest: homeAsGuest ?? this.homeAsGuest,
    popularAsGuest: popularAsGuest ?? this.popularAsGuest,
    featuredAsGuest: featuredAsGuest ?? this.featuredAsGuest,
    liveAsGuest: liveAsGuest ?? this.liveAsGuest,
    openStoryCardsInFeed: openStoryCardsInFeed ?? this.openStoryCardsInFeed,
    reportInteractions: reportInteractions ?? this.reportInteractions,
    keepPrevious: keepPrevious ?? this.keepPrevious,
    showPreviousMarker: showPreviousMarker ?? this.showPreviousMarker,
    minimumLikeRatio: minimumLikeRatio ?? this.minimumLikeRatio,
    minimumDurationSeconds:
        minimumDurationSeconds ?? this.minimumDurationSeconds,
    minimumPlayCount: minimumPlayCount ?? this.minimumPlayCount,
    titleKeywords: titleKeywords ?? this.titleKeywords,
    uploaderKeywords: uploaderKeywords ?? this.uploaderKeywords,
    categoryKeywords: categoryKeywords ?? this.categoryKeywords,
    exemptFollowed: exemptFollowed ?? this.exemptFollowed,
    filterRelated: filterRelated ?? this.filterRelated,
  );
}

/// Compiled once per preference change; callers filter incoming pages, never
/// scroll frames. Literal terms avoid unbounded user-defined regex execution.
final class RecommendationFilter {
  RecommendationFilter(this.settings)
    : _titles = _index(settings.titleKeywords),
      _uploaders = _index(settings.uploaderKeywords),
      _categories = _index(settings.categoryKeywords);

  final RecommendationSettings settings;
  final _KeywordIndex? _titles, _uploaders, _categories;

  static _KeywordIndex? _index(List<String> words) =>
      words.isEmpty ? null : _KeywordIndex(words);

  bool enabledFor(RecommendationSurface surface) =>
      (surface != RecommendationSurface.related || settings.filterRelated) &&
      (_titles != null ||
          _uploaders != null ||
          _categories != null ||
          settings.minimumLikeRatio > 0 ||
          settings.minimumPlayCount > 0 ||
          surface != RecommendationSurface.discovery &&
              settings.minimumDurationSeconds > 0);

  bool allows(
    VideoSummary video,
    RecommendationSurface surface, {
    String? fallbackCategoryName,
  }) {
    if (!enabledFor(surface)) return true;
    if (surface == RecommendationSurface.recommended &&
        settings.exemptFollowed &&
        video.isFollowed == true) {
      return true;
    }
    final play = video.playCount;
    final likes = video.likeCount;
    if (play != null && play >= 0) {
      if (play < settings.minimumPlayCount) return false;
      if (likes != null &&
          likes >= 0 &&
          likes * 100 < settings.minimumLikeRatio * play) {
        return false;
      }
    }
    if (surface != RecommendationSurface.discovery &&
        video.duration > Duration.zero &&
        video.duration.inSeconds < settings.minimumDurationSeconds) {
      return false;
    }
    if (_titles?.matches(video.title) == true) return false;
    // Non-video cards can use the author line for a navigation label.
    if (_uploaders != null &&
        video.recommendationCard?.isVideo != false &&
        _uploaders.matches(video.author)) {
      return false;
    }
    final category = video.categoryName ?? fallbackCategoryName;
    return category == null || _categories?.matches(category) != true;
  }
}

/// Scan every UTF-16 offset to preserve overlapping and literal matches.
final class _KeywordIndex {
  _KeywordIndex(List<String> words) {
    for (final word in words) {
      final term = word.toLowerCase();
      if (term.length == 1) {
        _singles.add(term.codeUnitAt(0));
      } else {
        (_byPrefix[_prefix(term, 0)] ??= []).add(term);
      }
    }
  }

  final _singles = <int>{};
  final _byPrefix = <int, List<String>>{};

  static int _prefix(String text, int offset) =>
      (text.codeUnitAt(offset) << 16) | text.codeUnitAt(offset + 1);

  bool matches(String value) {
    final text = value.toLowerCase();
    for (var i = 0; i < text.length; i++) {
      if (_singles.isNotEmpty && _singles.contains(text.codeUnitAt(i))) {
        return true;
      }
      if (_byPrefix.isEmpty || i + 1 == text.length) continue;
      final candidates = _byPrefix[_prefix(text, i)];
      if (candidates == null) continue;
      for (final term in candidates) {
        if (text.startsWith(term, i)) return true;
      }
    }
    return false;
  }
}
