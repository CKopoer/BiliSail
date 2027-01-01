import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/downloads/data/download_file_store.dart';
import 'package:bilisail/features/downloads/domain/download_models.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Android app-private download boundary', () {
    late Directory sandbox;
    late Directory documents;
    late DownloadFileStore files;
    late String root;

    setUp(() async {
      sandbox = await Directory.systemTemp.createTemp('bilisail_boundary');
      documents = await Directory(p.join(sandbox.path, 'app_flutter')).create();
      root = p.join(documents.path, 'BiliSail', 'offline');
      files = DownloadFileStore(
        trustedDocumentsDirectory: () async => documents.path,
      );
    });
    tearDown(() => sandbox.delete(recursive: true));

    test('creates and reopens a task without migrating its files', () async {
      final directory = await files.createTaskDirectory(root, 'guest', _id);
      final task = _task(directory);
      expect(await files.ownedDirectory(task), isA<Directory>());
      await (await files.taskFile(
        task,
        'video.m4s.part',
      )).writeAsString('part');
      expect(
        await (await files.taskFile(task, 'video.m4s.part')).readAsString(),
        'part',
      );
      await files.writeExtras(task, DownloadExtras());
      expect(
        await (await files.taskFile(task, 'extras.json')).exists(),
        isTrue,
      );
      await files.deleteOwned(task);
      expect(await Directory(directory).exists(), isFalse);
    });

    test(
      'simultaneous same-title downloads claim distinct folders and markers',
      () async {
        final names = DownloadFileNames.restore('中文 #1 🎬');
        final ids = [_id, 'b' * 32, 'c' * 32];
        final paths = await Future.wait([
          for (final id in ids)
            files.createTaskDirectory(root, 'guest', id, fileNames: names),
        ]);
        expect(
          paths.map(p.basename),
          unorderedEquals(['中文 #1 🎬', '中文 #1 🎬 (2)', '中文 #1 🎬 (3)']),
        );
        for (final (index, path) in paths.indexed) {
          final task = _task(path, id: ids[index], fileNames: names);
          expect((await files.ownedDirectory(task)).path, path);
        }
        await expectLater(
          files.deleteOwned(_task(paths.last, fileNames: names)),
          _failure('归属不匹配'),
        );
        expect(await Directory(paths.last).exists(), isTrue);
      },
    );

    test(
      'existing folders are never adopted and unexpected paths fail closed',
      () async {
        final first = await files.createTaskDirectory(root, 'guest', _id);
        final parent = p.dirname(first);
        final occupied = await Directory(p.join(parent, '标题')).create();
        final names = DownloadFileNames.restore('标题');
        final id = 'b' * 32;
        final directory = await files.createTaskDirectory(
          root,
          'guest',
          id,
          fileNames: names,
        );
        expect(p.basename(directory), '标题 (2)');
        expect(await occupied.list().toList(), isEmpty);
        for (final invalid in ['其他', '标题 (1)', '标题 (02)', '标题 (2) - 副本']) {
          await expectLater(
            files.ownedDirectory(
              _task(p.join(parent, invalid), id: id, fileNames: names),
            ),
            _failure('目录无效'),
          );
        }
      },
    );

    test('only the exact title paths can be used or reset', () async {
      final directory = await files.createTaskDirectory(root, 'guest', _id);
      final task = _task(directory, fileNames: DownloadFileNames.restore('标题'));
      for (final name in [
        '../标题.video.m4s',
        'video.m4s',
        '其他.video.m4s',
        '标题.mp4',
      ]) {
        await expectLater(files.taskFile(task, name), _failure('文件名无效'));
      }
      final keep = await File(p.join(directory, '其他.video.m4s'))
          .writeAsString('keep');
      final file = await files.taskFile(task, '标题.audio.m4s');
      final part = await files.taskFile(task, '标题.video.m4s.part');
      await file.create();
      await part.create();
      await files.resetMedia(task);
      expect(await file.exists(), isFalse);
      expect(await part.exists(), isFalse);
      expect(await keep.readAsString(), 'keep');
    });

    test(
      'cancellation before publishing extras preserves the previous file',
      () async {
        final task = _task(await files.createTaskDirectory(root, 'guest', _id));
        final output = await files.taskFile(task, 'extras.json');
        await output.writeAsString('previous');
        final cancellation = RequestCancellation();
        final temp = File('${output.path}.tmp');
        final cancellingStore = DownloadFileStore(
          trustedDocumentsDirectory: () async {
            if (await temp.exists()) cancellation.cancel();
            return documents.path;
          },
        );
        await expectLater(
          cancellingStore.writeExtras(
            task,
            DownloadExtras(warnings: ['new']),
            cancellation: cancellation,
          ),
          throwsA(
            isA<AppFailure>().having(
              (e) => e.kind,
              'kind',
              AppFailureKind.cancelled,
            ),
          ),
        );
        expect(await output.readAsString(), 'previous');
        expect(await temp.exists(), isFalse);
      },
    );

    test(
      'rejects a DB root outside the platform anchor before creating files',
      () async {
        final outside = p.join(sandbox.path, 'other', 'BiliSail', 'offline');
        await Directory(p.join(sandbox.path, 'other')).create();
        await expectLater(
          files.createTaskDirectory(outside, 'guest', _id),
          _failure('应用离线目录'),
        );
        expect(await Directory(outside).exists(), isFalse);
        final valid = await files.createTaskDirectory(root, 'guest', _id);
        final forged = valid.replaceFirst(
          documents.path,
          p.join(sandbox.path, 'other'),
        );
        await expectLater(
          files.ownedDirectory(_task(forged)),
          _failure('应用离线目录'),
        );
        await expectLater(files.deleteOwned(_task(forged)), _failure('应用离线目录'));
      },
    );

    test('rejects traversal and wrong layout before normalizing', () async {
      await expectLater(
        files.createTaskDirectory(p.join(root, '..', 'offline'), 'guest', _id),
        _failure('下载目录无效'),
      );
      await expectLater(
        files.createTaskDirectory(
          p.join(documents.path, 'offline'),
          'guest',
          _id,
        ),
        _failure('应用离线目录'),
      );
      final valid = await files.createTaskDirectory(root, 'guest', _id);
      await expectLater(
        files.ownedDirectory(_task(p.join(valid, '..', _id))),
        _failure('下载目录无效'),
      );
    });

    test('distinguishes a regular file from a symbolic link', () async {
      await File(p.join(documents.path, 'BiliSail')).writeAsString('keep');
      await expectLater(
        files.createTaskDirectory(root, 'guest', _id),
        _failure('非目录节点'),
      );
      expect(
        await File(p.join(documents.path, 'BiliSail')).readAsString(),
        'keep',
      );
    });

    test(
      'missing directories do not claim a symbolic link was found',
      () async {
        final directory = await files.createTaskDirectory(root, 'guest', _id);
        await Directory(directory).delete(recursive: true);
        await expectLater(
          files.ownedDirectory(_task(directory)),
          _failure('不存在或无法访问'),
        );
      },
    );

    group(
      'symbolic links',
      () {
        test(
          'allows a platform ancestor alias and legacy task spelling',
          () async {
            final alias = Link(p.join(sandbox.path, 'system_alias'));
            await alias.create(documents.path);
            final aliasRoot = p.join(alias.path, 'BiliSail', 'offline');
            await expectLater(
              const DownloadFileStore().createTaskDirectory(
                aliasRoot,
                'guest',
                _id,
              ),
              _failure('符号链接'),
            );
            final platformFiles = DownloadFileStore(
              trustedDocumentsDirectory: () async => alias.path,
            );
            final directory = await platformFiles.createTaskDirectory(
              aliasRoot,
              'guest',
              _id,
            );
            expect(directory, startsWith(alias.path));
            final canonicalTask = _task(
              directory.replaceFirst(
                alias.path,
                await documents.resolveSymbolicLinks(),
              ),
            );
            await platformFiles.ownedDirectory(canonicalTask);
            final legacy = _task(directory);
            await (await platformFiles.taskFile(
              legacy,
              'video.m4s.part',
            )).writeAsString('resume');
            // A restarted app can receive the canonical platform spelling instead.
            expect(
              await (await files.taskFile(
                legacy,
                'video.m4s.part',
              )).readAsString(),
              'resume',
            );
            await files.writeExtras(legacy, DownloadExtras());
            await files.deleteOwned(legacy);
            expect(await Directory(directory).exists(), isFalse);
            expect(await Link(alias.path).exists(), isTrue);
          },
        );

        for (final segment in ['BiliSail', 'offline', 'scope', 'task']) {
          test('rejects $segment links without touching the target', () async {
            final directory = await files.createTaskDirectory(
              root,
              'guest',
              _id,
            );
            final task = _task(directory);
            final target = await Directory(p.join(sandbox.path, 'outside'))
                .create();
            final sentinel = await File(p.join(target.path, 'keep'))
                .writeAsString('safe');
            final replaced = switch (segment) {
              'BiliSail' => p.dirname(root),
              'offline' => root,
              'scope' => p.dirname(directory),
              _ => directory,
            };
            await Directory(replaced).delete(recursive: true);
            await Link(replaced).create(target.path);
            await expectLater(
              files.createTaskDirectory(root, 'guest', _id),
              _failure('符号链接'),
            );
            await expectLater(files.ownedDirectory(task), _failure('符号链接'));
            await expectLater(files.deleteOwned(task), _failure('符号链接'));
            expect(await sentinel.readAsString(), 'safe');
            expect(await target.list().length, 1);
          });
        }

        for (final name in [
          'video.m4s',
          'video.m4s.part',
          'media.mp4',
          'media.mkv.part',
          '标题.video.m4s',
          '标题.mp4',
          'extras.json.tmp',
          '.bilisail-task',
        ]) {
          test(
            'rejects $name links for access and recursive deletion',
            () async {
              final directory = await files.createTaskDirectory(
                root,
                'guest',
                _id,
              );
              final task = _task(
                directory,
                fileNames: name.startsWith('标题')
                    ? DownloadFileNames.restore('标题')
                    : DownloadFileNames.legacy,
                output: name.endsWith('.mp4')
                    ? DownloadOutput.mp4
                    : name.startsWith('media.mkv')
                    ? DownloadOutput.mkv
                    : DownloadOutput.separate,
              );
              final target = await File(p.join(sandbox.path, 'outside'))
                  .writeAsString('safe');
              final child = File(p.join(directory, name));
              if (await child.exists()) await child.delete();
              await Link(child.path).create(target.path);
              if (name == '.bilisail-task') {
                await expectLater(files.ownedDirectory(task), _failure('归属标记'));
              } else if (name.endsWith('.tmp')) {
                await expectLater(
                  files.writeExtras(task, DownloadExtras()),
                  _failure('符号链接'),
                );
              } else {
                await expectLater(files.taskFile(task, name), _failure('符号链接'));
              }
              await expectLater(
                files.deleteOwned(task),
                throwsA(isA<AppFailure>()),
              );
              expect(await target.readAsString(), 'safe');
            },
          );
        }

        test(
          'a link under a title cannot capture a download or a deletion',
          () async {
            final first = await files.createTaskDirectory(root, 'guest', _id);
            final target = await Directory(p.join(sandbox.path, 'outside'))
                .create();
            final stem = '标题';
            final names = DownloadFileNames.restore(stem);
            final link = await Link(p.join(p.dirname(first), stem))
                .create(target.path);
            final directory = await files.createTaskDirectory(
              root,
              'guest',
              'b' * 32,
              fileNames: names,
            );
            expect(p.basename(directory), '标题 (2)');
            await expectLater(
              files.deleteOwned(_task(link.path, fileNames: names)),
              _failure('符号链接'),
            );
            expect(await target.list().toList(), isEmpty);
          },
        );

        test('rejects dangling links before directory creation', () async {
          await Link(p.join(documents.path, 'BiliSail'))
              .create(p.join(sandbox.path, 'missing'));
          await expectLater(
            files.createTaskDirectory(root, 'guest', _id),
            _failure('符号链接'),
          );
          expect(
            await Directory(p.join(sandbox.path, 'missing')).exists(),
            isFalse,
          );
        });
      },
      skip: Platform.isWindows
          ? 'Creating Windows symlinks requires additional privileges.'
          : false,
    );
  });

  test('extras writer matches offline reader counts and size limit', () async {
    final root = await Directory.systemTemp.createTemp('bilisail_extras');
    addTearDown(() => root.delete(recursive: true));
    const files = DownloadFileStore();
    const id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final directory = await files.createTaskDirectory(root.path, 'guest', id);
    final now = DateTime.now();
    final task = DownloadTask(
      id: id,
      scope: 'guest',
      item: DownloadItem(
        video: const VideoSummary(
          id: VideoId('BV1234567890'),
          title: 'Fixture',
          coverUrl: '',
          author: 'Author',
          duration: Duration(seconds: 1),
        ),
        part: const VideoPart(
          cid: '1',
          page: 1,
          title: 'P1',
          duration: Duration(seconds: 1),
        ),
      ),
      selection: const DownloadSelection(),
      status: DownloadStatus.paused,
      directory: directory,
      createdAt: now,
      updatedAt: now,
    );
    final comment = TimedComment(
      id: '1',
      position: Duration.zero,
      text: 'text',
      mode: 1,
      color: 1,
      fontSize: 25,
      colorful: true,
    );
    final extras = DownloadExtras(
      comments: List.filled(60001, comment),
      subtitles: List.generate(
        17,
        (index) => DownloadedSubtitle(
          label: '$index',
          languageCode: 'ai-zh',
          type: 1,
          aiType: 0,
          cues: const [
            SubtitleCue(
              Duration(milliseconds: 100),
              Duration(seconds: 2),
              '字幕 "测试"\n🎶',
            ),
          ],
        ),
      ),
      cover: Uint8List(4 * 1024 * 1024 + 1),
    );
    await files.writeExtras(task, extras);
    final file = File('$directory/extras.json');
    final decoded =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect((decoded['comments'] as List).length, 60000);
    expect(((decoded['comments'] as List).first as Map)['colorful'], isTrue);
    expect((decoded['subtitles'] as List).length, 16);
    expect((decoded['subtitles'] as List).first, {
      'label': '0',
      'languageCode': 'ai-zh',
      'type': 1,
      'aiType': 0,
      'cues': [
        {'startMs': 100, 'endMs': 2000, 'text': '字幕 "测试"\n🎶'},
      ],
    });
    expect(await File('$directory/cover.img').exists(), isFalse);
    final previous = await file.length();
    await expectLater(
      files.writeExtras(
        task,
        DownloadExtras(warnings: ['x' * (33 * 1024 * 1024)]),
      ),
      throwsA(
        isA<AppFailure>().having((e) => e.kind, 'kind', AppFailureKind.storage),
      ),
    );
    expect(await file.length(), previous);
    expect(await File('${file.path}.tmp').exists(), isFalse);
  });
}

const _id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

Matcher _failure(String message) => throwsA(
  isA<AppFailure>().having((e) => e.message, 'message', contains(message)),
);

DownloadTask _task(
  String directory, {
  String id = _id,
  DownloadOutput output = DownloadOutput.separate,
  DownloadFileNames fileNames = DownloadFileNames.legacy,
}) => DownloadTask(
  fileNames: fileNames,
  id: id,
  scope: 'guest',
  item: DownloadItem(
    video: const VideoSummary(
      id: VideoId('BV1234567890'),
      title: 'Fixture',
      coverUrl: '',
      author: 'Author',
      duration: Duration(seconds: 1),
    ),
    part: const VideoPart(
      cid: '1',
      page: 1,
      title: 'P1',
      duration: Duration(seconds: 1),
    ),
  ),
  selection: DownloadSelection(output: output),
  status: DownloadStatus.paused,
  directory: directory,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);
