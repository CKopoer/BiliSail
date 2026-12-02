import 'dart:io';

import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/library/data/sqlite_library_repository.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PGC memory finds the latest watched episode within this season and account', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    var scope = 'user:1';
    final watchedAt = DateTime.utc(2026, 1, 1);
    final history = SqliteLibraryRepository(
      database,
      accountScope: () => scope,
      now: () => watchedAt,
    );
    Future<void> save(String id, int seconds) => history.saveProgress(
      scope: scope,
      video: video,
      part: VideoPart(cid: id, page: 1, title: id, duration: part.duration),
      position: Duration(seconds: seconds),
      duration: part.duration,
      episodeId: id,
    );
    expect(await history.latestPgcEpisode(scope, ['1', '2']), isNull);
    await save('1', 20);
    await save('2', 40);
    await history.saveProgress(
      scope: scope,
      video: video,
      part: const VideoPart(
        cid: '404',
        courseEpisodeId: '1',
        page: 1,
        title: '课时',
        duration: Duration(minutes: 2),
      ),
      position: const Duration(seconds: 32),
      duration: const Duration(minutes: 2),
    );
    final course = (await history.loadHistory(
      cancellation: RequestCancellation(),
    )).singleWhere((entry) => entry.part?.courseEpisodeId == '1');
    expect(course.location.toString(), '/course/episode/1');
    expect(course.position.inSeconds, 32);
    expect(
      await history.latestPgcEpisode(scope, ['1', '2'], course: true),
      '1',
    );
    await save('3', 50); // Another season must not choose its episode.
    expect(await history.latestPgcEpisode(scope, ['1', '2']), '2');
    // Rewatching an earlier episode in the same millisecond still wins.
    await save('1', 0);
    expect(await history.latestPgcEpisode(scope, ['1', '2']), '1');
    await save('2', part.duration.inSeconds);
    expect(await history.latestPgcEpisode(scope, ['1', '2']), '2');
    expect(
      await history.latestPgcEpisode(
        scope,
        List.generate(5000, (index) => '${index + 1}'),
      ),
      '2',
    );
    final entries = await history.loadHistory(
      cancellation: RequestCancellation(),
    );
    expect(entries.map((entry) => entry.part?.cid), ['2', '1', '3', '404']);
    expect(
      entries.map((entry) => entry.watchedAt.toUtc()),
      everyElement(watchedAt),
    );
    scope = 'user:2';
    expect(await history.latestPgcEpisode(scope, ['1', '2']), isNull);
    expect(await history.latestPgcEpisode('user:1', ['1', '2']), isNull);
    scope = 'user:1';
    final pending = history.latestPgcEpisode(scope, ['1', '2']);
    scope = 'user:2';
    expect(await pending, isNull);
  });

  test(
    'history pruning keeps the most recent writes within a millisecond',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      const scope = 'user:1';
      final watchedAt = DateTime.utc(2026, 1, 1);
      final history = SqliteLibraryRepository(
        database,
        accountScope: () => scope,
        now: () => watchedAt,
      );
      Future<void> save(int episode) => history.saveProgress(
        scope: scope,
        video: video,
        part: VideoPart(
          cid: '$episode',
          page: episode,
          title: 'Part $episode',
          duration: part.duration,
        ),
        position: const Duration(seconds: 20),
        duration: part.duration,
      );

      for (var episode = 1; episode <= 500; episode++) {
        await save(episode);
      }
      await save(1);
      await save(501);

      expect(await history.resumePosition(scope, video.id, '2'), isNull);
      final entries = await history.loadHistory(
        cancellation: RequestCancellation(),
      );
      expect(entries.take(2).map((entry) => entry.part?.cid), ['501', '1']);
    },
  );

  test(
    'missing local progress differs from zero and completed progress',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final history = SqliteLibraryRepository(
        database,
        accountScope: () => 'user:1',
      );
      expect(
        await history.resumePosition('user:1', video.id, part.cid),
        isNull,
      );
      for (final position in [
        Duration.zero,
        part.duration - const Duration(seconds: 3),
      ]) {
        await history.saveProgress(
          scope: 'user:1',
          video: video,
          part: part,
          position: position,
          duration: part.duration,
        );
        expect(
          await history.resumePosition('user:1', video.id, part.cid),
          Duration.zero,
        );
      }
      expect(
        await history.resumePosition('user:2', video.id, part.cid),
        isNull,
      );
    },
  );
  test(
    'v1 migration retains video history and stores PGC episode routes',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'bilisail_migration_test',
      );
      final file = File('${directory.path}/client.sqlite');
      final database = AppDatabase(
        NativeDatabase(
          file,
          setup: (sqlite) {
            sqlite.execute(
              'CREATE TABLE settings(key TEXT NOT NULL PRIMARY KEY,value TEXT NOT NULL)',
            );
            sqlite.execute(
              'INSERT INTO settings VALUES (\'migration-probe\',\'keep\')',
            );
            sqlite.execute('''CREATE TABLE playback_progress (
        scope TEXT NOT NULL,bvid TEXT NOT NULL,cid TEXT NOT NULL,title TEXT NOT NULL,
        cover_url TEXT NOT NULL,author TEXT NOT NULL,duration_ms INTEGER NOT NULL,
        part_title TEXT NOT NULL,part_number INTEGER NOT NULL,position_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL,PRIMARY KEY(scope,bvid,cid))''');
            sqlite.execute(
              'CREATE INDEX progress_scope_time ON playback_progress(scope,updated_at_ms DESC)',
            );
            sqlite.execute(
              '''INSERT INTO playback_progress VALUES
        ('guest','BV1234567890','1','Old video','','Author',120000,'Part 1',1,32000,1)''',
            );
            sqlite.execute('PRAGMA user_version = 1');
          },
        ),
      );
      addTearDown(() async {
        await database.close();
        await directory.delete(recursive: true);
      });
      expect(await database.readSetting('migration-probe'), 'keep');
      final library = SqliteLibraryRepository(
        database,
        accountScope: () => 'guest',
      );
      final old = await library.loadHistory(
        cancellation: RequestCancellation(),
      );
      expect(old.single.position, const Duration(seconds: 32));
      expect(old.single.episodeId, isNull);
      expect(old.single.location.toString(), '/video/BV1234567890?cid=1');
      await library.saveProgress(
        scope: 'guest',
        video: video,
        part: part,
        position: const Duration(seconds: 44),
        duration: part.duration,
        episodeId: '123',
      );
      final pgc = await library.loadHistory(
        cancellation: RequestCancellation(),
      );
      expect(pgc.single.location.toString(), '/pgc/episode/123');
      expect(
        await library.resumePosition('guest', video.id, part.cid),
        const Duration(seconds: 44),
      );
      expect(
        (await database.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        4,
      );
    },
  );
  test(
    'schema initializes and reopening retains settings and progress',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'bilisail_storage_test',
      );
      final file = File('${directory.path}/client.sqlite');
      var database = AppDatabase(NativeDatabase(file));
      final settings = SqliteSettingsRepository(database);
      expect((await settings.load()).theme, AppThemePreference.system);
      await settings.save(
        AppSettings(theme: AppThemePreference.dark, danmakuEnabled: false),
      );
      final history = SqliteLibraryRepository(
        database,
        accountScope: () => 'guest',
      );
      await history.saveProgress(
        scope: 'guest',
        video: video,
        part: part,
        position: const Duration(seconds: 32),
        duration: part.duration,
      );
      await database.close();
      database = AppDatabase(NativeDatabase(file));
      expect(
        (await SqliteSettingsRepository(database).load()).theme,
        AppThemePreference.dark,
      );
      final reopened = SqliteLibraryRepository(
        database,
        accountScope: () => 'guest',
      );
      expect(
        await reopened.resumePosition('guest', video.id, part.cid),
        const Duration(seconds: 32),
      );
      expect(
        (await database.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        4,
      );
      await database.close();
      await directory.delete(recursive: true);
    },
  );

  for (final version in [2, 3]) {
    test(
      'v$version migration retains settings, history and download tasks',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'bilisail_v${version}_migration',
        );
        final file = File('${directory.path}/client.sqlite');
        final database = AppDatabase(
          NativeDatabase(
            file,
            setup: (sqlite) {
              sqlite.execute(
                'CREATE TABLE settings(key TEXT NOT NULL PRIMARY KEY,value TEXT NOT NULL)',
              );
              sqlite.execute("INSERT INTO settings VALUES ('probe','kept')");
              sqlite.execute(
                '''CREATE TABLE playback_progress (
        scope TEXT NOT NULL,bvid TEXT NOT NULL,cid TEXT NOT NULL,title TEXT NOT NULL,
        cover_url TEXT NOT NULL,author TEXT NOT NULL,duration_ms INTEGER NOT NULL,
        part_title TEXT NOT NULL,part_number INTEGER NOT NULL,position_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL,pgc_episode_id TEXT,PRIMARY KEY(scope,bvid,cid))''',
              );
              sqlite.execute(
                'CREATE INDEX progress_scope_time ON playback_progress(scope,updated_at_ms DESC)',
              );
              sqlite.execute(
                "INSERT INTO playback_progress VALUES ('guest','BV1234567890','1','Video','','Author',120000,'Part',1,31000,1,NULL)",
              );
              if (version == 3) {
                sqlite.execute(
                  'CREATE TABLE download_tasks (id TEXT NOT NULL PRIMARY KEY, scope TEXT NOT NULL, item_key TEXT NOT NULL, record_json TEXT NOT NULL)',
                );
                sqlite.execute(
                  "INSERT INTO download_tasks VALUES ('existing','guest','old-item','{}')",
                );
              }
              sqlite.execute('PRAGMA user_version = $version');
            },
          ),
        );
        addTearDown(() async {
          await database.close();
          await directory.delete(recursive: true);
        });
        expect(await database.readSetting('probe'), 'kept');
        expect(
          (await database
                  .customSelect(
                    'SELECT COUNT(*) AS count FROM playback_progress WHERE course_episode_id IS NULL',
                  )
                  .getSingle())
              .read<int>('count'),
          1,
        );
        await database.customStatement(
          "INSERT INTO download_tasks(id,scope,item_key,record_json) VALUES ('id','guest','item','{}')",
        );
        expect(
          (await database
                  .customSelect('SELECT COUNT(*) AS count FROM download_tasks')
                  .getSingle())
              .read<int>('count'),
          version == 3 ? 2 : 1,
        );
        expect(
          (await database.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          4,
        );
      },
    );
  }

  test(
    'history isolates accounts and records intentional backward seeks',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      var scope = 'user:1';
      final history = SqliteLibraryRepository(
        database,
        accountScope: () => scope,
      );
      await history.saveProgress(
        scope: scope,
        video: video,
        part: part,
        position: const Duration(seconds: 75),
        duration: part.duration,
      );
      await history.saveProgress(
        scope: scope,
        video: video,
        part: part,
        position: const Duration(seconds: 12),
        duration: part.duration,
      );
      expect(
        await history.resumePosition(scope, video.id, part.cid),
        const Duration(seconds: 12),
      );
      scope = 'user:2';
      await history.saveProgress(
        scope: 'user:1',
        video: video,
        part: part,
        position: const Duration(seconds: 45),
        duration: part.duration,
      );
      expect(
        await history.loadHistory(cancellation: RequestCancellation()),
        isEmpty,
      );
      expect(
        await history.resumePosition('user:1', video.id, part.cid),
        const Duration(seconds: 12),
      );
      await database.clearPrivateHistory('user:1');
      expect(
        await history.resumePosition('user:1', video.id, part.cid),
        isNull,
      );
      await database.close();
    },
  );
}

const video = VideoSummary(
  id: VideoId('BV1234567890'),
  title: 'Fixture video',
  coverUrl: '',
  author: 'Fixture author',
  duration: Duration(seconds: 120),
);
const part = VideoPart(
  cid: '1',
  page: 1,
  title: 'Part 1',
  duration: Duration(seconds: 120),
);
