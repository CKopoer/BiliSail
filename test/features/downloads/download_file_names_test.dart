import 'dart:convert';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/downloads/data/android_public_download_storage.dart';
import 'package:bilisail/features/downloads/data/ios_download_photos_exporter.dart';
import 'package:bilisail/features/downloads/data/ios_download_storage.dart';
import 'package:bilisail/features/downloads/domain/download_models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  DownloadItem item(String title, {int parts = 1, String? episode}) =>
      DownloadItem(
        video: VideoSummary(
          id: const VideoId('BV1234567890'),
          title: title,
          coverUrl: '',
          author: '作者',
          duration: Duration.zero,
        ),
        part: const VideoPart(
          cid: '1',
          page: 1,
          title: '开场',
          duration: Duration.zero,
        ),
        work: DownloadWork(partCount: parts),
        episodeId: episode == null ? null : '10',
        episodeTitle: episode,
        episodeLongTitle: episode == null ? null : '开场',
      );

  test(
    'single videos use the title, multi-part videos and episodes keep context',
    () {
      final names = DownloadFileNames.forItem(item('视频标题 🎬'));
      expect(names.merged(DownloadOutput.mp4), '视频标题 🎬.mp4');
      expect(names.merged(DownloadOutput.mkv), '视频标题 🎬.mkv');
      expect(names.track(DownloadTrackKind.video), '视频标题 🎬.video.m4s');
      expect(names.track(DownloadTrackKind.audio), '视频标题 🎬.audio.m4s');
      expect(
        DownloadFileNames.forItem(item('视频', parts: 3)).stem,
        '视频 - P1 开场',
      );
      expect(
        DownloadFileNames.forItem(item('番剧', episode: '1')).stem,
        '番剧 - 第 1 集 · 开场',
      );
    },
  );

  test('unsafe titles are portable single components, unsafe stored paths are rejected', () {
    for (final entry in {
      '': 'BV1234567890',
      '...': '视频',
      '  .片名:片段/转场\\配乐?*  .': '片名_片段_转场_配乐_',
      'A\u0000\nB': 'A_B',
      'con': '_con',
      'LPT1.txt': '_LPT1.txt',
    }.entries) {
      expect(DownloadFileNames.forItem(item(entry.key)).stem, entry.value);
    }
    for (final stem in [
      '../outside',
      'C:\\file',
      'a/b',
      '.hidden',
      'nul',
      'a\u0000b',
    ]) {
      expect(() => DownloadFileNames.restore(stem), throwsFormatException);
    }
  });

  test(
    'long title truncation preserves UTF-8, part identity and stable storage',
    () {
      for (final title in ['a${'🎬' * 90}', 'CON.${'长' * 100}']) {
        final names = DownloadFileNames.forItem(item(title, parts: 2));
        final stem = names.stem!;
        expect(utf8.encode(stem).length, lessThanOrEqualTo(180));
        expect(stem, endsWith(' - P1 开场'));
        expect(stem, isNot(contains('\uFFFD')));
        expect(DownloadFileNames.restore(stem).stem, stem);
      }
    },
  );

  test('Android publication and iOS Photos receive the title with stable private keys', () async {
    const android = MethodChannel('dev.bilisail/download_storage');
    const ios = MethodChannel('dev.bilisail/download_photos');
    final messenger = binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    for (final channel in [android, ios]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'publish') {
          return {'media.mp4': 'file:///shared/title.mp4'};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    final video = item('标题/示例');
    DownloadTask task({String? destination}) => DownloadTask(
      id: 'a' * 32,
      scope: 'guest',
      directory: '/private/scope/标题_示例 (2)',
      item: video,
      fileNames: DownloadFileNames.forItem(video),
      selection: const DownloadSelection(output: DownloadOutput.mp4),
      status: DownloadStatus.completed,
      mergedMedia: const DownloadMergedMedia(bytes: 8),
      publicDestination: destination,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final shared = task(destination: 'file:///shared');
    expect(shared.mergedFileName, 'media.mp4');
    await const AndroidPublicDownloadStorage().publish(shared, {
      'media.mp4': '/private/scope/task/media.mp4',
    }, RequestCancellation());
    expect(calls.single.arguments, containsPair('fileStem', '标题_示例'));
    await IosDownloadPhotosExporter(null).save(task());
    expect(calls.last.arguments, containsPair('taskDirectory', '标题_示例 (2)'));
    expect(calls.last.arguments, containsPair('fileName', '标题_示例.mp4'));
  });

  test('iOS publishes by task identity and distinguishes folder, Photos and media failures', () async {
    const storage = IosDownloadStorage();
    const files = MethodChannel('dev.bilisail/download_storage');
    const photos = MethodChannel('dev.bilisail/download_photos');
    final messenger = binding.defaultBinaryMessenger;
    final exporter = IosDownloadPhotosExporter(null);
    final id = 'a' * 32;
    final scope = 'b' * 16;
    const destination = '/provider/Movies';
    final video = item('标题');
    final task = DownloadTask(
      id: id,
      scope: 'guest',
      item: video,
      directory: '/Documents/BiliSail/offline/$scope/$id',
      publicDestination: destination,
      fileNames: DownloadFileNames.forItem(video),
      selection: const DownloadSelection(output: DownloadOutput.mp4),
      status: DownloadStatus.completed,
      mergedMedia: const DownloadMergedMedia(bytes: 8),
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    var uri = 'file:///provider/Movies/title/title.mp4';
    var grants = 0;
    String? failure;
    for (final channel in [files, photos]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (failure != null) throw PlatformException(code: failure);
        if (call.method == 'requestAccess') {
          grants++;
          return null;
        }
        if (call.method.endsWith('DownloadDirectory')) {
          expect(call.arguments, destination);
          return null;
        }
        expect(call.arguments, {
          'taskId': id,
          'scopeDirectory': scope,
          'taskDirectory': id,
          'fileStem': '标题',
          'destination': destination,
          'output': 'mp4',
          if (call.method == 'saveVideo') 'fileName': 'media.mp4',
        });
        return {'media.mp4': uri};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    await storage.rememberDirectory(destination);
    await storage.checkDirectory(destination);
    final result = await storage.publish(task, const {}, RequestCancellation());
    expect(result, {'media.mp4': uri});
    final published = task.copyWith(publicFiles: result);
    await storage.verify(published);
    uri = 'file:///unrelated/file.mp4';
    await expectLater(storage.verify(published), throwsA(isA<AppFailure>()));
    await Future.wait([exporter.requestAccess(), exporter.requestAccess()]);
    expect(grants, 1);
    await exporter.save(published);
    failure = 'permission';
    await expectLater(
      storage.checkDirectory(destination),
      throwsA(
        isA<AppFailure>().having(
          (e) => e.kind,
          'kind',
          AppFailureKind.permission,
        ),
      ),
    );
    for (final entry in {
      'permission': '下载目录',
      'photosDenied': '系统设置',
      'unsupported': 'H.264',
    }.entries) {
      failure = entry.key;
      await expectLater(
        exporter.save(published),
        throwsA(
          isA<AppFailure>().having(
            (e) => e.message,
            'message',
            contains(entry.value),
          ),
        ),
      );
    }
  });
}
