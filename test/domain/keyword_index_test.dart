import 'dart:math';

import 'package:bilisail/domain/keyword_index.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('case-sensitive matching preserves literal UTF-16 substring rules', () {
    final long = '词' * 100;
    final random = Random(123);
    final words = ['Aa', 'aaba', '单', '🚀', 'x+y', long, 'a\u0000b'];
    final texts = [
      '',
      'aa',
      'aA',
      'Aa',
      'aaaba',
      '简单',
      '🚀!',
      'xxy',
      '(x+y)',
      'a\u0000b',
      long.substring(1),
      'x$long',
      'a\uD83D',
      for (var i = 0; i < 200; i++) '共同前缀${random.nextInt(400)}',
    ];
    for (final rules in [
      <String>[],
      ['Aa'],
      ['\uD83D', 'bb'],
      words,
      [for (var i = 0; i < 200; i++) '共同前缀${i * 2}'],
    ]) {
      final index = KeywordIndex.compile(rules, caseSensitive: true);
      for (final text in texts) {
        expect(
          index?.matches(text) ?? false,
          rules.any(text.contains),
          reason: text,
        );
      }
    }
  });

  test('default filters continue to ignore case for one or many terms', () {
    for (final words in [
      ['ABC'],
      ['XYZ', 'ABC'],
    ]) {
      expect(KeywordIndex.compile(words)?.matches('...abc...'), isTrue);
    }
  });
}
