import 'package:bili_api/bili_api.dart';
import 'package:bilisail/domain/content_filter.dart';
import 'package:bilisail/domain/dynamic_post.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/comments/domain/comments_repository.dart';
import 'package:bilisail/shared/data/dynamic_post_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normalizes bounded literal terms and ignores case', () {
    final input = ['  ', ' a+B ', 'a+B', '【', 'aaba', 'x' * 65, 'a\u0000b'];
    final filter = ContentFilter(keywords: input);
    input.clear();
    expect(filter.keywords, ['a+B', '【', 'aaba']);
    expect(filter.matches('123A+b4'), isTrue);
    expect(filter.matches('aaab'), isFalse);
    expect(filter.matches('aaaba'), isTrue);
    expect(filter.matches('【开箱】'), isTrue);
    expect(() => filter.keywords.clear(), throwsUnsupportedError);
    expect(
      ContentFilter(keywords: List.generate(300, (i) => '$i')).keywords,
      hasLength(256),
    );
    expect(filter.copyWith(keywords: []).enabled, isFalse);
  });

  final words = ContentFilter(keywords: ['预告', 'SPAM']);
  final goods = ContentFilter(blockGoods: true);

  test('changing rules clears a pause and starts a new page count', () {
    final pages = FilteredPageLimit<String>((text, f) => f.matches(text));
    for (var p = 0; p < 3; p++) {
      pages.record(words, ['SPAM']);
    }
    expect(pages.pausedFor(words, ['SPAM']), isTrue);
    final updated = words.copyWith(keywords: ['new']);
    expect(pages.pausedFor(updated, ['SPAM']), isFalse);
    pages.record(updated, ['new']);
    expect(pages.pausedFor(updated, ['SPAM']), isFalse);
    pages.record(updated, ['new']);
    expect(pages.pausedFor(updated, ['SPAM']), isFalse);
    pages.record(updated, ['new']);
    expect(pages.pausedFor(updated, ['SPAM']), isTrue);
    pages.record(updated, ['new']);
    expect(pages.pausedFor(updated, ['SPAM']), isFalse);
  });

  test('comment filters use the message and explicit product signals only', () {
    const ordinary = CommentEntry(
      id: '1',
      author: '预告',
      message: '购买建议 https://b23.tv/a',
      linkTitles: {'https://b23.tv/a': 'spam'},
    );
    const ad = CommentEntry(
      id: '2',
      author: '乙',
      message: 'spAm',
      isPinned: true,
    );
    const promotion = CommentEntry(
      id: '3',
      author: '丙',
      message: '看这里 https://gaoneng.bilibili.com/tetris/1',
    );
    const product = CommentEntry(
      id: '4',
      author: '丁',
      message: '链接',
      hasGoodsLink: true,
    );
    expect(ordinary.blockedBy(words), isFalse);
    expect(ordinary.blockedBy(goods), isFalse);
    expect(ad.blockedBy(words), isTrue);
    expect(ad.blockedBy(goods), isFalse);
    expect(promotion.blockedBy(words), isFalse);
    expect(promotion.blockedBy(goods), isTrue);
    expect(product.withLike(true).withUpPin(true).blockedBy(goods), isTrue);
    expect(product.blockedBy(const ContentFilter.disabled()), isFalse);
  });

  test('matches original or forwarded captions, Opus and media titles', () {
    final items = [
      DynamicPost(id: '1', title: '预告'),
      DynamicPost(id: '2', text: '预告片'),
      DynamicPost(
        id: '3',
        video: const VideoSummary(
          id: VideoId('BV117BkBsEWw'),
          title: 'SpAm',
          author: '视频作者',
          coverUrl: '',
          duration: Duration.zero,
        ),
      ),
      for (final kind in [
        DynamicCardKind.pgc,
        DynamicCardKind.season,
        DynamicCardKind.course,
        DynamicCardKind.ugc,
        DynamicCardKind.article,
      ])
        DynamicPost(
          id: '4',
          contentCards: [DynamicContentCard(kind: kind, title: '预告')],
        ),
      mapDynamicPost(ApiDynamicPost(id: '5', opusSummary: '预告')),
      mapDynamicPost(ApiDynamicPost(id: '6', descriptionText: '预告')),
    ];
    for (final item in items) {
      expect(item.blockedBy(words), isTrue);
      expect(DynamicPost(id: '6', original: item).blockedBy(words), isTrue);
      expect(item.blockedBy(goods), isFalse);
    }
    final normal = DynamicPost(
      id: '7',
      authorName: '预告',
      contentCards: const [
        DynamicContentCard(kind: DynamicCardKind.vote, title: '预告'),
      ],
    );
    expect(normal.blockedBy(words), isFalse);
    expect(normal.blockedBy(goods), isFalse);
  });

  test('goods survive forwarded mapping and management changes', () {
    final post = mapDynamicPost(
      ApiDynamicPost(
        id: '1',
        original: ApiDynamicPost(id: '2', hasGoods: true),
      ),
    );
    expect(post.withManagement(pinned: true).blockedBy(goods), isTrue);
    expect(post.blockedBy(words), isFalse);
    final card = DynamicPost(
      id: '3',
      contentCards: const [
        DynamicContentCard(kind: DynamicCardKind.goods, title: '商品'),
      ],
    );
    expect(card.blockedBy(goods), isTrue);
    expect(card.blockedBy(const ContentFilter.disabled()), isFalse);
  });
}
