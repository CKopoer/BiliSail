import 'package:bilisail/domain/clipboard_playback_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const bv = 'BV17x411w7KC';
  final parse = ClipboardPlaybackLink.parse;

  test(
    'recognizes playback destinations and preserves only validated intent',
    () {
      for (final entry in <String, String>{
        'bv17x411w7KC': '/video/$bv',
        '看这个【$bv】': '/video/$bv',
        'm.bilibili.com/video/$bv.html?p=2&t=83&from=share':
            '/video/$bv?p=2&start_progress=83000',
        'bilibili://video/$bv?cid=123&dm_progress=8000':
            '/video/$bv?cid=123&start_progress=5000',
        'https://b23.tv/$bv?start_progress=1234':
            '/video/$bv?start_progress=1234',
        'https://www.bilibili.com/video/$bv?t=NaN&p=0': '/video/$bv',
        'https://live.bilibili.com/blanc/123/?from=share': '/live/123',
        '//live.bilibili.com/123': '/live/123',
        'bilibili://live/123': '/live/123',
        'www.bilibili.com/bangumi/play/ss456': '/pgc/season/456',
        'bilibili://pgc/season/ep/123?t=3':
            '/pgc/episode/123?start_progress=3000',
        'https://www.bilibili.com/cheese/play/ep789': '/course/episode/789',
        'bilibili://cheese/season/123': '/course/season/123',
      }.entries) {
        final link = parse(entry.key);
        expect(link?.target.toString(), entry.value, reason: entry.key);
        expect(link?.lookup, isNull);
      }
    },
  );

  test(
    'share copy prefers the first valid link over a title containing IDs',
    () {
      final link = parse(
        '【$bv 和 av123】https://b23.tv/A7k2MpQ?secret=x&t=5，live.bilibili.com/9',
      );
      expect(link?.kind, ClipboardLinkKind.short);
      expect(link?.lookup.toString(), 'https://b23.tv/A7k2MpQ');
      expect(link?.target.toString(), '/short/A7k2MpQ?start_progress=5000');
      expect(
        link?.resolvedTarget('/video/$bv?p=3')?.toString(),
        '/video/$bv?p=3&start_progress=5000',
      );
      expect(link?.resolvedTarget('/live/123')?.toString(), '/live/123');
      for (final result in [
        null,
        '/user/1',
        '/dynamic/1',
        '/search?q=test',
        '/offline/1',
        '/video/unknown',
        '/live/0',
        '/pgc/episode/-1',
        'https://evil.example/live/1',
        '//evil.example/live/1',
      ]) {
        expect(link?.resolvedTarget(result), isNull);
      }
      expect(
        parse('点这里：https://example.com/abc （live.bilibili.com/12）。')?.id,
        '12',
      );
    },
  );

  test(
    'AV lookup carries the part and time without sending share parameters',
    () {
      for (final text in [
        'AV170001',
        'bilibili://video/170001',
        'https://b23.tv/av170001',
      ]) {
        expect(
          parse(text)?.lookup.toString(),
          'https://www.bilibili.com/video/av170001',
        );
      }
      final av = parse('bilibili://video/170001?p=2&t=5.5');
      expect(
        av?.resolvedTarget('/video/$bv')?.toString(),
        '/video/$bv?p=2&start_progress=5500',
      );
    },
  );

  test(
    'does not extract IDs from unrelated URLs, credentials or invalid hosts',
    () {
      for (final text in [
        '',
        '170001',
        'av0',
        'xx$bv',
        '${bv}a',
        'av99999999999999999999',
        'a' * 8193 + ' $bv',
        'https://www.bilibili.com.evil.example/video/$bv',
        'https://user@www.bilibili.com/video/$bv',
        'https://evil.example/?url=https://b23.tv/ABC123',
        'https://evil.example/?id=$bv',
        'ftp://www.bilibili.com/video/$bv',
        'www.bilibili.com:123/video/$bv',
        'https://live.bilibili.com/0',
        'live.bilibili.com/-1',
        'bilibili://space/123',
        't.bilibili.com/123',
        'https://b23.tv/',
        'https://b23.tv/abc/123',
        'https://search.bilibili.com/all?keyword=$bv',
      ]) {
        expect(parse(text), isNull, reason: text);
      }
    },
  );

  test('same destination is quiet unless a new part or seek is requested', () {
    final current = Uri.parse('/video/$bv?p=2&cid=123&tab=1');
    expect(parse(bv)?.alreadyOpen(current), isTrue);
    expect(parse('b23.tv/$bv?p=2')?.alreadyOpen(current), isTrue);
    expect(parse('b23.tv/$bv?p=3')?.alreadyOpen(current), isFalse);
    expect(parse('b23.tv/$bv?t=12')?.alreadyOpen(current), isFalse);
  });
}
