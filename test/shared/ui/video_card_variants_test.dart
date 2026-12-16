import '../../support/douyin_sans_test_font.dart';
import '../../support/material_tooltip_finder.dart';

import 'package:bilisail/app/theme.dart';
import 'package:bilisail/domain/responsive_layout_settings.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/shared/ui/app_cover_image.dart';
import 'package:bilisail/shared/ui/bili_badges.dart';
import 'package:bilisail/shared/ui/highlighted_text.dart';
import 'package:bilisail/shared/ui/responsive_layout_scope.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:bilisail/shared/ui/video_card_cover.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('uses the separate 4:3 image when the video supplies one', (
    tester,
  ) async {
    const wideUrl = 'https://i0.hdslb.com/pic.jpg';
    const standardUrl = 'https://i0.hdslb.com/cover43.jpg';
    for (final (ratio, alternate, expected, feedback) in [
      (CardCoverRatio.widescreen, standardUrl, wideUrl, null),
      (CardCoverRatio.standard, standardUrl, standardUrl, null),
      (CardCoverRatio.standard, null, wideUrl, null),
      (
        CardCoverRatio.standard,
        standardUrl,
        standardUrl,
        const VideoCardFeedback(),
      ),
    ]) {
      await tester.pumpWidget(
        _app(
          ratio: ratio,
          feedback: feedback,
          video: VideoSummary(
            id: const VideoId('BV1234567890'),
            title: '测试视频',
            author: '测试UP',
            duration: const Duration(minutes: 3),
            coverUrl: wideUrl,
            cover43Url: alternate == null ? null : Uri.parse(alternate),
          ),
        ),
      );
      final finder = find.byType(AppCoverImage);
      final image = tester.widget<AppCoverImage>(finder);
      expect(image.url, expected);
      expect(image.fit, BoxFit.cover);
      expect(
        image.errorBuilder?.call(
          tester.element(finder),
          StateError('image load failed'),
          null,
        ),
        isA<ColoredBox>(),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('4:3 keeps card width, frees the full title and moves the menu', (
    tester,
  ) async {
    var opens = 0;
    VideoCardMenuAction? selected;
    Future<void> show(CardCoverRatio ratio) => tester.pumpWidget(
      _app(
        width: 140,
        scale: 2,
        ratio: ratio,
        showReason: true,
        menu: VideoCardMenu(
          actions: const [VideoCardMenuAction.removeHistory],
          onSelected: (action) => selected = action,
        ),
        onTap: () => opens++,
      ),
    );
    final card = find.byType(VideoCard);
    final cover = find.byType(AspectRatio);
    final title = find.byType(HighlightedText);
    final more = find.byKey(const ValueKey('video-card-title-menu'));
    final date = find.text('今天投稿');
    await show(CardCoverRatio.widescreen);
    final wideCover = tester.getSize(cover);
    final wideTitle = tester.getRect(title);
    expect(wideCover.aspectRatio, closeTo(16 / 9, .001));
    expect(date, findsOneWidget);
    expect(tester.getTopLeft(more), wideTitle.topRight);

    await show(CardCoverRatio.standard);
    final standardCover = tester.getRect(cover);
    final standardTitle = tester.getRect(title);
    final menu = tester.getRect(more);
    expect(tester.getSize(card).width, 140);
    expect(standardCover.width, wideCover.width);
    expect(standardCover.size.aspectRatio, closeTo(4 / 3, .001));
    expect(standardTitle.right, standardCover.right);
    expect(standardTitle.width, greaterThan(wideTitle.width));
    expect(menu.right, standardCover.right);
    expect(menu.top, greaterThan(standardTitle.bottom));
    expect(menu.center.dy, tester.getCenter(find.text('测试UP')).dy);
    expect(date, findsNothing);
    expect(find.text('测试UP'), findsOneWidget);
    expect(find.text('3万点赞'), findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除记录'));
    await tester.pumpAndSettle();
    expect(selected, VideoCardMenuAction.removeHistory);
    expect(opens, 0);

    await show(CardCoverRatio.widescreen);
    expect(tester.getSize(cover), wideCover);
    expect(tester.getSize(title).width, wideTitle.width);
    expect(date, findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('4:3 feedback preserves the card size while hiding the menu', (
    tester,
  ) async {
    const ratio = CardCoverRatio.standard;
    const menu = VideoCardMenu(actions: [VideoCardMenuAction.notInterested]);
    await tester.pumpWidget(_app(width: 140, ratio: ratio, menu: menu));
    final card = find.byType(VideoCard);
    final size = tester.getSize(card);
    await tester.pumpWidget(
      _app(
        width: 140,
        ratio: ratio,
        menu: menu,
        feedback: const VideoCardFeedback(busy: false),
      ),
    );
    expect(tester.getSize(card), size);
    expect(find.byKey(const ValueKey('video-card-title-menu')), findsNothing);
  });

  testWidgets('a video cover clips its content only once', (tester) async {
    await tester.pumpWidget(_app());
    expect(
      find.descendant(
        of: find.byType(VideoCardCover),
        matching: find.byType(ClipRRect),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
  setUpAll(() async {
    await loadDouyinSansTestFont();
    await (FontLoader('HarmonyOS Sans')
          ..addFont(
            rootBundle.load(
              'assets/fonts/harmonyos_sans/HarmonyOS_Sans_SC_Regular.ttf',
            ),
          )
          ..addFont(
            rootBundle.load(
              'assets/fonts/harmonyos_sans/HarmonyOS_Sans_SC_Medium.ttf',
            ),
          ))
        .load();
  });

  testWidgets('numeric and decimal text counts share units and semantics', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    const cases = <({int? count, String label})>[
      (count: null, label: '—'),
      (count: 0, label: '0'),
      (count: 9999, label: '9999'),
      (count: 10000, label: '1.0万'),
      (count: 12345, label: '1.2万'),
      (count: 100000000, label: '1.0亿'),
      (count: 123456789, label: '1.2亿'),
    ];
    try {
      for (final asText in [false, true]) {
        for (final item in cases) {
          await tester.pumpWidget(
            _app(
              video: VideoSummary(
                id: const VideoId('BV1234567890'),
                title: '测试视频',
                coverUrl: '',
                author: '测试UP',
                duration: const Duration(minutes: 3),
                playCount: asText ? null : item.count,
                danmakuCount: asText ? null : item.count,
              ),
              playCountText: asText ? item.count?.toString() ?? '' : '',
              danmakuCountText: asText ? item.count?.toString() ?? '' : '',
            ),
          );
          expect(find.text(item.label), findsNWidgets(2));
          expect(
            find.bySemanticsLabel(
              RegExp(
                RegExp.escape('观看 ${item.label}，弹幕 ${item.label}，时长 03:00'),
              ),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      }
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'server count text takes precedence and preserves abbreviations',
    (tester) async {
      const video = VideoSummary(
        id: VideoId('BV1234567890'),
        title: '测试视频',
        coverUrl: '',
        author: '测试UP',
        duration: Duration(minutes: 3),
        playCount: 9,
        danmakuCount: 8,
      );
      for (final labels in [
        ('12345', '100000000', '1.2万', '1.0亿'),
        ('1.23万', '2.34亿', '1.23万', '2.34亿'),
        ('—', '未知', '—', '未知'),
      ]) {
        await tester.pumpWidget(
          _app(
            video: video,
            playCountText: labels.$1,
            danmakuCountText: labels.$2,
          ),
        );
        expect(find.text(labels.$3), findsOneWidget);
        expect(find.text(labels.$4), findsOneWidget);
        expect(find.text('9'), findsNothing);
        expect(find.text('8'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('blank count text falls back without replacing zero or missing', (
    tester,
  ) async {
    const video = VideoSummary(
      id: VideoId('BV1234567890'),
      title: '测试视频',
      coverUrl: '',
      author: '测试UP',
      duration: Duration(minutes: 3),
      playCount: 12345,
    );
    await tester.pumpWidget(
      _app(video: video, playCountText: ' ', danmakuCountText: ''),
    );
    expect(find.text('1.2万'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    await tester.pumpWidget(
      _app(video: video, playCountText: '0', danmakuCountText: '0'),
    );
    expect(find.text('0'), findsNWidgets(2));
    expect(find.text('1.2万'), findsNothing);
    expect(find.text('—'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'compact cards keep fitting cover and author metadata on one row',
    (tester) async {
      const video = VideoSummary(
        id: VideoId('BV1234567890'),
        title: '只要双腿跑得快，没有打骂只有爱',
        coverUrl: '',
        author: 'QQ漫画社',
        duration: Duration(minutes: 2, seconds: 11),
        playCount: 5396,
        danmakuCount: 7,
      );
      for (final width in [140.0, 183.0, 220.0]) {
        await tester.pumpWidget(
          _app(width: width, video: video, publishText: '9-29'),
        );
        await tester.pumpAndSettle();
        final play = tester.getRect(find.text('5396'));
        final danmaku = tester.getRect(find.text('7'));
        final duration = tester.getRect(find.text('02:11'));
        expect(play.center.dy, closeTo(duration.center.dy, .01));
        expect(danmaku.center.dy, closeTo(duration.center.dy, .01));
        expect(play.right, lessThan(danmaku.left));
        expect(danmaku.right, lessThan(duration.left));
        expect(
          tester.getCenter(find.text(video.author)).dy,
          closeTo(tester.getCenter(find.text('9-29')).dy, .01),
        );
        for (final label in ['5396', '7', '02:11', video.author, '9-29']) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(label),
              matching: find.byType(RichText),
            ),
          );
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: '$width: $label',
          );
        }
        expect(tester.takeException(), isNull, reason: 'width=$width');
      }
    },
  );

  testWidgets(
    'cover metadata changes width tiers and keeps hour-long videos on one row',
    (tester) async {
      const video = VideoSummary(
        id: VideoId('BV1234567890'),
        title: '去台湾地区管辖的马祖列岛旅行',
        coverUrl: '',
        author: '赖导AboutLai',
        duration: Duration(hours: 1, minutes: 50, seconds: 56),
        playCount: 963000,
        danmakuCount: 10000,
      );
      const labels = ['96.3万', '1.0万', '1:50:56'];
      for (final (width, fontSize) in [
        (300.0, 13.0),
        (240.0, 13.0),
        (239.0, 11.0),
        (220.0, 11.0),
        (180.0, 11.0),
        (179.0, 10.0),
        (170.0, 10.0),
      ]) {
        await tester.pumpWidget(_app(width: width, video: video));
        await tester.pumpAndSettle();
        final duration = tester.getRect(find.text(labels.last));
        for (final label in labels) {
          final text = find.text(label);
          expect(tester.widget<Text>(text).style?.fontSize, fontSize);
          expect(
            tester.getCenter(text).dy,
            closeTo(duration.center.dy, .01),
            reason: '$width: $label',
          );
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: text, matching: find.byType(RichText)),
          );
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: '$width: $label',
          );
        }
        expect(tester.takeException(), isNull, reason: 'width=$width');
      }

      await tester.pumpWidget(_app(width: 170, scale: 2, video: video));
      await tester.pumpAndSettle();
      for (final label in labels) {
        final text = find.text(label);
        expect(tester.widget<Text>(text).style?.fontSize, 10);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: text, matching: find.byType(RichText)),
        );
        expect(paragraph.textScaler.scale(10), 20);
      }
      expect(
        tester.getCenter(find.text(labels.last)).dy,
        greaterThan(tester.getCenter(find.text(labels.first)).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('long titles and authors ellipsize as card width changes', (
    tester,
  ) async {
    const video = VideoSummary(
      id: VideoId('BV1234567890'),
      title:
          '这是一个很长的视频标题，用来验证卡片宽度改变后最多展示两行，剩余的所有内容都应该以省略号结束，'
          '即使在较宽的卡片中也不能出现第三行，更不能直接裁掉文本而不展示省略号',
      coverUrl: '',
      author: '这是一个很长很长很长很长很长很长很长的UP主名称',
      duration: Duration(hours: 100, minutes: 28, seconds: 32),
      playCount: 192800000,
      danmakuCount: 32000,
      recommendationReason: '3万点赞',
    );
    for (final scale in [1.0, 2.0]) {
      double? previousAuthorWidth;
      for (final width in [140.0, 183.0, 360.0]) {
        await tester.pumpWidget(
          _app(
            width: width,
            scale: scale,
            showUpBadge: true,
            showReason: true,
            query: '视频',
            video: video,
            publishText: '2025-09-29',
          ),
        );
        await tester.pumpAndSettle();
        final title = find.byWidgetPredicate(
          (widget) =>
              widget is Text && widget.textSpan?.toPlainText() == video.title,
        );
        final author = find.text(video.author);
        final titleParagraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: title, matching: find.byType(RichText)),
        );
        final authorParagraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: author, matching: find.byType(RichText)),
        );
        expect(
          titleParagraph.didExceedMaxLines,
          isTrue,
          reason: '$width, $scale',
        );
        expect(titleParagraph.maxLines, 2);
        expect(titleParagraph.overflow, TextOverflow.ellipsis);
        expect(findMaterialTooltip(video.title), findsOneWidget);
        expect(authorParagraph.didExceedMaxLines, isTrue);
        expect(authorParagraph.maxLines, 1);
        expect(authorParagraph.overflow, TextOverflow.ellipsis);
        final authorWidth = tester.getSize(author).width;
        if (previousAuthorWidth != null) {
          expect(authorWidth, greaterThan(previousAuthorWidth));
        }
        previousAuthorWidth = authorWidth;
        expect(
          tester.getCenter(author).dy,
          closeTo(tester.getCenter(find.text('2025-09-29')).dy, .01),
        );
        expect(tester.takeException(), isNull, reason: '$width, scale=$scale');
      }
    }
  });

  testWidgets('title tooltip follows overflow, hover and font scaling', (
    tester,
  ) async {
    const video = VideoSummary(
      id: VideoId('BV1234567890'),
      title: '测试视频标题完整名称随着窗口大小和文字缩放变化',
      coverUrl: '',
      author: '测试UP',
      duration: Duration(minutes: 3),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    addTearDown(mouse.removePointer);
    var opened = 0;
    for (final query in ['', '视频']) {
      for (final (width, scale, overflowing) in [
        (300.0, 1.0, false),
        (160.0, 1.0, true),
        (300.0, 1.0, false),
        (300.0, 2.0, true),
      ]) {
        await tester.pumpWidget(
          _app(
            width: width,
            scale: scale,
            query: query,
            video: video,
            menu: const VideoCardMenu(
              actions: [VideoCardMenuAction.watchLater],
            ),
            onTap: () => opened++,
          ),
        );
        await tester.pumpAndSettle();
        final title = find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.maxLines == 2 &&
              (widget.data ?? widget.textSpan?.toPlainText()) == video.title,
        );
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: title, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, overflowing);
        expect(
          findMaterialTooltip(video.title),
          overflowing ? findsOneWidget : findsNothing,
        );
        await mouse.moveTo(tester.getCenter(title));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is RichText && widget.text.toPlainText() == video.title,
          ),
          overflowing ? findsNWidgets(2) : findsOneWidget,
        );
        await tester.tap(title);
        await mouse.moveTo(const Offset(700, 500));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    }
    expect(opened, 8);
  });

  testWidgets('mixed Chinese and English title wraps beside the compact menu', (
    tester,
  ) async {
    const video = VideoSummary(
      id: VideoId('BV1234567890'),
      title: '第一视角装车解说： TREK 5代 Domane SL 首装',
      coverUrl: '',
      author: 'HJS单车-黄技师',
      duration: Duration(minutes: 15, seconds: 57),
    );
    const menu = VideoCardMenu(actions: [VideoCardMenuAction.removeHistory]);
    for (final (width, query, wordFits) in [
      (282.0, '', false),
      (292.0, '', true),
      (292.0, 'Domane', true),
    ]) {
      await tester.pumpWidget(
        _app(width: width, video: video, query: query, menu: menu),
      );

      final paragraph = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText() == video.title,
        ),
      );
      Rect wordBox(String word) {
        final start = video.title.indexOf(word);
        return paragraph
            .getBoxesForSelection(
              TextSelection(
                baseOffset: start,
                extentOffset: start + word.length,
              ),
            )
            .single
            .toRect();
      }

      final trekTop = wordBox('TREK').top;
      final domaneTop = wordBox('Domane').top;
      final slTop = wordBox('SL').top;
      expect(domaneTop, wordFits ? trekTop : greaterThan(trekTop));
      expect(slTop, wordFits ? greaterThan(domaneTop) : domaneTop);
      final menuWidth = tester
          .getSize(find.byKey(const ValueKey('video-card-title-menu')))
          .width;
      expect(
        paragraph.size.width + menuWidth,
        tester.getSize(find.byType(AspectRatio)).width,
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(findMaterialTooltip(video.title), findsNothing);
    }
  });

  testWidgets('search highlights titles with UP badge and hides feed reasons', (
    tester,
  ) async {
    await tester.pumpWidget(_app(showUpBadge: true, query: '视频'));
    expect(find.byType(BiliUpBadge), findsOneWidget);
    expect(find.text('3万点赞'), findsNothing);
    expect(find.text('测试视频', findRichText: true), findsOneWidget);
    final title = tester.widget<Text>(
      find.byWidgetPredicate(
        (widget) => widget is Text && widget.textSpan?.toPlainText() == '测试视频',
      ),
    );
    final span = title.textSpan as TextSpan;
    expect((span.children?.last as TextSpan).style?.color, BiliTheme.accent);
    final cover = tester.getSize(find.byType(AspectRatio));
    expect(cover.width / cover.height, closeTo(16 / 9, .001));
    final progress = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(progress.value, .4);
  });

  testWidgets(
    'recommendation reasons use spare space beside the author before ellipsizing',
    (tester) async {
      const reason = '因为你关注了相关内容而推荐';
      const menu = VideoCardMenu(actions: [VideoCardMenuAction.notInterested]);
      RenderParagraph paragraph(String label) => tester.renderObject(
        find.descendant(of: find.text(label), matching: find.byType(RichText)),
      );

      for (final ratio in [
        CardCoverRatio.widescreen,
        CardCoverRatio.standard,
      ]) {
        for (final scale in [1.0, 1.3]) {
          for (final width in [300.0, 180.0, 300.0]) {
            await tester.pumpWidget(
              _app(
                width: width * scale,
                scale: scale,
                ratio: ratio,
                showReason: true,
                reason: reason,
                publishText: '9-29',
                menu: menu,
              ),
            );
            final author = tester.getRect(find.text('测试UP'));
            final trailing = ratio == CardCoverRatio.standard
                ? find.byKey(const ValueKey('video-card-title-menu'))
                : find.text('9-29');
            expect(paragraph(reason).didExceedMaxLines, width == 180);
            expect(paragraph('测试UP').didExceedMaxLines, isFalse);
            expect(
              author.left,
              greaterThan(tester.getRect(find.text(reason)).right),
            );
            expect(
              author.right,
              lessThanOrEqualTo(tester.getRect(trailing).left),
            );
            expect(tester.takeException(), isNull);
          }
        }
      }
    },
  );

  testWidgets(
    'recommendation badges fit narrow windows and large text in both themes',
    (tester) async {
      for (final width in [220.0, 300.0, 360.0]) {
        for (final scale in [1.0, 2.0]) {
          for (final dark in [false, true]) {
            await tester.pumpWidget(
              _app(width: width, scale: scale, dark: dark, showReason: true),
            );
            await tester.pumpAndSettle();
            expect(find.text('3万点赞'), findsOneWidget);
            expect(find.byType(BiliUpBadge), findsNothing);
            final card = tester.getRect(find.byType(VideoCard));
            for (final label in ['3万点赞', '测试UP', '今天投稿']) {
              final rect = tester.getRect(find.text(label));
              expect(rect.right, lessThanOrEqualTo(card.right));
              expect(rect.bottom, lessThanOrEqualTo(card.bottom));
            }
            expect(
              tester.takeException(),
              isNull,
              reason: 'width=$width, scale=$scale, dark=$dark',
            );
          }
        }
      }
    },
  );

  testWidgets('missing or blank recommendation reasons create no label', (
    tester,
  ) async {
    for (final reason in [null, '', ' ']) {
      await tester.pumpWidget(_app(showReason: true, reason: reason));
      expect(find.text('已关注'), findsNothing);
      expect(find.text('3万点赞'), findsNothing);
      expect(find.text('测试UP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}

Widget _app({
  double width = 360,
  CardCoverRatio ratio = CardCoverRatio.widescreen,
  double scale = 1,
  bool dark = false,
  bool showUpBadge = false,
  bool showReason = false,
  String query = '',
  String? reason = '3万点赞',
  VideoSummary? video,
  String playCountText = '',
  String danmakuCountText = '',
  String publishText = '今天投稿',
  VideoCardMenu? menu,
  VideoCardFeedback? feedback,
  VoidCallback? onTap,
}) => MaterialApp(
  theme: dark ? BiliTheme.dark() : BiliTheme.light(),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: ResponsiveLayoutScope(
            settings: ResponsiveLayoutSettings(
              cardCoverRatios: {CardCoverGroup.home: ratio},
            ),
            child: VideoCard(
              video:
                  video ??
                  VideoSummary(
                    id: const VideoId('BV1234567890'),
                    title: '测试视频',
                    coverUrl: '',
                    author: '测试UP',
                    duration: const Duration(minutes: 3),
                    recommendationReason: reason,
                  ),
              showUpBadge: showUpBadge,
              showRecommendationReason: showReason,
              highlightQuery: query,
              publishText: publishText,
              playCountText: playCountText,
              danmakuCountText: danmakuCountText,
              progress: .4,
              menu: menu,
              feedback: feedback,
              onTap: onTap ?? () {},
            ),
          ),
        ),
      ),
    ),
  ),
);
