import 'keyword_index.dart';

/// Each list has independent rules. Compile once when the preference changes.
final class ContentFilter {
  factory ContentFilter({
    List<String> keywords = const [],
    bool blockGoods = false,
  }) {
    final words = KeywordIndex.normalize(keywords);
    return ContentFilter._(words, blockGoods, KeywordIndex.compile(words));
  }

  const ContentFilter._(this.keywords, this.blockGoods, this._index);
  const ContentFilter.disabled() : this._(const [], false, null);

  final List<String> keywords;
  final bool blockGoods;
  final KeywordIndex? _index;

  bool get enabled => blockGoods || _index != null;
  bool matches(String text) => _index?.matches(text) ?? false;

  ContentFilter copyWith({List<String>? keywords, bool? blockGoods}) =>
      ContentFilter(
        keywords: keywords ?? this.keywords,
        blockGoods: blockGoods ?? this.blockGoods,
      );

  factory ContentFilter.fromJson(Object? value) {
    if (value is! Map<String, Object?>) return const ContentFilter.disabled();
    final raw = value['keywords'];
    return ContentFilter(
      keywords: raw is List
          ? raw.take(KeywordIndex.maximumKeywords).whereType<String>().toList()
          : const [],
      blockGoods: value['blockGoods'] == true,
    );
  }

  Map<String, Object?> toJson() => {
    'keywords': keywords,
    'blockGoods': blockGoods,
  };
}

/// Stop automatic pagination after three pages with no visible items. Keep
/// server cursors and raw rows intact for manual continuation and refiltering.
final class FilteredPageLimit<T> {
  FilteredPageLimit(this._blocked);
  final bool Function(T, ContentFilter) _blocked;
  static const _pageLimit = 3;
  int _hiddenPages = 0;
  ContentFilter? _filter;

  // The first page can arrive before preferences finish loading. Treat the
  // retained rows as one page when the rule changes, without refetching.
  bool pausedFor(ContentFilter filter, Iterable<T> retained) {
    if (!identical(filter, _filter)) record(filter, retained, reset: true);
    return _hiddenPages >= _pageLimit;
  }

  void record(ContentFilter filter, Iterable<T> rows, {bool reset = false}) {
    if (reset || !identical(filter, _filter) || _hiddenPages >= _pageLimit) {
      _hiddenPages = 0;
    }
    _filter = filter;
    if (!filter.enabled ||
        rows.isEmpty ||
        !rows.every((row) => _blocked(row, filter))) {
      _hiddenPages = 0;
      return;
    }
    _hiddenPages++;
  }
}
