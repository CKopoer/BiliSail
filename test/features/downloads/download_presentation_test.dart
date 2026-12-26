import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilisail/app/theme.dart';
import 'package:bilisail/core/presentation/page_back_scope.dart';
import 'package:bilisail/core/presentation/television_playback_scope.dart';
import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/audio_quality.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/domain/video_codec.dart';
import 'package:bilisail/features/downloads/application/download_controller.dart';
import 'package:bilisail/features/downloads/domain/download_repository.dart';
import 'package:bilisail/features/downloads/presentation/download_dialog.dart';
import 'package:bilisail/features/downloads/presentation/downloads_screen.dart';
import 'package:bilisail/features/downloads/presentation/offline_screen.dart';
import 'package:bilisail/features/pgc/domain/pgc_repository.dart';
import 'package:bilisail/features/video/application/video_controller.dart';
import 'package:bilisail/features/video/domain/video_repository.dart';
import 'package:bilisail/shared/ui/page_toolbar.dart';
import 'package:bilisail/shared/ui/paging_tab_strip.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:bilisail/features/downloads/domain/public_download_storage.dart';
import 'package:bilisail/features/downloads/data/android_public_download_storage.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/playback_info_finder.dart';

final _video = VideoSummary(
  id: const VideoId('BV1234567890'),
  title: '测试视频',
  coverUrl: '',
  author: '作者',
  duration: const Duration(minutes: 8),
);

DownloadItem _item(int index) => DownloadItem(
  video: _video,
  part: VideoPart(
    cid: '$index',
    page: index,
    title: '第 $index 集',
    duration: const Duration(minutes: 4),
  ),
);

const _otherId = VideoId('BV1234567891');

DownloadDialog _collectionDialog(
  List<VideoCollectionEntry> entries, {
  int currentPage = 2,
}) {
  final detail = VideoDetail(
    summary: _video,
    description: '当前视频简介',
    parts: [for (var i = 1; i <= currentPage; i++) _item(i).part],
    collection: VideoCollection(
      id: '42',
      title: '测试合集',
      entries: [
        ...entries,
        VideoCollectionEntry(
          id: _video.id,
          title: '摘要',
          parts: [_item(1).part],
        ),
      ],
    ),
  );
  final items = DownloadItem.fromVideo(detail);
  return DownloadDialog(
    items: items,
    initialKey: items.last.key,
    collection: detail.collection,
  );
}

DownloadTask _task(
  int index,
  DownloadStatus status, {
  DownloadItem? item,
  int quality = 80,
  DownloadOutput output = DownloadOutput.separate,
  String scope = 'user:1',
}) => DownloadTask(
  id: '$index',
  scope: scope,
  item: item ?? _item(index),
  selection: DownloadSelection(quality: quality, output: output),
  status: status,
  directory: '/tmp/offline',
  createdAt: DateTime(2026, 10, 7),
  updatedAt: DateTime(2026, 10, 7),
  failure: status == DownloadStatus.failed
      ? const AppFailure(AppFailureKind.network, '连接中断')
      : null,
);

Future<void> _pump(
  WidgetTester tester,
  Widget child,
  _DownloadRepository repository,
  _SourceRepository source, {
  Size size = const Size(800, 700),
  double pixelRatio = 1,
  double textScale = 1,
  GlobalKey? captureKey,
  PublicDownloadStorage? storage,
  DownloadDirectoryPicker? pickDirectory,
  bool pickerOnly = false,
  Future<void> Function(String)? discardDirectory,
  bool autoImportToPhotos = false,
  VideoRepository? videos,
  bool television = false,
}) async {
  tester.view.physicalSize = size * pixelRatio;
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        downloadRepositoryProvider.overrideWithValue(repository),
        autoImportDownloadsToPhotosProvider.overrideWithValue(
          autoImportToPhotos,
        ),
        publicDownloadStorageProvider.overrideWithValue(storage),
        if (pickDirectory != null)
          downloadDirectoryPickerProvider.overrideWithValue(
            DownloadDirectoryChooser(
              pick: pickDirectory,
              pickerOnly: pickerOnly,
              discard: discardDirectory,
            ),
          ),
        downloadSourceRepositoryProvider.overrideWithValue(source),
        if (videos != null) videoRepositoryProvider.overrideWithValue(videos),
      ],
      child: MaterialApp(
        theme: BiliTheme.light(),
        builder: (context, child) => TelevisionScope(
          enabled: television,
          safeInsetPercent: 0,
          economy: false,
          chooseMode: null,
          offerMode: null,
          child: child!,
        ),
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            devicePixelRatio: pixelRatio,
            textScaler: TextScaler.linear(textScale),
          ),
          child: RepaintBoundary(
            key: captureKey,
            child: Scaffold(body: child),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets(
    'TV multi-select keeps the current part, summary and ordered submission',
    (tester) async {
      final repository = _DownloadRepository(canMerge: true);
      addTearDown(repository.close);
      final source = _SourceRepository();
      final items = [for (var i = 1; i <= 42; i++) _item(i)];
      await _pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            autofocus: true,
            onPressed: () => showDownloadDialog(
              context,
              items: items,
              initialKey: items.last.key,
            ),
            child: const Text('下载'),
          ),
        ),
        repository,
        source,
        television: true,
        size: const Size(960, 540),
      );
      Future<void> key(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await key(LogicalKeyboardKey.enter);
      expect(find.text('第 42 集'), findsOneWidget);
      await key(LogicalKeyboardKey.arrowUp);
      await key(LogicalKeyboardKey.enter);
      expect(find.textContaining('已选 2 / 42'), findsOneWidget);
      await key(LogicalKeyboardKey.arrowRight);
      await key(LogicalKeyboardKey.enter);
      expect(find.text('画质'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.textContaining('已选 2 / 42'), findsOneWidget);
      await key(LogicalKeyboardKey.arrowRight);
      await key(LogicalKeyboardKey.enter);
      await key(LogicalKeyboardKey.arrowRight);
      await key(LogicalKeyboardKey.enter);
      expect(find.textContaining('共 2 项'), findsOneWidget);
      expect(find.text('保存到 应用离线目录'), findsOneWidget);
      expect(repository.enqueued, isEmpty);
      await key(LogicalKeyboardKey.arrowRight);
      await key(LogicalKeyboardKey.enter);
      expect(repository.enqueued.single.map((item) => item.part.cid), [
        '41',
        '42',
      ]);
      expect(repository.selection?.output, DownloadOutput.mp4);
      expect(repository.optionsItemKey, items.last.key);
      expect(source.optionCids, ['42']);
    },
  );

  testWidgets(
    'TV queue keeps the paused task focused and cancellation is the safe delete default',
    (tester) async {
      final repository = _DownloadRepository(
        tasks: [_task(1, DownloadStatus.paused)],
      );
      addTearDown(repository.close);
      final source = _SourceRepository();
      await _pump(
        tester,
        const DownloadsScreen(),
        repository,
        source,
        television: true,
        size: const Size(960, 540),
      );
      Future<void> key(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      final search = find.text('搜索');
      expect(
        tester.getCenter(search).dy,
        closeTo(tester.getCenter(find.text('队列')).dy, 5),
      );
      expect(
        tester.getCenter(search).dx,
        lessThan(tester.getCenter(find.byTooltip('刷新下载')).dx),
      );
      await key(LogicalKeyboardKey.arrowDown);
      expect(Focus.of(tester.element(find.text('继续'))).hasFocus, isTrue);
      await key(LogicalKeyboardKey.enter);
      expect(repository.resumed, ['1']);
      repository.setTasks([_task(1, DownloadStatus.downloading)]);
      await tester.pump();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(repository.paused, ['1']);
      repository.setTasks([_task(1, DownloadStatus.paused)]);
      await tester.pumpAndSettle();
      await key(LogicalKeyboardKey.arrowRight);
      await key(LogicalKeyboardKey.enter);
      expect(find.text('删除下载任务'), findsOneWidget);
      await key(LogicalKeyboardKey.enter);
      expect(find.text('删除下载任务'), findsNothing);
      expect(repository.removed, isEmpty);
      await key(LogicalKeyboardKey.enter);
      source.epoch++;
      await key(LogicalKeyboardKey.arrowRight);
      await key(LogicalKeyboardKey.enter);
      expect(repository.removed, isEmpty);
      await key(LogicalKeyboardKey.enter);
      await key(LogicalKeyboardKey.arrowRight);
      await key(LogicalKeyboardKey.enter);
      expect(repository.removed, [('1', false)]);
    },
  );
  testWidgets(
    'TV offline details return to the same local player without fetching tracks',
    (tester) async {
      final repository = _DownloadRepository(
        tasks: [_task(1, DownloadStatus.completed)],
      );
      addTearDown(repository.close);
      final source = _SourceRepository();
      var details = true;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, update) => TelevisionPlaybackScope(
            showingDetails: details,
            toggleDetails: () => update(() => details = !details),
            openPanel: () {},
            child: OfflineScreen(
              taskId: '1',
              playerBuilder: (_, task) => Text('本地播放器 ${task.id}'),
            ),
          ),
        ),
        repository,
        source,
        television: true,
        size: const Size(960, 540),
      );
      await tester.pumpAndSettle();
      final player = tester.element(find.text('本地播放器 1'));
      expect(find.text('返回画面'), findsOneWidget);
      expect(find.text('在线观看'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(details, isFalse);
      expect(tester.element(find.text('本地播放器 1')), same(player));
      expect(source.optionCids, isEmpty);
    },
  );
  final previewDirectory = Platform.environment['DOWNLOAD_PREVIEW_DIR'];
  if (previewDirectory != null && previewDirectory.isNotEmpty) {
    for (final width in [390.0, 1000.0]) {
      testWidgets('capture ${width.toInt()}px download preview', (
        tester,
      ) async {
        final repository = _DownloadRepository(
          tasks: [
            _task(1, DownloadStatus.downloading),
            _task(2, DownloadStatus.paused),
            _task(3, DownloadStatus.failed),
          ],
        );
        final key = GlobalKey();
        await _pump(
          tester,
          const DownloadsScreen(),
          repository,
          _SourceRepository(),
          size: Size(width, 800),
          captureKey: key,
        );
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final target = File(
            '$previewDirectory/download-${width.toInt()}.png',
          );
          target.writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
        await tester.pumpWidget(const SizedBox());
        await repository.close();
      });
    }
  }
  testWidgets(
    'cancelling public destination does not enqueue or close dialog',
    (tester) async {
      const channel = MethodChannel('dev.bilisail/download_storage');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => false);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final repository = _DownloadRepository();
      await _pump(
        tester,
        DownloadDialog(items: [_item(1)]),
        repository,
        _SourceRepository(),
        storage: const AndroidPublicDownloadStorage(),
      );
      await tester.tap(find.text('开始下载'));
      await tester.pumpAndSettle();
      expect(find.text('选择下载文件夹'), findsOneWidget);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(repository.enqueued, isEmpty);
      expect(find.byType(DownloadDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await repository.close();
    },
  );

  testWidgets('selection remains explicit and includes chosen episodes only', (
    tester,
  ) async {
    final repository = _DownloadRepository(canMerge: true);
    final source = _SourceRepository();
    await _pump(
      tester,
      DownloadDialog(items: [_item(1), _item(2)], initialKey: _item(1).key),
      repository,
      source,
    );
    expect(repository.enqueued, isEmpty);
    expect(find.textContaining('已选 1 / 2'), findsOneWidget);
    await tester.tap(find.text('全选'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('已选 2 / 2'), findsOneWidget);
    expect(repository.enqueued, isEmpty);
    await tester.tap(find.text('开始下载'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.enqueued.single.map((item) => item.part.cid), ['1', '2']);
    expect(repository.selection?.quality, 80);
    expect(repository.selection?.output, DownloadOutput.mp4);
    await repository.close();
  });

  testWidgets(
    'collection selects whole videos and individual parts across BVs',
    (tester) async {
      final repository = _DownloadRepository();
      addTearDown(repository.close);
      final source = _SourceRepository();
      await _pump(
        tester,
        _collectionDialog([
          VideoCollectionEntry(
            id: _otherId,
            title: '其他多 P',
            parts: [_item(1).part, _item(2).part],
          ),
          VideoCollectionEntry(
            id: const VideoId('BV1234567892'),
            title: '其他单 P',
            parts: [_item(1).part],
          ),
        ]),
        repository,
        source,
      );
      CheckboxListTile tile(String text) =>
          tester.widget(find.widgetWithText(CheckboxListTile, text));
      expect(find.text('测试合集'), findsOneWidget);
      expect(find.textContaining('已选 1 / 5'), findsOneWidget);
      expect(tile('测试视频').value, isNull);
      expect(tile('P2 · 第 2 集').value, isTrue);
      expect(tile('其他多 P').value, isFalse);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.textContaining('已选 5 / 5'), findsOneWidget);
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(find.textContaining('已选 0 / 5'), findsOneWidget);
      await tester.tap(find.text('测试视频'));
      await tester.pumpAndSettle();
      expect(tile('测试视频').value, isTrue);
      await tester.tap(find.text('P1 · 第 1 集'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('收起分 P'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('其他单 P'));
      await tester.tap(find.byTooltip('展开分 P').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('P1 · 第 1 集'));
      await tester.pumpAndSettle();
      expect(tile('其他多 P').value, isNull);
      expect(find.textContaining('已选 3 / 5'), findsOneWidget);
      expect(repository.enqueued, isEmpty);
      await tester.tap(find.text('开始下载'));
      await tester.pumpAndSettle();
      expect(source.optionKeys, [_item(2).key]);
      expect(repository.enqueued.single.map((item) => item.key), [
        'video:BV1234567891:1',
        'video:BV1234567892:1',
        _item(2).key,
      ]);
    },
  );

  testWidgets(
    'omitted collection parts load on demand and retry without changing selection',
    (tester) async {
      final repository = _DownloadRepository();
      addTearDown(repository.close);
      final videos = _Videos();
      final source = _SourceRepository();
      await _pump(
        tester,
        _collectionDialog(const [
          VideoCollectionEntry(id: _otherId, title: '待加载', parts: []),
        ]),
        repository,
        source,
        videos: videos,
      );
      expect(videos.requests, isEmpty);
      expect(find.text('全选已加载'), findsOneWidget);
      await tester.tap(find.text('加载分 P'));
      await tester.pump();
      videos.requests.single.completeError(
        const AppFailure(AppFailureKind.network, '网络中断'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('点击重试'));
      await tester.pump();
      expect(videos.requests, hasLength(2));
      videos.requests.last.complete(_otherDetail);
      await tester.pumpAndSettle();
      expect(find.textContaining('已选 1 / 4'), findsOneWidget);
      expect(find.text('全选'), findsOneWidget);
      await tester.tap(find.text('P2 · 花絮'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始下载'));
      await tester.pumpAndSettle();
      final batch = repository.enqueued.single;
      expect(batch.map((item) => item.key), [
        'video:BV1234567891:44',
        _item(2).key,
      ]);
      expect(batch.first.work?.collectionPosition, 0);
      expect(batch.first.aid, '55');
      expect(source.optionKeys, [_item(2).key]);
    },
  );

  testWidgets(
    'a single-part video can be replaced by another collection selection',
    (tester) async {
      final repository = _DownloadRepository();
      addTearDown(repository.close);
      final source = _SourceRepository();
      await _pump(
        tester,
        _collectionDialog([
          VideoCollectionEntry(
            id: _otherId,
            title: '其他多 P',
            parts: [_item(1).part, _item(2).part],
          ),
        ], currentPage: 1),
        repository,
        source,
        size: const Size(320, 680),
        textScale: 1.5,
      );
      expect(find.textContaining('已选 1 / 3'), findsOneWidget);
      await tester.tap(find.text('测试视频'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('其他多 P'));
      await tester.pumpAndSettle();
      expect(find.text('2/2 P'), findsOneWidget);
      await tester.tap(find.text('开始下载'));
      await tester.pumpAndSettle();
      expect(source.optionKeys, [_item(1).key]);
      expect(repository.enqueued.single.map((item) => item.key), [
        'video:BV1234567891:1',
        'video:BV1234567891:2',
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('closing collection cancels a pending part list', (tester) async {
    final repository = _DownloadRepository();
    addTearDown(repository.close);
    final videos = _Videos();
    await _pump(
      tester,
      _collectionDialog(const [
        VideoCollectionEntry(id: _otherId, title: '待加载', parts: []),
      ]),
      repository,
      _SourceRepository(),
      videos: videos,
    );
    await tester.tap(find.text('加载分 P'));
    await tester.pumpWidget(const SizedBox());
    expect(videos.cancellation.isCancelled, isTrue);
    videos.requests.single.complete(_otherDetail);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(repository.enqueued, isEmpty);
  });

  testWidgets(
    'narrow collection opens at a late current part with large text',
    (tester) async {
      final repository = _DownloadRepository();
      addTearDown(repository.close);
      await _pump(
        tester,
        _collectionDialog([
          for (var i = 0; i < 605; i++)
            VideoCollectionEntry(
              id: VideoId('BV${i.toString().padLeft(10, '0')}'),
              title: '第 $i 个视频',
              parts: [_item(1).part],
            ),
        ], currentPage: 110),
        repository,
        _SourceRepository(),
        size: const Size(320, 680),
        textScale: 1.5,
      );
      await tester.pumpAndSettle();
      expect(find.text('P110 · 第 110 集').hitTestable(), findsOneWidget);
      expect(find.textContaining('已选 1 / 715'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('download confirmation stays visible for 1.5 seconds', (
    tester,
  ) async {
    final repository = _DownloadRepository();
    addTearDown(repository.close);
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showDownloadDialog(context, items: [_item(1)]),
          child: const Text('下载'),
        ),
      ),
      repository,
      _SourceRepository(),
    );
    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始下载'));
    await tester.pumpAndSettle();
    final notice = find.widgetWithText(SnackBar, '已添加 1 项下载任务');
    expect(
      tester.widget<SnackBar>(notice).duration,
      const Duration(milliseconds: 1500),
    );
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });

  testWidgets(
    'codec choices follow the quality and enqueue the displayed track',
    (tester) async {
      final repository = _DownloadRepository();
      addTearDown(repository.close);
      final source = _SourceRepository()
        ..optionsByCid = {
          '1': {
            (quality: 126, codec: VideoCodecPreference.dolbyVision),
            (quality: 80, codec: VideoCodecPreference.hevc),
            (quality: 80, codec: VideoCodecPreference.av1),
          },
        };
      await _pump(
        tester,
        DownloadDialog(
          items: [_item(1)],
          initialSelection: const DownloadSelection(quality: 80),
        ),
        repository,
        source,
      );
      final codecField = find.byType(DropdownButton<VideoCodecPreference>);
      DropdownButton<VideoCodecPreference> codecs() =>
          tester.widget(codecField);
      expect(codecs().items!.map((item) => item.value), [
        VideoCodecPreference.hevc,
        VideoCodecPreference.av1,
      ]);
      expect(codecs().value, VideoCodecPreference.hevc);
      await tester.tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('杜比视界').last);
      await tester.pumpAndSettle();
      expect(codecs().items!.map((item) => item.value), [
        VideoCodecPreference.dolbyVision,
      ]);
      expect(codecs().value, VideoCodecPreference.dolbyVision);
      expect(source.qualityCalls, 1);
      await tester.tap(find.text('开始下载'));
      await tester.pumpAndSettle();
      expect(repository.selection?.quality, 126);
      expect(repository.selection?.codec, VideoCodecPreference.dolbyVision);
    },
  );

  testWidgets('selecting all episodes queries only the current episode', (
    tester,
  ) async {
    final repository = _DownloadRepository(canMerge: true);
    addTearDown(repository.close);
    final source = _SourceRepository()
      ..optionsByCid = {
        '2': {
          (quality: 126, codec: VideoCodecPreference.dolbyVision),
          (quality: 80, codec: VideoCodecPreference.av1),
          (quality: 80, codec: VideoCodecPreference.h264),
        },
      }
      ..audioByCid = {
        '2': {AudioQualityPreference.lossless},
      };
    await _pump(
      tester,
      DownloadDialog(
        items: List.generate(100, (index) => _item(index + 1)),
        initialKey: _item(2).key,
        initialSelection: const DownloadSelection(
          quality: 80,
          codec: VideoCodecPreference.av1,
          output: DownloadOutput.mp4,
        ),
      ),
      repository,
      source,
    );
    final codecField = find.byType(DropdownButton<VideoCodecPreference>);
    expect(find.textContaining('优先使用所选编码'), findsNothing);
    expect(
      tester.widget<DropdownButton<VideoCodecPreference>>(codecField).value,
      VideoCodecPreference.av1,
    );
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    final qualities = tester.widget<DropdownButton<int>>(
      find.byType(DropdownButton<int>),
    );
    final codecs = tester.widget<DropdownButton<VideoCodecPreference>>(
      codecField,
    );
    expect(qualities.items!.map((item) => item.value), [126, 80]);
    expect(codecs.items!.map((item) => item.value), [
      VideoCodecPreference.h264,
      VideoCodecPreference.av1,
    ]);
    expect(codecs.value, VideoCodecPreference.av1);
    final audio = tester.widget<DropdownButton<AudioQualityPreference>>(
      find.byType(DropdownButton<AudioQualityPreference>),
    );
    expect(audio.items!.map((option) => option.value), [
      AudioQualityPreference.lossless,
    ]);
    expect(audio.value, AudioQualityPreference.lossless);
    expect(find.textContaining('优先使用所选编码'), findsOneWidget);
    expect(source.optionCids, ['2']);
    await tester.tap(find.text('开始下载'));
    await tester.pumpAndSettle();
    expect(repository.enqueued.single, hasLength(100));
    expect(repository.optionsItemKey, _item(2).key);
    expect(repository.selection?.codec, VideoCodecPreference.av1);
    expect(repository.selection?.audioQuality, AudioQualityPreference.lossless);
    expect(repository.selection?.output, DownloadOutput.mp4);
  });

  testWidgets('selecting FLAC keeps both merged output options available', (
    tester,
  ) async {
    final repository = _DownloadRepository(canMerge: true);
    addTearDown(repository.close);
    await _pump(
      tester,
      DownloadDialog(items: [_item(1)]),
      repository,
      _SourceRepository()
        ..audioByCid = {
          '1': {AudioQualityPreference.aac192, AudioQualityPreference.lossless},
        },
      size: const Size(320, 680),
      textScale: 1.5,
    );
    final audio = find.byType(DropdownButton<AudioQualityPreference>);
    final output = find.byType(DropdownButton<DownloadOutput>);
    expect(
      tester.widget<DropdownButton<DownloadOutput>>(output).value,
      DownloadOutput.mp4,
    );
    await tester.ensureVisible(audio);
    await tester.tap(audio);
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(AudioQualityPreference.lossless.displayLabel).last,
    );
    await tester.pumpAndSettle();
    final formats = tester.widget<DropdownButton<DownloadOutput>>(output);
    expect(formats.value, DownloadOutput.mp4);
    expect(
      formats.items!.where((item) => item.enabled).map((item) => item.value),
      DownloadOutput.values,
    );
    await tester.tap(find.text('开始下载'));
    await tester.pumpAndSettle();
    expect(repository.selection?.audioQuality, AudioQualityPreference.lossless);
    expect(repository.selection?.output, DownloadOutput.mp4);
    expect(tester.takeException(), isNull);
  });

  for (final output in [DownloadOutput.separate, DownloadOutput.mkv]) {
    testWidgets('${output.name} format is explicit and passed to the queue', (
      tester,
    ) async {
      final repository = _DownloadRepository(canMerge: true);
      await _pump(
        tester,
        DownloadDialog(items: [_item(1)]),
        repository,
        _SourceRepository(),
      );
      expect(repository.enqueued, isEmpty);
      await tester.ensureVisible(find.text('合并 MP4').last);
      await tester.tap(find.text('合并 MP4').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(output.label).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始下载'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.selection?.output, output);
      await repository.close();
    });
  }

  testWidgets('unavailable native capability disables MP4 and MKV entries', (
    tester,
  ) async {
    final repository = _DownloadRepository();
    await _pump(
      tester,
      DownloadDialog(
        items: [_item(1)],
        initialSelection: const DownloadSelection(output: DownloadOutput.mp4),
      ),
      repository,
      _SourceRepository(),
    );
    await tester.ensureVisible(find.text('音视频分轨').last);
    await tester.tap(find.text('音视频分轨').last);
    await tester.pumpAndSettle();
    final mp4 = tester.widget<DropdownMenuItem<DownloadOutput>>(
      find.widgetWithText(DropdownMenuItem<DownloadOutput>, '合并 MP4').last,
    );
    final mkv = tester.widget<DropdownMenuItem<DownloadOutput>>(
      find.widgetWithText(DropdownMenuItem<DownloadOutput>, '合并 MKV').last,
    );
    expect(mp4.enabled, isFalse);
    expect(mkv.enabled, isFalse);
    await tester.tap(find.text('音视频分轨').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始下载'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.selection?.output, DownloadOutput.separate);
    await repository.close();
  });

  testWidgets('account change disables an already opened download dialog', (
    tester,
  ) async {
    final repository = _DownloadRepository();
    final source = _SourceRepository();
    await _pump(tester, DownloadDialog(items: [_item(1)]), repository, source);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '开始下载'))
          .onPressed,
      isNotNull,
    );
    source.scope = 'user:2';
    source.epoch = 2;
    repository.setTasks([]);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('账号已变化，请重新打开下载窗口'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '开始下载'))
          .onPressed,
      isNull,
    );
    expect(repository.enqueued, isEmpty);
    await repository.close();
  });

  testWidgets('clearing and reselecting episodes keeps the current options', (
    tester,
  ) async {
    final repository = _DownloadRepository();
    final source = _SourceRepository();
    await _pump(
      tester,
      DownloadDialog(items: [_item(1), _item(2)]),
      repository,
      source,
    );
    expect(source.optionCids, ['1']);
    await tester.tap(find.text('清空'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('全选'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(source.optionCids, ['1']);
    await repository.close();
  });

  testWidgets('a refreshed download card shows the actual video format', (
    tester,
  ) async {
    final task = _task(1, DownloadStatus.downloading, quality: 120);
    final repository = _DownloadRepository(tasks: [task]);
    addTearDown(repository.close);
    await _pump(
      tester,
      const DownloadsScreen(),
      repository,
      _SourceRepository(),
    );
    expect(find.textContaining('4K · H.264'), findsOneWidget);
    repository.setTasks([
      task.copyWith(video: (quality: 80, codec: VideoCodecPreference.hevc)),
    ]);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('1080P · HEVC'), findsOneWidget);
    expect(find.textContaining('4K · H.264'), findsNothing);
  });

  testWidgets('queue actions and delete cancellation preserve files choice', (
    tester,
  ) async {
    final repository = _DownloadRepository(
      tasks: [
        _task(1, DownloadStatus.downloading),
        _task(2, DownloadStatus.failed),
      ],
    );
    final source = _SourceRepository();
    await _pump(tester, const DownloadsScreen(), repository, source);
    await tester.tap(find.text('暂停'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.paused, ['1']);
    await tester.tap(find.text('重试'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.resumed, ['2']);
    await tester.tap(find.text('删除任务').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('测试视频 · 第 1 集'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.removed, isEmpty);
    await tester.tap(find.text('删除任务').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('同时删除已下载文件'));
    await tester.tap(find.widgetWithText(FilledButton, '删除任务'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.removed, [('1', true)]);
    await repository.close();
  });

  testWidgets('unknown progress animates only during active transfer stages', (
    tester,
  ) async {
    final statuses = [
      DownloadStatus.queued,
      DownloadStatus.resolving,
      DownloadStatus.downloading,
      DownloadStatus.verifying,
      DownloadStatus.paused,
      DownloadStatus.failed,
    ];
    final repository = _DownloadRepository(
      tasks: [
        for (var index = 0; index < statuses.length; index++)
          _task(index + 1, statuses[index]),
      ],
    );
    await _pump(
      tester,
      const DownloadsScreen(),
      repository,
      _SourceRepository(),
      size: const Size(1000, 1800),
    );
    final bars = tester
        .widgetList<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        )
        .toList();
    expect(bars.map((bar) => bar.value), [0, null, null, null, 0, 0]);
    await tester.pumpWidget(const SizedBox());
    await repository.close();
  });

  testWidgets('320px with large text has no overflow', (tester) async {
    final repository = _DownloadRepository(
      tasks: [_task(1, DownloadStatus.downloading)],
    );
    final source = _SourceRepository();
    await _pump(
      tester,
      const DownloadsScreen(),
      repository,
      source,
      size: const Size(320, 680),
      textScale: 1.5,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await repository.close();
  });

  testWidgets('download directory picker edits the pending path until saved', (
    tester,
  ) async {
    final repository = _DownloadRepository();
    addTearDown(repository.close);
    final selected = Directory.systemTemp.absolute.path;
    final calls = <String?>[];
    final result = Completer<String?>();
    await _pump(
      tester,
      const DownloadsScreen(allowCustomDirectory: true),
      repository,
      _SourceRepository(),
      size: const Size(390, 700),
      pickDirectory: (viewId, current) async {
        expect(viewId, tester.view.viewId);
        calls.add(current);
        if (calls.length == 1) return result.future;
        return null;
      },
    );
    await tester.tap(find.byTooltip('下载设置'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, '自定义下载目录');
    final pick = find.byTooltip('选择下载目录');
    await tester.enterText(field, 'relative');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请输入绝对路径'), findsOneWidget);
    await tester.tap(pick);
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.folder_open),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
          .onPressed,
      isNull,
    );
    result.complete(selected);
    await tester.pumpAndSettle();
    expect(find.text('请输入绝对路径'), findsNothing);
    expect(tester.widget<TextField>(field).controller?.text, selected);
    await tester.tap(pick);
    await tester.pumpAndSettle();
    expect(calls, [null, selected]);
    expect(tester.widget<TextField>(field).controller?.text, selected);
    expect(repository.current.preferences.directory, isNull);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repository.current.preferences.directory, selected);

    await tester.tap(find.byTooltip('下载设置'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller?.text, selected);
    await tester.enterText(field, '');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repository.current.preferences.directory, isNull);
  });

  testWidgets(
    'cancelling settings releases a provisional directory selection',
    (tester) async {
      final repository = _DownloadRepository();
      addTearDown(repository.close);
      final discarded = <String>[];
      final folder = Directory.systemTemp.absolute.path;
      await _pump(
        tester,
        const DownloadsScreen(allowCustomDirectory: true),
        repository,
        _SourceRepository(),
        pickDirectory: (_, _) async => folder,
        discardDirectory: (path) async => discarded.add(path),
      );
      await tester.tap(find.byTooltip('下载设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选择下载目录'));
      await tester.pumpAndSettle();
      expect(discarded, isEmpty);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(discarded, [folder]);
      expect(repository.current.preferences.directory, isNull);
    },
  );

  testWidgets('sandbox requires a picker grant and can restore the default', (
    tester,
  ) async {
    final repository = _DownloadRepository();
    addTearDown(repository.close);
    final selected = '${Directory.systemTemp.absolute.path}/Videos ';
    var attempts = 0;
    await _pump(
      tester,
      const DownloadsScreen(allowCustomDirectory: true),
      repository,
      _SourceRepository(),
      pickerOnly: true,
      pickDirectory: (_, _) async {
        if (++attempts == 1) {
          throw const AppFailure(AppFailureKind.storage, '无法访问所选目录');
        }
        return selected;
      },
    );
    await tester.tap(find.byTooltip('下载设置'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '自定义下载目录'), findsNothing);
    final field = find.text('自定义下载目录');
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.text('无法访问所选目录'), findsOneWidget);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.text('无法访问所选目录'), findsNothing);
    expect(find.text('Videos '), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repository.current.preferences.directory, selected);
    await tester.tap(find.byTooltip('下载设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('恢复默认目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repository.current.preferences.directory, isNull);
    expect(attempts, 2);
  });

  testWidgets(
    'iOS keeps the Files picker and Photos warning without a manual export action',
    (tester) async {
      final merged =
          _task(
            1,
            DownloadStatus.completed,
            output: DownloadOutput.mp4,
          ).copyWith(
            mergedMedia: const DownloadMergedMedia(bytes: 42),
            photosWarning: '相册未授权',
          );
      final repository = _DownloadRepository(tasks: [merged]);
      addTearDown(repository.close);
      final released = <String>[];
      final folder = Directory.systemTemp.absolute.path;
      await _pump(
        tester,
        const DownloadsScreen(allowCustomDirectory: true),
        repository,
        _SourceRepository(),
        size: const Size(390, 760),
        pickerOnly: true,
        pickDirectory: (_, _) async => folder,
        discardDirectory: (selected) async => released.add(selected),
        autoImportToPhotos: true,
      );
      await tester.tap(find.byTooltip('下载设置'));
      await tester.pumpAndSettle();
      expect(find.textContaining('「文件」'), findsOneWidget);
      expect(find.byType(TextField).hitTestable(), findsNothing);
      await tester.tap(find.text('自定义下载目录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(released, [folder]);
      expect(repository.current.preferences.directory, isNull);
      await tester.tap(find.text('已完成'));
      await tester.pumpAndSettle();
      expect(find.textContaining('相册未授权'), findsOneWidget);
      expect(find.text('保存到相册'), findsNothing);
      expect(find.byTooltip('保存到相册'), findsNothing);
      expect(find.byIcon(Icons.add_photo_alternate_outlined), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('integrated downloads keep tabs and actions on one row', (
    tester,
  ) async {
    final repository = _DownloadRepository();
    addTearDown(repository.close);
    final integrated = ValueNotifier(true);
    addTearDown(integrated.dispose);
    await _pump(
      tester,
      ValueListenableBuilder(
        valueListenable: integrated,
        builder: (_, enabled, _) => PageToolbarLeading(
          leading: null,
          integrated: enabled,
          centerTabs: true,
          child: const DownloadsScreen(),
        ),
      ),
      repository,
      _SourceRepository(),
      size: const Size(1100, 800),
    );
    final title = find.text('下载');
    final tabs = find.byType(PagingTabStrip<bool>);
    final refresh = find.byTooltip('刷新下载');
    final settings = find.byTooltip('下载设置');
    expect(title, findsNothing);
    expect(tester.widget<PagingTabStrip<bool>>(tabs).filledSelection, isTrue);
    expect(tester.getCenter(tabs).dx, 550);
    for (final action in [refresh, settings]) {
      expect(action.hitTestable(), findsOneWidget);
      expect(tester.getCenter(action).dy, tester.getCenter(tabs).dy);
    }
    expect(
      tester.getRect(tabs).right,
      lessThanOrEqualTo(tester.getRect(refresh).left),
    );
    await tester.tap(find.text('已完成'));
    await tester.pumpAndSettle();
    for (final enabled in [false, true]) {
      integrated.value = enabled;
      await tester.pumpAndSettle();
      expect(title, enabled ? findsNothing : findsOneWidget);
      expect(tester.widget<PagingTabStrip<bool>>(tabs).value, isTrue);
      expect(find.text('还没有已完成的下载'), findsOneWidget);
    }
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('自定义下载目录'), findsNothing);
    expect(find.byTooltip('选择下载目录'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final width in [390.0, 1000.0]) {
    testWidgets('${width.toInt()}px download center has no overflow', (
      tester,
    ) async {
      final repository = _DownloadRepository(
        tasks: [
          _task(1, DownloadStatus.downloading),
          _task(2, DownloadStatus.completed),
        ],
      );
      final source = _SourceRepository();
      await _pump(
        tester,
        const DownloadsScreen(),
        repository,
        source,
        size: Size(width, 800),
        textScale: 1.35,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('已完成'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('播放'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await repository.close();
    });
  }

  testWidgets(
    'completed collections keep source order, versions and task actions',
    (tester) async {
      const collection = VideoCollection(
        id: '42',
        title: '旅行合集',
        entries: [
          VideoCollectionEntry(id: _otherId, title: '开篇', parts: []),
          VideoCollectionEntry(
            id: VideoId('BV1234567890'),
            title: '测试视频',
            parts: [],
          ),
        ],
      );
      final items = DownloadItem.fromVideo(
        VideoDetail(
          summary: _video,
          description: '',
          parts: [_item(2).part, _item(5).part],
          collection: collection,
        ),
      );
      final first = DownloadItem.fromVideo(
        VideoDetail(
          summary: _otherDetail.summary,
          description: '',
          parts: [_item(1).part],
          collection: collection,
        ),
      ).single;
      final tasks = [
        _task(5, DownloadStatus.completed, item: items.last),
        _task(2, DownloadStatus.completed, item: items.first),
        _task(3, DownloadStatus.completed, item: items.first, quality: 32),
        _task(1, DownloadStatus.completed, item: first),
      ];
      final repository = _DownloadRepository(tasks: tasks);
      addTearDown(repository.close);
      final back = PageBackController();
      addTearDown(back.dispose);
      DownloadTask? played;
      await _pump(
        tester,
        PageBackScope(
          controller: back,
          child: DownloadsScreen(
            onPlay: (task) => played = task,
            onOpenDirectory: (_) async {},
          ),
        ),
        repository,
        _SourceRepository(),
        size: const Size(1200, 900),
      );
      await tester.tap(find.text('已完成'));
      await tester.pumpAndSettle();
      expect(find.text('旅行合集'), findsOneWidget);
      expect(find.text('2 个投稿 · 3 P'), findsOneWidget);
      expect(find.text('播放'), findsNothing);
      for (final query in ['旅行', '其他视频', 'P5', '第 5 集']) {
        await tester.enterText(find.byType(TextField), query);
        await tester.pump();
        expect(find.text('旅行合集'), findsOneWidget);
      }
      await tester.tap(find.text('旅行合集'));
      await tester.pumpAndSettle();
      expect(back.canGoBack, isTrue);
      expect(find.text('测试视频'), findsOneWidget);
      expect(find.text('P2 · 第 2 集'), findsNWidgets(2));
      expect(find.text('P5 · 第 5 集'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('其他视频')).dy,
        lessThan(tester.getTopLeft(find.text('测试视频')).dy),
      );
      expect(
        tester.getTopLeft(find.text('P2 · 第 2 集').last).dy,
        lessThan(tester.getTopLeft(find.text('P5 · 第 5 集')).dy),
      );
      expect(find.text('在线观看'), findsNWidgets(4));
      final low = find.byKey(const ValueKey('3'));
      expect(
        find.descendant(of: low, matching: find.textContaining('480P')),
        findsOneWidget,
      );
      await tester.tap(find.descendant(of: low, matching: find.text('播放')));
      expect(played?.id, '3');
      await tester.tap(find.descendant(of: low, matching: find.text('删除任务')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除任务'));
      await tester.pumpAndSettle();
      expect(repository.removed, [('3', false)]);
      expect(back.goBack(), isTrue);
      await tester.pumpAndSettle();
      expect(back.canGoBack, isFalse);
      expect(find.text('第 5 集'), findsOneWidget);
      expect(find.text('旅行合集'), findsOneWidget);
      await tester.tap(find.text('旅行合集'));
      await tester.pumpAndSettle();
      repository.setTasks([
        _task(1, DownloadStatus.completed, item: first, scope: 'user:2'),
      ]);
      await tester.pumpAndSettle();
      expect(back.canGoBack, isFalse);
      expect(find.text('没有匹配的下载任务'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a season shows downloaded episodes and extras at 320px with large text',
    (tester) async {
      final episodes = DownloadItem.fromSeason(
        PgcSeason(
          id: const PgcSeasonId('42'),
          title: '第一季',
          type: 1,
          episodes: const [
            PgcEpisode(
              id: PgcEpisodeId('12'),
              title: '2',
              longTitle: '出发',
              cid: '88',
            ),
            PgcEpisode(
              id: PgcEpisodeId('30'),
              title: '幕后',
              sectionTitle: '花絮',
              cid: '89',
            ),
          ],
        ),
      );
      final tasks = [
        _task(2, DownloadStatus.completed, item: episodes.last),
        _task(1, DownloadStatus.completed, item: episodes.first),
      ];
      final repository = _DownloadRepository(tasks: tasks);
      addTearDown(repository.close);
      await _pump(
        tester,
        Theme(
          data: BiliTheme.dark(),
          child: DownloadsScreen(
            showHeading: false,
            onPlay: (_) {},
            onOpenDirectory: (_) async {},
          ),
        ),
        repository,
        _SourceRepository(),
        size: const Size(320, 840),
        textScale: 2,
      );
      await tester.ensureVisible(find.text('已完成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('已完成'));
      await tester.pumpAndSettle();
      expect(find.text('2 集'), findsOneWidget);
      await tester.tap(find.text('第一季'));
      await tester.pumpAndSettle();
      expect(find.text('正片'), findsOneWidget);
      expect(find.text('第 2 集 · 出发'), findsOneWidget);
      expect(find.text('花絮'), findsOneWidget);
      expect(find.text('幕后'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      repository.setTasks([tasks.first]);
      await tester.pumpAndSettle();
      expect(find.text('1 集'), findsOneWidget);
      await tester.tap(find.text('第一季'));
      await tester.pumpAndSettle();
      expect(find.text('幕后'), findsOneWidget);
      repository.setTasks([]);
      await tester.pumpAndSettle();
      expect(find.text('还没有已完成的下载'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'standalone parts group by BV, then the remaining file is directly playable',
    (tester) async {
      final single = _task(5, DownloadStatus.completed);
      final repository = _DownloadRepository(
        tasks: [single, _task(2, DownloadStatus.completed)],
      );
      addTearDown(repository.close);
      String? played;
      await _pump(
        tester,
        DownloadsScreen(onPlay: (task) => played = task.id),
        repository,
        _SourceRepository(),
      );
      await tester.tap(find.text('已完成'));
      await tester.pumpAndSettle();
      expect(find.text('2 P'), findsOneWidget);
      await tester.tap(find.text('测试视频'));
      await tester.pumpAndSettle();
      expect(find.text('P2 · 第 2 集'), findsOneWidget);
      expect(find.text('P5 · 第 5 集'), findsOneWidget);
      repository.setTasks([single]);
      await tester.pumpAndSettle();
      expect(find.text('已完成'), findsOneWidget);
      expect(find.text('P5 · 第 5 集'), findsOneWidget);
      expect(find.text('在线观看'), findsOneWidget);
      await tester.tap(find.text('播放'));
      expect(played, '5');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('scrollbar drag admits only nearby local thumbnails', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('download_covers');
    addTearDown(() => directory.deleteSync(recursive: true));
    final cover = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
      final picture = recorder.endRecording();
      try {
        final image = await picture.toImage(1600, 2400);
        try {
          return (await image.toByteData(format: ui.ImageByteFormat.png))!
              .buffer
              .asUint8List();
        } finally {
          image.dispose();
        }
      } finally {
        picture.dispose();
      }
    });
    if (cover == null) fail('Could not create local cover fixture');
    final repository = _DownloadRepository(
      tasks: List.generate(467, (index) {
        File('${directory.path}/$index.img').writeAsBytesSync(cover);
        // Distinct uploads exercise the overview even after grouping by BV.
        return _task(
          index,
          DownloadStatus.completed,
          item: DownloadItem(
            video: VideoSummary(
              id: VideoId('BV${index.toString().padLeft(10, '0')}'),
              title: '投稿 $index',
              author: '作者',
              coverUrl: '',
              duration: Duration.zero,
            ),
            part: _item(1).part,
          ),
        );
      }),
    );
    addTearDown(repository.close);
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    var cardBuilds = 0;
    var fileLoads = 0;
    await _pump(
      tester,
      ValueListenableBuilder(
        valueListenable: visible,
        builder: (context, active, child) => Offstage(
          offstage: !active,
          child: WorkspaceActivity(active: active, child: child!),
        ),
        child: DownloadsScreen(
          coverProvider: (task) {
            cardBuilds++;
            return _CountingFileImage(
              File('${directory.path}/${task.id}.img'),
              () => fileLoads++,
            );
          },
        ),
      ),
      repository,
      _SourceRepository(),
      pixelRatio: 2,
    );
    await tester.tap(find.text('已完成'));
    await tester.pumpAndSettle();
    expect(fileLoads, 2);
    visible.value = false;
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(fileLoads, 2);
    visible.value = true;
    await tester.pump();

    Future<void> expectThumbnails() async {
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        final images = tester.widgetList<RawImage>(find.byType(RawImage));
        if (images.isNotEmpty && images.every((raw) => raw.image != null)) {
          for (final raw in images) {
            expect(raw.image!.width, 213);
            expect(raw.image!.height, 320);
          }
          return;
        }
      }
      fail('Local thumbnails did not load');
    }

    await expectThumbnails();
    final firstVisibleTask = find.byType(Card).first;
    final initialCard = tester.element(firstVisibleTask);
    final position = tester
        .widget<ListView>(find.bySubtype<ListView>())
        .controller!
        .position;
    final drag = position.drag(DragStartDetails(), () {});
    fileLoads = 0;
    cardBuilds = 0;
    drag.update(
      DragUpdateDetails(
        delta: const Offset(0, -12000),
        primaryDelta: -12000,
        globalPosition: Offset.zero,
      ),
    );
    await tester.pump();
    drag.cancel();
    final coldBuilds = cardBuilds;
    expect(tester.element(firstVisibleTask), isNot(same(initialCard)));
    final loadsOnDrag = fileLoads;
    expect(loadsOnDrag, lessThanOrEqualTo(2));
    await expectThumbnails();
    expect(fileLoads, inInclusiveRange(1, 10));

    position.jumpTo(0);
    await tester.pump();
    cardBuilds = 0;
    position.jumpTo(12000);
    await tester.pump();
    expect(position.pixels, 12000);
    expect(cardBuilds, lessThan(coldBuilds));
    debugPrint(
      'download scrollbar probe: dragLoads=$loadsOnDrag '
      'coldCards=$coldBuilds warmCards=$cardBuilds',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('320px large text download dialog scrolls without overflow', (
    tester,
  ) async {
    final repository = _DownloadRepository();
    final source = _SourceRepository();
    await _pump(
      tester,
      DownloadDialog(items: [_item(1), _item(2)]),
      repository,
      source,
      size: const Size(320, 680),
      textScale: 1.5,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await repository.close();
  });

  testWidgets('offline player waits for verification and unloads on deletion', (
    tester,
  ) async {
    final repository = _DownloadRepository(
      tasks: [_task(1, DownloadStatus.completed)],
    );
    final source = _SourceRepository();
    final gate = Completer<DownloadTask>();
    repository.offlineResult = gate.future;
    await _pump(
      tester,
      OfflineScreen(taskId: '1', playerBuilder: (_, _) => const Text('本地播放器')),
      repository,
      source,
    );
    expect(find.text('本地播放器'), findsNothing);
    gate.complete(repository.current.tasks.single);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('本地播放器'), findsOneWidget);
    repository.setTasks([]);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('本地播放器'), findsNothing);
    await repository.close();
  });

  for (final width in [390.0, 1000.0]) {
    testWidgets(
      'offline player shares the responsive layout at ${width.toInt()}px',
      (tester) async {
        final repository = _DownloadRepository(
          tasks: [_task(1, DownloadStatus.completed)],
        );
        BoxConstraints? playerConstraints;
        await _pump(
          tester,
          OfflineScreen(
            taskId: '1',
            autoCollapseSidebar: true,
            playerBuilder: (_, _) => LayoutBuilder(
              builder: (_, constraints) {
                playerConstraints = constraints;
                return const Stack(
                  fit: StackFit.expand,
                  children: [ColoredBox(color: Colors.black)],
                );
              },
            ),
          ),
          repository,
          _SourceRepository(),
          size: Size(width, 800),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(playerConstraints, isNotNull);
        expect(playerConstraints!.maxWidth, width);
        expect(playerConstraints!.maxHeight, 800);
        togglePlaybackInfo(tester, findPlaybackInfo('展开离线信息'));
        await tester.pump();
        expect(playerConstraints!.hasBoundedWidth, isTrue);
        expect(playerConstraints!.hasBoundedHeight, isTrue);
        if (width >= 1000) {
          expect(playerConstraints!.maxWidth, width - 380);
          expect(playerConstraints!.maxHeight, 800);
        } else {
          expect(playerConstraints!.maxHeight, closeTo(width * 9 / 16, 0.1));
        }
        togglePlaybackInfo(tester, findPlaybackInfo('收起离线信息'));
        await tester.pump();
        expect(findPlaybackInfo('展开离线信息'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(findPlaybackInfo('收起离线信息'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await repository.close();
      },
    );
  }
}

final _otherDetail = VideoDetail(
  summary: const VideoSummary(
    id: _otherId,
    title: '其他视频',
    coverUrl: '',
    author: '作者',
    duration: Duration.zero,
  ),
  description: '其他简介',
  aid: '55',
  parts: [
    _item(1).part,
    const VideoPart(cid: '44', page: 2, title: '花絮', duration: Duration.zero),
  ],
);

class _Videos implements VideoRepository {
  final requests = <Completer<VideoDetail>>[];
  late RequestCancellation cancellation;

  @override
  Future<VideoDetail> loadDetail(
    VideoId id, {
    required RequestCancellation cancellation,
  }) {
    expect(id, _otherId);
    this.cancellation = cancellation;
    final request = Completer<VideoDetail>();
    requests.add(request);
    return request.future;
  }
}

final class _SourceRepository implements DownloadSourceRepository {
  Map<String, Set<DownloadVideoOption>> optionsByCid = {};
  Map<String, Set<AudioQualityPreference>> audioByCid = {};
  String scope = 'user:1';
  int epoch = 1;
  final optionCids = <String>[];
  final optionKeys = <String>[];
  int get qualityCalls => optionCids.length;
  @override
  String get accountScope => scope;
  @override
  int get sessionEpoch => epoch;
  @override
  Future<DownloadOptions> options(
    DownloadItem item, {
    required RequestCancellation cancellation,
  }) async {
    optionCids.add(item.part.cid);
    optionKeys.add(item.key);
    return (
      video:
          optionsByCid[item.part.cid] ??
          {
            (quality: 80, codec: VideoCodecPreference.h264),
            (quality: 64, codec: VideoCodecPreference.h264),
          },
      audio: audioByCid[item.part.cid] ?? {AudioQualityPreference.aac192},
    );
  }

  @override
  Future<DownloadResolvedSource> resolve(
    DownloadItem item,
    DownloadSelection selection, {
    required RequestCancellation cancellation,
  }) => throw UnimplementedError();
  @override
  Future<DownloadExtras> extras(
    DownloadItem item,
    DownloadSelection selection, {
    required RequestCancellation cancellation,
  }) => throw UnimplementedError();
}

final class _CountingFileImage extends FileImage {
  const _CountingFileImage(super.file, this.onLoad);

  final VoidCallback onLoad;

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) {
    onLoad();
    return super.loadImage(key, decode);
  }
}

final class _DownloadRepository implements DownloadRepository {
  _DownloadRepository({
    List<DownloadTask> tasks = const [],
    bool canMerge = false,
  }) : _state = DownloadQueueState(
         tasks: tasks,
         initialized: true,
         canMerge: canMerge,
       );
  DownloadQueueState _state;
  final _stream = StreamController<DownloadQueueState>.broadcast();
  final List<List<DownloadItem>> enqueued = [];
  DownloadSelection? selection;
  String? optionsItemKey;
  final List<String> paused = [], resumed = [];
  final List<(String, bool)> removed = [];
  Future<DownloadTask>? offlineResult;
  void setTasks(List<DownloadTask> tasks) {
    _state = DownloadQueueState(
      tasks: tasks,
      initialized: true,
      canMerge: _state.canMerge,
    );
    _stream.add(_state);
  }

  @override
  DownloadQueueState get current => _state;
  @override
  Stream<DownloadQueueState> get changes => _stream.stream;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> enqueue(
    List<DownloadItem> items,
    DownloadSelection selection, {
    String? optionsItemKey,
  }) async {
    enqueued.add(items);
    this.selection = selection;
    this.optionsItemKey = optionsItemKey;
  }

  @override
  Future<void> pause(String id) async => paused.add(id);
  @override
  Future<void> resume(String id) async => resumed.add(id);
  @override
  Future<void> pauseAll() async {}
  @override
  Future<void> resumeAll() async {}
  @override
  Future<void> remove(String id, {required bool deleteFiles}) async =>
      removed.add((id, deleteFiles));
  @override
  Future<void> refresh() async {}
  @override
  Future<void> updatePreferences(DownloadPreferences preferences) async {
    _state = DownloadQueueState(
      tasks: _state.tasks,
      initialized: true,
      canMerge: _state.canMerge,
      preferences: preferences,
    );
    _stream.add(_state);
  }

  @override
  Future<void> sessionChanged() async {}
  @override
  Future<DownloadTask> offlineTask(String id) =>
      offlineResult ??
      Future.value(_state.tasks.firstWhere((task) => task.id == id));
  @override
  Future<void> close() => _stream.close();
}
