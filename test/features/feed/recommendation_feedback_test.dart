import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/page_result.dart';
import 'package:bilisail/domain/recommendation_settings.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/feed/application/feed_controller.dart';
import 'package:bilisail/features/feed/domain/feed_repository.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/presentation/feed_screen.dart';
import 'package:bilisail/features/video/application/video_card_preview_playback.dart';
import 'package:bilisail/features/video/domain/video_card_interactions.dart';
import 'package:bilisail/features/video/domain/video_actions_repository.dart';
import 'package:bilisail/shared/application/recommendation_filter_provider.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/paged_scroll_viewport.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:bilisail/shared/ui/video_card_cover.dart';
import 'package:bilisail/shared/ui/video_card_interaction_scope.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _video = VideoSummary(
  id: VideoId('BV1234567890'),
  title: '推荐视频',
  coverUrl: '',
  author: '测试作者',
  duration: Duration(seconds: 60),
  recommendationFeedback: RecommendationFeedback(
    aid: '42',
    goto: 'av',
    trackId: 'original-track',
    ownerMid: '7',
  ),
);
const _neighbor = VideoSummary(
  id: VideoId('BV1234567891'),
  title: '相邻视频',
  coverUrl: '',
  author: '测试作者',
  duration: Duration(seconds: 60),
);
final _undo = find.byKey(const ValueKey('video-card-feedback-undo'));
const _uploaderAction = '不想看此 UP 主';
const _uploaderNotice = '已反馈，将减少该 UP 主的内容推荐';
const _contentNotice = '已反馈，将减少此类内容推荐';

void main() {
  setUpAll(() async {
    await (FontLoader('HarmonyOS Sans')..addFont(
          rootBundle.load(
            'assets/fonts/harmonyos_sans/HarmonyOS_Sans_SC_Regular.ttf',
          ),
        ))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  testWidgets(
    'feedback and undo retain both card positions and block duplicate undo',
    (tester) async {
      final repository = _Repository();
      await tester.pumpWidget(_feed(repository));
      await tester.pumpAndSettle();
      final first = find.byType(VideoCard).first;
      final neighbor = find.byType(VideoCard).last;
      final firstRect = tester.getRect(first);
      final neighborRect = tester.getRect(neighbor);
      var neighborBuilds = 0;
      var viewportBuilds = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is PagedScrollViewport) viewportBuilds++;
        if (element.widget case VideoCard(:final video)
            when video.id == _neighbor.id) {
          neighborBuilds++;
        }
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      await tester.tap(
        find.byKey(const ValueKey('video-card-title-menu')).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('不感兴趣'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('内容不感兴趣'), findsNothing);
      expect(find.text(_contentNotice), findsNothing);
      repository.writes.single.complete();
      await tester.pumpAndSettle();
      expect(find.text('内容不感兴趣'), findsOneWidget);
      expect(find.text('将减少此类内容推荐'), findsOneWidget);
      expect(find.text(_contentNotice), findsOneWidget);
      expect(tester.getRect(first), firstRect);
      expect(tester.getRect(neighbor), neighborRect);
      expect(find.byType(VideoCardCover), findsOneWidget);
      await tester.tap(_undo);
      await tester.pump();
      expect(tester.widget<TextButton>(_undo).onPressed, isNull);
      await tester.tap(_undo);
      expect(repository.undoCalls, 1);
      repository.writes.last.complete();
      await tester.pumpAndSettle();
      expect(find.text('内容不感兴趣'), findsNothing);
      expect(tester.getRect(first), firstRect);
      expect(tester.getRect(neighbor), neighborRect);
      expect(find.byType(VideoCardCover), findsNWidgets(2));
      expect(neighborBuilds, 0, reason: 'Feedback only updates its own card');
      expect(
        viewportBuilds,
        0,
        reason: 'Feedback does not invalidate the viewport',
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    for (final width in [390.0, 1100.0]) {
      testWidgets('uploader feedback menu and notice on $platform at $width', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 720);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final source = platform == TargetPlatform.windows
            ? RecommendationSource.desktop
            : RecommendationSource.web;
        final repository = _Repository(source: source);
        await tester.pumpWidget(_feed(repository, platform: platform));
        await tester.pumpAndSettle();
        final menu = find.byKey(const ValueKey('video-card-title-menu')).first;
        if (platform == TargetPlatform.windows) {
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: tester.getCenter(menu));
          await tester.pump();
          addTearDown(mouse.removePointer);
        }
        await tester.tap(menu);
        await tester.pumpAndSettle();
        expect(
          find.byType(BottomSheet),
          width < 600 ? findsOneWidget : findsNothing,
        );
        expect(find.text('不感兴趣'), findsOneWidget);
        expect(find.text(_uploaderAction), findsOneWidget);
        await tester.tap(find.text(_uploaderAction));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(_uploaderNotice), findsNothing);
        final feedback = repository.feedbacks.single;
        expect(feedback.target, RecommendationFeedbackTarget.uploader);
        expect(feedback.source, source);
        repository.writes.single.complete();
        await tester.pumpAndSettle();
        expect(find.text(_uploaderNotice), findsOneWidget);
        expect(find.text(_uploaderAction), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        expect(find.text(_uploaderNotice), findsNothing);
        expect(find.text(_uploaderAction), findsOneWidget);
        await tester.tap(_undo);
        await tester.pump();
        expect(repository.feedbacks.last, same(feedback));
        repository.writes.last.complete();
        await tester.pumpAndSettle();
        expect(find.text(_uploaderAction), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final unknown in [false, true]) {
    testWidgets('undo failure keeps overlay and allows a new click: $unknown', (
      tester,
    ) async {
      final repository = _Repository();
      await tester.pumpWidget(_feed(repository));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('video-card-title-menu')).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('不感兴趣'));
      await tester.pump(const Duration(milliseconds: 300));
      repository.writes.single.complete();
      await tester.pumpAndSettle();
      await tester.tap(_undo);
      await tester.pump();
      repository.writes.last.completeError(
        unknown
            ? const UnknownWriteOutcome()
            : const AppFailure(AppFailureKind.rateLimited, '撤销暂时失败'),
      );
      await tester.pump();
      expect(find.text('内容不感兴趣'), findsOneWidget);
      expect(tester.widget<TextButton>(_undo).onPressed, isNotNull);
      expect(
        find.text(unknown ? '撤销结果暂时无法确认，可手动重试' : '撤销暂时失败'),
        findsOneWidget,
      );
      expect(repository.writes, hasLength(2));
      await tester.tap(_undo);
      await tester.pump();
      expect(repository.writes, hasLength(3));
      repository.writes.last.complete();
      await tester.pumpAndSettle();
      expect(find.text('内容不感兴趣'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('retained recommendation actions use the latest login state', (
    tester,
  ) async {
    final repository = _Repository();
    await tester.pumpWidget(_feed(repository, signedIn: false));
    await tester.pumpAndSettle();
    final card = tester.widget<VideoCard>(find.byType(VideoCard).first);
    card.menu!.onSelected!(VideoCardMenuAction.notInterested);
    await tester.pumpAndSettle();
    expect(repository.writes, isEmpty);
    expect(find.text('请先登录后再反馈推荐'), findsOneWidget);
    await tester.pumpWidget(_feed(repository));
    await tester.pumpAndSettle();
    expect(tester.widget<VideoCard>(find.byType(VideoCard).first), same(card));
    card.menu!.onSelected!(VideoCardMenuAction.notInterested);
    await tester.pump();
    expect(repository.writes, hasLength(1));
    repository.writes.single.complete();
    await tester.pumpAndSettle();
    expect(find.text('内容不感兴趣'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('feedback finishing in a hidden channel is retained on return', (
    tester,
  ) async {
    final repository = _Repository();
    await tester.pumpWidget(_feed(repository, retainChannels: true));
    await tester.pumpAndSettle();
    tester.widget<VideoCard>(find.byType(VideoCard).first).menu!.onSelected!(
      VideoCardMenuAction.notInterested,
    );
    await tester.pump();
    await tester.pumpWidget(
      _feed(repository, channel: HomeChannel.popular, retainChannels: true),
    );
    await tester.pumpAndSettle();
    repository.writes.single.complete();
    await tester.pumpAndSettle();
    expect(find.text('内容不感兴趣'), findsNothing);
    expect(find.text(_contentNotice), findsNothing);
    await tester.pumpWidget(_feed(repository, retainChannels: true));
    await tester.pumpAndSettle();
    expect(find.text('内容不感兴趣'), findsOneWidget);
    expect(find.text('相邻视频'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('overlay consumes card taps and keyboard undo works', (
    tester,
  ) async {
    var opens = 0;
    var undos = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 324,
            child: VideoCard(
              video: _video,
              onTap: () => opens++,
              feedback: VideoCardFeedback(onUndo: () => undos++),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('内容不感兴趣'));
    expect(opens, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(undos, 1);
    expect(opens, 0);
  });

  testWidgets('feedback cancels pending hover preview', (tester) async {
    final operations = _Operations();
    Widget card(VideoCardFeedback? feedback) => MaterialApp(
      theme: ThemeData(platform: TargetPlatform.windows),
      home: Scaffold(
        body: SizedBox(
          width: 324,
          child: VideoCardInteractionScope(
            interactions: operations,
            onNotice: (_, _) {},
            child: VideoCard(video: _video, onTap: () {}, feedback: feedback),
          ),
        ),
      ),
    );
    await tester.pumpWidget(card(null));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(VideoCardCover)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(operations.token, isNotNull);
    await tester.pumpWidget(card(VideoCardFeedback(onUndo: () {})));
    expect(operations.token?.isCancelled, true);
    operations.previewResult.complete(null);
    await tester.pump();
    expect(find.byType(VideoCardCover), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (width, scale) in [
    (324.0, 1.0),
    (140.0, 1.0),
    (210.0, 2.0),
    (140.0, 2.0),
  ]) {
    testWidgets('feedback stays usable at width $width and scale $scale', (
      tester,
    ) async {
      final boundary = GlobalKey();
      var undos = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'HarmonyOS Sans'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RepaintBoundary(
                      key: boundary,
                      child: ColoredBox(
                        color: Colors.white,
                        child: VideoCard(
                          video: _video,
                          onTap: () {},
                          feedback: VideoCardFeedback(onUndo: () => undos++),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_undo.hitTestable(), findsOneWidget);
      await tester.tap(_undo);
      expect(undos, 1);
      expect(tester.takeException(), isNull);
      if (const bool.fromEnvironment('WRITE_UI_PREVIEW')) {
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          final render = boundary.currentContext?.findRenderObject();
          if (render is! RenderRepaintBoundary) {
            throw StateError('Missing preview');
          }
          final image = await render.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          if (bytes == null) throw StateError('Missing preview bytes');
          final dir = Directory('build/recommendation-feedback-preview');
          await dir.create(recursive: true);
          await File('${dir.path}/card-$width-$scale.png')
              .writeAsBytes(bytes.buffer.asUint8List());
        });
      }
    });
  }
}

Widget _feed(
  _Repository repository, {
  bool signedIn = true,
  HomeChannel channel = HomeChannel.recommended,
  bool retainChannels = false,
  TargetPlatform platform = TargetPlatform.android,
}) => ProviderScope(
  overrides: [
    feedRepositoryProvider.overrideWithValue(repository),
    recommendationSettingsProvider.overrideWithValue(
      RecommendationSettings.defaults(source: repository.source),
    ),
  ],
  child: MaterialApp(
    theme: ThemeData(platform: platform, fontFamily: 'HarmonyOS Sans'),
    home: Scaffold(
      body: AppNoticeHost(
        child: FeedScreen(
          isSignedIn: signedIn,
          channel: channel,
          onChannelChanged: retainChannels ? (_) {} : null,
        ),
      ),
    ),
  ),
);

final class _Repository extends Fake
    implements
        FeedRepository,
        RecommendationFeedbackRepository,
        DesktopRecommendationFeedRepository {
  _Repository({this.source = RecommendationSource.web});

  final RecommendationSource source;
  @override
  String get feedbackScope => 'session:fixture';
  final writes = <Completer<void>>[];
  final feedbacks = <RecommendationFeedback>[];
  int undoCalls = 0;
  @override
  Future<PageResult<VideoSummary>> loadFeed({
    required int page,
    required String? categoryId,
    required RequestCancellation cancellation,
  }) async => const PageResult(items: [_video, _neighbor], hasMore: false);
  @override
  Future<PageResult<VideoSummary>> loadDesktopRecommendations({
    required int page,
    required RequestCancellation cancellation,
  }) async => const PageResult(
    items: [
      VideoSummary(
        id: VideoId('BV1234567890'),
        title: '桌面推荐',
        coverUrl: '',
        author: '测试作者',
        duration: Duration(seconds: 60),
        recommendationFeedback: RecommendationFeedback(
          aid: '42',
          goto: 'av',
          trackId: 'desktop-track',
          ownerMid: '7',
          source: RecommendationSource.desktop,
        ),
      ),
      _neighbor,
    ],
    hasMore: false,
  );
  @override
  Future<PageResult<VideoSummary>> loadPopular({
    required int page,
    required RequestCancellation cancellation,
  }) async => const PageResult(items: [_neighbor], hasMore: false);
  @override
  Future<void> rejectRecommendation(
    RecommendationFeedback feedback, {
    required RequestCancellation cancellation,
  }) {
    final result = Completer<void>();
    feedbacks.add(feedback);
    writes.add(result);
    return result.future;
  }

  @override
  Future<void> undoRecommendationFeedback(
    RecommendationFeedback feedback, {
    required RequestCancellation cancellation,
  }) {
    undoCalls++;
    return rejectRecommendation(feedback, cancellation: cancellation);
  }
}

final class _Operations implements VideoCardOperations {
  RequestCancellation? token;
  final previewResult = Completer<VideoCardPreviewSession?>();
  @override
  Future<VideoCardPreviewSession?> preview(
    VideoId id,
    RequestCancellation cancellation, {
    String? cid,
  }) {
    token = cancellation;
    return previewResult.future;
  }

  @override
  bool isAdded(VideoId id) => false;
  @override
  Future<WatchLaterResult> addWatchLater(VideoId id) async =>
      WatchLaterResult.added;
}
