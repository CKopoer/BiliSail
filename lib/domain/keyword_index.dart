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

  static KeywordIndex? compile(List<String> words) =>
      words.isEmpty ? null : KeywordIndex._(words);

  KeywordIndex._(List<String> words) {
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
