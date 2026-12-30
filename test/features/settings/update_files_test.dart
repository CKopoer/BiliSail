import 'dart:convert';
import 'dart:io';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/settings/data/github_update_repository.dart';
import 'package:bilisail/features/settings/data/update_files.dart';
import 'package:bilisail/features/settings/domain/app_update.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const target = (arch: 'arm64', formats: [UpdateFormat.apk], saveOnly: false);
const bytes = [1, 2, 3, 4];

Map<String, Object> release(
  String version, {
  String suffix = 'android-arm64.apk',
  bool preview = false,
  Map<String, Object>? changes,
}) {
  final name = 'BiliSail-$version-$suffix';
  final tag = 'v${Uri.encodeComponent(version)}';
  const repo = 'https://github.com/CKopoer/BiliSail/releases';
  return {
    'id': 12,
    'draft': false,
    'prerelease': preview,
    'tag_name': 'v$version',
    'html_url': '$repo/tag/$tag',
    'assets': [
      {
        'id': 23,
        'state': 'uploaded',
        'name': name,
        'browser_download_url':
            '$repo/download/$tag/${Uri.encodeComponent(name)}',
        'size': bytes.length,
        'digest': 'sha256:${sha256.convert(bytes)}',
        ...?changes,
      },
    ],
  };
}

AppRelease? parse(List<Object> items, {bool preview = false}) =>
    GitHubUpdateRepository.parseReleases(
      jsonEncode(items),
      target: target,
      includePrereleases: preview,
    );

void main() {
  test('newest compatible build wins across missing and preview packages', () {
    final releases = [
      release('1.2.3+9', suffix: 'android-armv7.apk'),
      release('1.2.3+8', preview: true),
      release('1.2.3+5'),
    ];
    expect(parse(releases)?.version.label, '1.2.3+5');
    expect(parse(releases, preview: true)?.version.label, '1.2.3+8');
    expect(
      () => parse([releases.first]),
      throwsA(
        isA<AppFailure>().having(
          (e) => e.kind,
          'missing',
          AppFailureKind.notFound,
        ),
      ),
    );
    expect(
      GitHubUpdateRepository.parseReleases(jsonEncode(releases))?.assets,
      isEmpty,
    );
  });
  test('match each supported format and architecture exactly', () {
    for (final format in UpdateFormat.values) {
      for (final arch in ['arm64', 'armv7', 'x64']) {
        final suffix = '${format.platform}-$arch.${format.extension}';
        final parsed = GitHubUpdateRepository.parseReleases(
          jsonEncode([release('1.2.3+4', suffix: suffix)]),
          target: (arch: arch, formats: [format], saveOnly: false),
        );
        expect(parsed?.assets.single.name, 'BiliSail-1.2.3+4-$suffix');
      }
    }
  });
  test(
    'never fall back silently on malformed or duplicate matching assets',
    () {
      final duplicate = release('1.2.3+5');
      duplicate['assets'] = [
        ...duplicate['assets'] as List<Object>,
        ...duplicate['assets'] as List<Object>,
      ];
      for (final broken in [
        duplicate,
        for (final changes in <Map<String, Object>>[
          {'digest': 'sha256:00'},
          {'state': 'starter'},
          {'size': 0},
          {'size': 1024 * 1024 * 1024},
          {'browser_download_url': 'https://example.org/file.apk'},
          {'id': -1},
        ])
          release('1.2.3+5', changes: changes),
      ]) {
        expect(
          () => parse([release('1.2.3+4'), broken]),
          throwsA(isA<AppFailure>()),
        );
        expect(parse([broken, release('1.2.3+6')])?.version.label, '1.2.3+6');
      }
    },
  );

  final asset = parse([release('1.2.3+4')])!.assets.single;
  test('prefix only, preserve encoded plus and constrain redirects', () {
    expect(AppUpdateLinks.viaMirror(asset.url, ''), asset.url);
    for (final prefix in [...updateMirrors, 'https://mirror.example/proxy/']) {
      final url = AppUpdateLinks.viaMirror(asset.url, prefix);
      expect(
        url.toString(),
        '${prefix}https://github.com/CKopoer/BiliSail/releases/download/v1.2.3%2B4/BiliSail-1.2.3%2B4-android-arm64.apk',
      );
      expect(
        allowedUpdateRedirect(
          url,
          Uri.parse(
            'https://release-assets.githubusercontent.com/file?token=temporary',
          ),
        ),
        isTrue,
      );
      expect(
        allowedUpdateRedirect(url, Uri.parse('https://example.org/file')),
        isFalse,
      );
      expect(
        allowedUpdateRedirect(url, Uri.parse('http://${url.host}/file')),
        isFalse,
      );
    }
    for (final invalid in [
      'file:///tmp',
      'http://host.example',
      'https://user:pw@example.org/',
      'https://localhost',
      'https://127.0.0.1/',
      'https://host.example/?token=1',
      'https://host.example/#anchor',
    ]) {
      expect(normalizeUpdateMirror(invalid), isNull);
    }
  });

  late Directory temp;
  late GitHubUpdateFiles files;
  var requests = 0, opened = 0;
  var chunks = <List<int>>[];
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('bilisail-updates-');
    requests = opened = 0;
    chunks = [
      [1, 2],
      [3, 4],
    ];
    files = GitHubUpdateFiles(
      cache: () async => temp,
      fetch: (url, token) {
        requests++;
        return Stream.fromIterable(chunks);
      },
      handoff: (asset, path, save) async {
        opened++;
        return 'opened';
      },
    );
  });
  tearDown(() => temp.delete(recursive: true));

  final msix = GitHubUpdateRepository.parseReleases(
    jsonEncode([release('1.3.5+0', suffix: 'windows-x64.msix')]),
    target: (arch: 'x64', formats: [UpdateFormat.msix], saveOnly: false),
  )!.assets.single;

  Future<Link?> createLink(String name, String target) async {
    try {
      return await Link(p.join(temp.path, name)).create(target);
    } on FileSystemException catch (error) {
      if (!Platform.isWindows || error.osError?.errorCode != 1314) rethrow;
      markTestSkipped(
        'Creating symbolic links requires Windows Developer Mode.',
      );
      return null;
    }
  }

  test(
    'MSIX opens the verified physical file outside the cache view',
    () async {
      // Model the packaged process's AppData view with a directory alias.
      final physical = await Directory(p.join(temp.path, '包缓存 #1')).create();
      final alias = await createLink('Local', physical.path);
      if (alias == null) return;
      final file = await File(p.join(physical.path, msix.name))
          .writeAsBytes(bytes);
      final logical = p.join(alias.path, msix.name);
      final calls = <(String, bool)>[];
      final updates = GitHubUpdateFiles(
        cache: () async => temp,
        handoff: (asset, path, save) async {
          calls.add((path, save));
          return null;
        },
      );

      await updates.open(msix, logical, save: false);
      await updates.open(msix, logical, save: true);
      expect(calls, [
        (await file.resolveSymbolicLinks(), false),
        (logical, true),
      ]);
      await file.writeAsBytes([4, 3, 2, 1]);
      await expectLater(
        updates.open(msix, logical, save: false),
        throwsA(isA<AppFailure>()),
      );
      expect(calls, hasLength(2));
    },
  );

  test('MSIX rejects a linked package before resolving its path', () async {
    final file = await File(p.join(temp.path, 'other', msix.name))
        .create(recursive: true);
    await file.writeAsBytes(bytes);
    final link = await createLink(msix.name, file.path);
    if (link == null) return;
    await expectLater(
      files.open(msix, link.path, save: false),
      throwsA(isA<AppFailure>()),
    );
    expect(opened, 0);
  });

  test(
    'stream, reuse, reverify immediately before opening and recover corruption',
    () async {
      final progress = <int>[];
      Future<String> download() => files.download(
        asset,
        updateMirrors.first,
        RequestCancellation(),
        progress.add,
      );
      final path = await download();
      expect(progress, [2, 4]);
      expect(await download(), path);
      expect(requests, 1);
      expect(opened, 0);
      expect(await files.open(asset, path, save: false), 'opened');
      await File(path).writeAsBytes([4, 3, 2, 1]);
      await expectLater(
        files.open(asset, path, save: false),
        throwsA(isA<AppFailure>()),
      );
      expect(opened, 1);
      await download();
      expect(requests, 2);
      expect(await File(path).readAsBytes(), bytes);
    },
  );
  test(
    'corrupt, oversized, truncated and cancelled responses leave no file',
    () async {
      for (final body in [
        [1],
        [0, 0, 0, 0],
        [1, 2, 3, 4, 5],
        bytes,
      ]) {
        chunks = [body];
        final token = RequestCancellation();
        await expectLater(
          files.download(asset, '', token, (_) {
            if (identical(body, bytes)) token.cancel();
          }),
          throwsA(isA<AppFailure>()),
        );
        expect(
          await temp
              .list(recursive: true)
              .where((item) => item is File)
              .toList(),
          isEmpty,
        );
      }
      expect(opened, 0);
    },
  );
}
