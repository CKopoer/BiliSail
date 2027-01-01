/// Scan every UTF-16 offset to preserve overlapping and literal matches.
final class KeywordIndex {
  static const maximumKeywords = 256;
  static const maximumKeywordLength = 64;

  static List<String> normalize(
    Iterable<String> input, {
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

  /// The caller owns normalization. Danmaku uses case-sensitive literals and
  /// its own length limit, unlike recommendation and content filters.
  static KeywordIndex? compile(
    List<String> words, {
    bool caseSensitive = false,
  }) => words.isEmpty ? null : KeywordIndex._(words, caseSensitive);

  KeywordIndex._(List<String> words, this._caseSensitive) {
    for (final word in words) {
      final term = _caseSensitive ? word : word.toLowerCase();
      if (words.length == 1 || term.isEmpty) {
        _literal = term;
        return;
      }
      if (term.length == 1) {
        _singles.add(term.codeUnitAt(0));
      } else {
        (_byPrefix[_prefix(term, 0)] ??= []).add(term);
      }
    }
  }

  final bool _caseSensitive;
  String? _literal;
  final _singles = <int>{};
  final _byPrefix = <int, List<String>>{};

  static int _prefix(String text, int offset) =>
      (text.codeUnitAt(offset) << 16) | text.codeUnitAt(offset + 1);

  bool matches(String value) {
    final text = _caseSensitive ? value : value.toLowerCase();
    final literal = _literal;
    if (literal != null) return text.contains(literal);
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
